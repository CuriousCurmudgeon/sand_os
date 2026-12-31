# SPDX-License-Identifier: Apache-2.0
"""Shared pieces of the Pebble Time 2 (obelix) flashing tools: bundle checks,
the dev watch's identity, and the Pebble app's Developer Connection.

Nothing in this module writes to a watch except install_bundle(), and the
tools only call it after check_bundle() and check_identity() both pass and
the user has typed the confirmation. See docs/flashing.md.
"""

import json
import os
import queue
import socket
import struct
import sys
import threading
import time
import zipfile
import zlib

# --- What a bundle for the dev watch must look like -------------------------

# The stock bootloader's image header (pebble/tools/pblboot.py).
PBLBOOT_MAGIC = 0x96F3B83D
PBLBOOT_HEADER = struct.Struct("<LLQLLL")  # magic, header len, priority, offset, len, crc
PBLBOOT_HEADER_LEN = 28
FIRMWARE_OFFSET = 4096

# The slots of the stock 32 MiB layout (firmware/boards/obelix.overlay). PRF
# writes slot 0; a running firmware takes an update into the one it is not in.
FLASH_BASE = 0x12000000
SLOT_OFFSETS = (0x20000, 0x320000)
SLOT_SIZE = 0x300000


def slot_code(slot):
    """Where a slot's code runs from: 0x12021000 for slot 0."""
    return FLASH_BASE + SLOT_OFFSETS[slot] + FIRMWARE_OFFSET


SRAM_BASE = 0x20000000
SRAM_END = 0x20080000

PRIORITY_BANDS = {0x01: "release", 0x80: "dev"}

# hw_platform numbers of the Pebble Time 2's revisions, by the hwrev of their
# bundles (pebble/include/pebble/system/firmware_metadata.h). pvt2 has another
# display panel than pvt.
HW_PLATFORMS = {"obelix_dvt": 17, "obelix_pvt": 18, "obelix_pvt2": 22}

DEV_CONNECTION_PORT = 9000
INSTALL_FIRMWARE = 0x0D  # Developer Connection: install a firmware bundle
CONNECT_TIMEOUT = 10  # for the phone to answer
SEND_TIMEOUT = 3 * 60  # for the phone to take a whole bundle, about 2 MB
INSTALL_TIMEOUT = 15 * 60
RECONNECT_INTERVAL = 3

# PT2_IDENTITY points the tools at another file, for testing them (fake-phone.py).
IDENTITY_PATH = os.environ.get(
    "PT2_IDENTITY", os.path.expanduser("~/.config/sandos/dev-watch.json"))


class Refused(Exception):
    """A check failed: nothing was sent to the watch."""


def check_bundle(path, expect_hwrev=None):
    """Read a .pbz and check it is a firmware for the watch.

    Returns (summary, problems). An empty problems list means the bundle is
    what the stock bootloader and PRF expect: a normal firmware for slot 0,
    with system resources, a valid PBLBOOT header and CRC, and code linked to
    run from slot 0. A bundle for both slots has one in slot0/ and one in
    slot1/, which must be the same version; the summary is slot 0's.
    """
    try:
        z = zipfile.ZipFile(path)
        names = z.namelist()
    except (OSError, zipfile.BadZipFile) as e:
        return {"path": path}, [f"not a firmware bundle: {e}"]
    if "slot1/manifest.json" not in names:
        summary, problems = _check_part(z, "", 0, expect_hwrev)
        return {"path": path, **summary}, problems

    summary, problems = _check_part(z, "slot0/", 0, expect_hwrev)
    other, more = _check_part(z, "slot1/", 1, expect_hwrev)
    problems = [f"slot 0: {p}" for p in problems] + [f"slot 1: {p}" for p in more]
    for key in ("version", "commit"):
        if summary.get(key) != other.get(key):
            problems.append(f"the slots differ in {key}: {summary.get(key)!r} and {other.get(key)!r}")
    return {"path": path, **summary, "slot": "0 and 1"}, problems


def slot0_only(path, out):
    """The slot 0 part of a bundle for both, as a bundle of its own."""
    with zipfile.ZipFile(path) as z, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as to:
        for name in z.namelist():
            if name.startswith("slot0/"):
                to.writestr(name.removeprefix("slot0/"), z.read(name))


def _check_part(z, folder, slot, expect_hwrev):
    """Check the firmware a bundle has in a folder of its zip, for a slot."""
    problems = []
    summary = {}
    try:
        manifest = json.loads(z.read(folder + "manifest.json"))
    except (KeyError, ValueError) as e:
        return summary, [f"not a firmware bundle: {e}"]

    fw = manifest.get("firmware")
    if not fw:
        return summary, ["the bundle has no firmware"]
    summary.update(
        type=fw.get("type"),
        hwrev=fw.get("hwrev"),
        slot=fw.get("slot"),
        version=fw.get("versionTag"),
        commit=fw.get("commit"),
    )
    if fw.get("type") != "normal":
        problems.append(f"firmware type is {fw.get('type')!r}, not 'normal'")
    if fw.get("slot") != slot:
        problems.append(f"firmware slot is {fw.get('slot')!r}, not {slot}")
    if expect_hwrev and fw.get("hwrev") != expect_hwrev:
        problems.append(f"hwrev is {fw.get('hwrev')!r}, not {expect_hwrev!r}")

    res = manifest.get("resources")
    summary["resources"] = res.get("size") if res else None
    if not res and slot == 0:
        problems.append("the bundle has no system resources: PRF only completes an "
                        "update with both the firmware and the resources")
    elif res and folder + res.get("name") not in z.namelist():
        problems.append(f"resources file {res.get('name')!r} is missing")

    try:
        image = z.read(folder + fw["name"])
    except KeyError:
        return summary, problems + [f"firmware file {fw.get('name')!r} is missing"]
    if len(image) != fw.get("size"):
        problems.append(f"firmware is {len(image)} bytes, the manifest says {fw.get('size')}")
    summary["image_size"] = len(image)
    problems += check_image(image, summary, slot)
    return summary, problems


def check_image(image, summary, slot=0):
    """Check a slot image as pblboot does, and that its code runs from the slot."""
    problems = []
    if len(image) < FIRMWARE_OFFSET + 8:
        return ["image too short for a PBLBOOT header and a vector table"]
    if len(image) > SLOT_SIZE:
        problems.append(f"image is {len(image)} bytes, larger than the slot ({SLOT_SIZE})")
    magic, hlen, priority, offset, length, crc = PBLBOOT_HEADER.unpack_from(image, 0)
    summary["priority"] = PRIORITY_BANDS.get(priority >> 56, f"band 0x{priority >> 56:02x}")
    if magic != PBLBOOT_MAGIC:
        return problems + [f"no PBLBOOT header (magic 0x{magic:08x})"]
    if hlen != PBLBOOT_HEADER_LEN:
        problems.append(f"header length {hlen}, not {PBLBOOT_HEADER_LEN}")
    if offset != FIRMWARE_OFFSET:
        problems.append(f"header offset {offset}, not {FIRMWARE_OFFSET}")
    content = image[offset:offset + length]
    if offset + length != len(image):
        problems.append(f"header says {offset + length} bytes, the image has {len(image)}")
    if zlib.crc32(content) != crc:
        problems.append("image CRC does not match the header: the bootloader would skip it")
    sp, reset = struct.unpack_from("<LL", image, offset)
    summary["reset_vector"] = f"0x{reset:08x}"
    if not SRAM_BASE < sp <= SRAM_END:
        problems.append(f"initial stack pointer 0x{sp:08x} is not in SRAM")
    code = slot_code(slot)
    if not (reset & 1 and code <= reset < code + length):
        problems.append(f"reset vector 0x{reset:08x} is not Thumb code in slot {slot} "
                        f"(0x{code:08x}..): linked for another slot or board")
    return problems


def print_bundle(summary):
    for key in ("path", "type", "hwrev", "slot", "version", "commit", "priority",
                "image_size", "reset_vector", "resources"):
        if key in summary:
            print(f"  {key + ':':14} {summary[key]}")


# --- The dev watch ---------------------------------------------------------

def load_identity():
    try:
        with open(IDENTITY_PATH) as f:
            return json.load(f)
    except FileNotFoundError:
        raise Refused(f"no dev watch recorded in {IDENTITY_PATH}: "
                      "run tools/pt2/identify.py --save first") from None


def save_identity(info):
    os.makedirs(os.path.dirname(IDENTITY_PATH), exist_ok=True)
    keep = {k: info[k] for k in ("serial", "bt_address", "board")}
    keep["recorded"] = time.strftime("%Y-%m-%d %H:%M:%S")
    with open(IDENTITY_PATH, "w") as f:
        json.dump(keep, f, indent=2)
        f.write("\n")


def check_identity(info, identity):
    """The watch the phone is connected to must be the recorded dev watch."""
    problems = []
    for key in ("serial", "bt_address"):
        if info.get(key) != identity.get(key):
            problems.append(f"{key} is {info.get(key)!r}, the dev watch's is {identity.get(key)!r}")
    return problems


def check_hardware(info, hwrev):
    """The bundle must be for the watch's hardware revision.

    The watch does not report its revision itself, only the one its running
    and recovery firmware were built for: both must be the bundle's.
    """
    want = HW_PLATFORMS.get(hwrev)
    if want is None:
        return [f"the bundle is for {hwrev!r}, not a known Pebble Time 2 revision"]
    names = {number: name for name, number in HW_PLATFORMS.items()}
    problems = []
    for key, what in (("hardware_platform", "running"), ("recovery_platform", "recovery")):
        got = info.get(key)
        if got != want:
            problems.append(f"the watch's {what} firmware is for {names.get(got, 'platform')} "
                            f"({got}), the bundle is for {hwrev} ({want})")
    return problems


# --- The Pebble app's Developer Connection ----------------------------------

def connect(address):
    """Connect to the Developer Connection at address, and ask the watch the
    phone is connected to for its version. Returns (connection, info).

    Raises RuntimeError, saying what to look at, when either does not answer.
    """
    from libpebble2.exceptions import PebbleError, TimeoutError as NoAnswer

    try:
        pebble = _open(address)
    except (PebbleError, OSError) as e:
        raise RuntimeError(
            f"the Pebble app does not answer at {address} ({e}). Is the app in the "
            "foreground, its Developer Connection on, this its address, and the phone on "
            "the same network?") from None
    pebble.run_sync = _quiet_reader(pebble)
    try:
        pebble.run_async()  # fetches the watch's version
        return pebble, watch_info(pebble)
    except NoAnswer:
        disconnect(pebble)
        raise RuntimeError("the Pebble app answers, but no watch does: is the watch "
                           "connected to the app?") from None
    except Exception:
        disconnect(pebble)
        raise


def _open(address):
    """The Developer Connection, open. The time limit is for opening it only:
    once open it may be quiet for minutes, during an install."""
    import websocket
    from libpebble2.communication import PebbleConnection
    from libpebble2.communication.transports.websocket import WebsocketTransport

    pebble = PebbleConnection(WebsocketTransport(f"ws://{address}:{DEV_CONNECTION_PORT}/"))
    websocket.setdefaulttimeout(CONNECT_TIMEOUT)
    try:
        pebble.connect()
    finally:
        websocket.setdefaulttimeout(None)
    pebble.transport.ws.settimeout(None)
    return pebble


def _send(pebble, data):
    """Send to the app, giving up when it stops taking the data."""
    result = queue.Queue()

    def send():
        try:
            pebble.transport.ws.send_binary(data)
            result.put(None)
        except Exception as e:
            result.put(e)

    threading.Thread(target=send, daemon=True).start()
    try:
        error = result.get(timeout=SEND_TIMEOUT)
    except queue.Empty:
        error = f"not all of it was taken in {SEND_TIMEOUT} s"
    if error:
        raise RuntimeError(f"the bundle did not reach the Pebble app whole ({error}), so it "
                           "has nothing to install. Keep the app in the foreground and try again")


def _quiet_reader(pebble):
    """The connection's reader thread, ending without a traceback when the
    connection does: closed by us under it, or lost."""
    from websocket import WebSocketException

    run_sync = pebble.run_sync

    def run():
        try:
            run_sync()
        except (OSError, WebSocketException):
            pebble.transport.ws.shutdown()  # no longer connected

    return run


def disconnect(pebble):
    """Say goodbye, but do not wait for an answer: ws.close() would, for as
    long as the reader thread waits for a phone that says nothing."""
    ws = pebble.transport.ws
    try:
        ws.send_close()
        ws.sock.shutdown(socket.SHUT_RDWR)
    except Exception:
        pass  # already gone


def watch_info(pebble):
    v = pebble.watch_info
    bt = v.bt_address
    bt = ":".join(f"{b:02X}" for b in reversed(bt)) if isinstance(bt, (bytes, bytearray)) else str(bt)
    run, rec = v.running, v.recovery
    return {
        "serial": v.serial,
        "bt_address": bt,
        "board": v.board,
        "running": run.version_tag,
        "running_commit": run.git_hash,
        "in_recovery": bool(run.is_recovery),
        "dual_slot": bool(run.is_dual_slot),
        "slot": (0 if run.is_slot_0 else 1) if run.is_dual_slot else None,
        "recovery": rec.version_tag,
        "bootloader": v.bootloader_timestamp,
        "hardware_platform": int(run.hardware_platform),
        "recovery_platform": int(rec.hardware_platform),
    }


def updates_itself(pebble, info):
    """Whether the watch runs a SandOS that takes a firmware while it runs.

    Those before it never answer the app that an update starts, and the app
    would wait forever. They do not answer this question either: how much of
    an update they have.
    """
    if info["in_recovery"] or not info["running"].endswith("-sandos"):
        return False
    answered = threading.Event()
    handle = pebble._handle_watch_message

    def look(message):  # libpebble2 fails on the answer
        if message[2:4] == b"\x00\x12" and message[5:6] == b"\x0c":
            answered.set()
        else:
            handle(message)

    pebble._handle_watch_message = look
    pebble.send_raw(struct.pack(">HHBB", 2, 0x0012, 0, 0x0B))
    return answered.wait(5)


def print_watch(info):
    for key in ("serial", "bt_address", "board", "running", "running_commit", "in_recovery",
                "slot", "recovery", "bootloader", "hardware_platform", "recovery_platform"):
        print(f"  {key + ':':18} {info.get(key)}")


def confirm(serial, action):
    """Have the user type the last four characters of the serial."""
    tail = serial[-4:]
    print(f"\nAbout to {action}.")
    answer = input("Type the last 4 characters of the dev watch's serial to go on: ")
    if answer.strip().upper() != tail.upper():
        raise Refused("confirmation did not match: nothing was sent")


def install_bundle(address, path, identity):
    """Have the Pebble app install the bundle, then follow it to the end.

    The watch the phone is connected to is checked against the dev watch and
    the bundle's hardware revision right before sending. The app then installs
    over Bluetooth, after a reboot into PRF when the bundle has nothing for
    the slot that is not running. The connection may drop while the watch
    reboots; the tool reconnects to the app only to hear the result.
    """
    from libpebble2.communication.transports.websocket import MessageTargetPhone
    from libpebble2.communication.transports.websocket.protocol import (
        WebSocketInstallStatus,
        WebSocketPhoneAppLog,
    )

    with open(path, "rb") as f:
        data = f.read()
    pebble, info = connect(address)
    problems = check_identity(info, identity)
    problems += check_hardware(info, check_bundle(path)[0].get("hwrev"))
    if problems:
        raise Refused("; ".join(problems))

    events = queue.Queue()

    def listen(conn):
        return [
            conn.register_transport_endpoint(
                MessageTargetPhone, WebSocketPhoneAppLog,
                lambda m: events.put(("log", m.payload))),
            conn.register_transport_endpoint(
                MessageTargetPhone, WebSocketInstallStatus,
                lambda m: events.put(("status", m.status))),
        ]

    listen(pebble)
    print(f"Sending {os.path.basename(path)} ({len(data)} bytes) to the Pebble app")
    _send(pebble, bytes([INSTALL_FIRMWARE]) + data)

    deadline = time.monotonic() + INSTALL_TIMEOUT
    while time.monotonic() < deadline:
        try:
            kind, value = events.get(timeout=1)
        except queue.Empty:
            if not pebble.transport.connected:
                print("The phone closed the connection (the watch is rebooting); reconnecting")
                pebble = _reconnect(address, deadline)
                listen(pebble)
            continue
        if kind == "status":
            if value != WebSocketInstallStatus.StatusCode.Success:
                raise RuntimeError(f"the Pebble app reports the install failed ({value})")
            print("The Pebble app reports the install succeeded")
            return
        if value == "Unknown operation.":
            raise RuntimeError("this Pebble app cannot install firmware: update it")
        print(f"  app: {value}")
    raise RuntimeError(f"no result from the Pebble app in {INSTALL_TIMEOUT // 60} minutes: "
                       "look at the watch and the app")


def _reconnect(address, deadline):
    while time.monotonic() < deadline:
        time.sleep(RECONNECT_INTERVAL)
        try:
            pebble = _open(address)
            threading.Thread(target=_quiet_reader(pebble), daemon=True).start()
            return pebble
        except Exception:
            continue
    raise RuntimeError("could not reconnect to the phone")


def fail(msg):
    print(f"REFUSED: {msg}", file=sys.stderr)
    sys.exit(2)

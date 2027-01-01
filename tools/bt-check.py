#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Checks Bluetooth end to end in the emulator: phones played by Bumble, on a
simulated radio, find the watch, pair with it and speak the Pebble protocol.

    . tools/env.sh && tools/bt-check.py [--build build/qemu_bt]

The build needs the emulator's HCI port: pbl configure ... -DCONFIG_NIMBLE_HCI_DRIVER=y.
The virtual controllers and the phone are those of PebbleOS's integration
tests (third_party/pebbleos/tests/integration/harness/ble). They cover both hosts and
the protocols above them, not a radio.

Logs, HCI traces (btsnoop) and screenshots go to BUILD/bt-check.
"""
import argparse
import os
import re
import shutil
import socket
import subprocess
import sys
import time
import warnings

warnings.simplefilter("ignore", SyntaxWarning)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.environ["PEBBLEOS_BASE"], "tests", "integration"))

from harness.ble import AUTO, FORWARD, REVERSED, BleLink  # noqa: E402
from harness.ble.apple import (AMS, ANCS, WRITE_NOT_PERMITTED, Action, Category, Command,  # noqa: E402
                               EventFlag, PlaybackState, RemoteCommand)
from harness.ble.transport import BleTransport  # noqa: E402
from harness.ble.virtual import WATCH_ADDRESS, VirtualLink  # noqa: E402
from harness.connections import start_protocol  # noqa: E402
from libpebble2.protocol.system import (Ping, PingPong, SetUTC, TimeMessage,  # noqa: E402
                                        WatchVersion, WatchVersionRequest)
from libpebble2.services.notifications import Notifications  # noqa: E402
from libpebble2.services.screenshot import Screenshot  # noqa: E402

KEYS = {"up": "up", "down": "down", "select": "right", "back": "left"}
PAIRING_NOT_SUPPORTED = 5  # SMP
MIN_STACK_LEFT = 200


class Watch:
    """The emulated watch: its console log, buttons and screen."""

    def __init__(self, build, out, link):
        self.build, self.out, self.link = build, out, link
        self.log_path = os.path.join(build, "qemu-out", "uart3.log")
        self.process = None
        self.boots = 0

    def boot(self, keep_flash):
        if self.boots:
            self.link.power_cycle_watch()
        self.boots += 1
        env = dict(os.environ, BT_PORT=str(self.link.watch_port))
        if keep_flash:
            env["KEEP_FLASH"] = "1"
        if os.path.exists(self.log_path):
            os.remove(self.log_path)
        self.process = subprocess.Popen(
            [os.path.join(ROOT, "tools", "qemu-headless.sh"), self.build, "200"],
            env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.wait("sandos: system up", 20)
        self.wait("sandos: Bluetooth up", 20)

    def log(self):
        try:
            with open(self.log_path, errors="replace") as f:
                return f.read().replace("\r", "")
        except OSError:
            return ""

    def mark(self):
        return len(self.log())

    def wait(self, pattern, timeout=10, since=0):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if m := re.search(pattern, self.log()[since:]):
                return m
            time.sleep(0.05)
        raise TimeoutError(f"the watch did not log {pattern!r} in {timeout} s")

    def monitor(self, line):
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(5)
            s.connect(os.path.join(self.build, "qemu-out", "mon.sock"))
            self._prompt(s)
            s.sendall((line + "\n").encode())
            self._prompt(s)

    @staticmethod
    def _prompt(s):
        data = b""
        while not data.rstrip().endswith(b"(qemu)"):
            chunk = s.recv(4096)
            if not chunk:
                raise ConnectionError("the monitor closed")
            data += chunk

    def press(self, *buttons):
        for b in buttons:
            self.monitor(f"sendkey {KEYS[b]}")
            time.sleep(0.5)

    def shot(self, name):
        time.sleep(0.4)
        ppm = os.path.join(self.out, name + ".ppm")
        self.monitor(f"screendump {ppm}")
        from PIL import Image
        Image.open(ppm).save(os.path.join(self.out, name + ".png"))
        os.remove(ppm)

    def stop(self):
        if self.process and self.process.poll() is None:
            try:
                self.monitor("quit")
            except OSError:
                pass  # it closes the monitor as it goes
            self.process.wait(timeout=10)


class Phone:
    """A phone with the Pebble app. `answer` is the button pressed on the
    watch when it asks to confirm, None if it must not ask."""

    def __init__(self, watch, address, name, ppogatt=REVERSED, services=()):
        self.watch, self.name = watch, name
        self.asked = []  # (code on the phone, code on the watch)
        self.answer = None
        self.shot = None
        tag = address.replace(":", "")
        self.link = BleLink(
            AUTO, watch.link.host_controller, address=address, name=name, ppogatt=ppogatt,
            services=services,
            keystore=os.path.join(watch.out, f"keys-{tag}.json"),
            snoop=os.path.join(watch.out, f"btsnoop-{tag}-{{instance}}.log"))
        self.link.compare_numbers = self._compare
        self.since = 0
        self.pebble = None

    def _compare(self, number):
        code = self.watch.wait(r"pairing with (.*), code (\d{6})", 10, self.since)
        self.asked.append((f"{number:06d}", code.group(2), code.group(1)))
        if self.shot:
            self.watch.shot(self.shot)
        if self.answer:
            time.sleep(0.5)
            self.watch.press(self.answer)
        return True

    def connect(self, answer=None, shot=None, watch=AUTO):
        self.answer, self.shot = answer, shot
        self.asked = []
        self.since = self.watch.mark()
        self.link.watch = watch
        self.link.open(60)
        self.pebble = start_protocol(BleTransport(self.link))
        return self

    def disconnect(self):
        self.pebble = None
        self.link.close()


class Checks:
    def __init__(self):
        self.failed = 0

    def __call__(self, name, ok, detail=""):
        self.failed += not ok
        print(f"{name}: {'ok' if ok else 'FAILED'} {detail}".rstrip(), flush=True)


def check_negotiation(check, watch, pebble, what):
    """What the Pebble app asks before it takes the watch for connected
    (mobileapp's Negotiator.kt): it waits for an answer to each, or drops the
    link after 20 s."""
    import queue
    import struct
    answers = queue.Queue()
    handle = pebble.register_raw_inbound_handler(answers.put)

    def ask(endpoint, payload):
        pebble.send_raw(struct.pack(">HH", len(payload), endpoint) + payload)
        end = time.monotonic() + 5
        while (left := end - time.monotonic()) > 0:
            try:
                packet = answers.get(timeout=left)
            except queue.Empty:
                break
            if struct.unpack(">H", packet[2:4])[0] == endpoint:
                return packet[4:]
        return b""

    version = ask(0x10, b"\x00")
    recovery = version[1 + 47 + 4:][:32].rstrip(b"\x00")
    check(f"{what}: recovery version", re.match(rb"v?\d+\.\d+", recovery), recovery.decode(errors="replace"))
    color = ask(0x1389, b"\x00\x09mfg_color")
    check(f"{what}: colour", len(color) == 6 and color[:2] == b"\x01\x04", color.hex())
    running = ask(0x34, b"\x03")
    check(f"{what}: running app", len(running) == 17 and running[0] == 1, running.hex())
    pebble.unregister_endpoint(handle)


def check_protocol(check, watch, phone, what):
    pebble = phone.pebble
    cookie = 0x1234ABCD
    pong = pebble.send_and_read(PingPong(command=0, cookie=cookie, message=Ping(idle=False)),
                                PingPong, timeout=5)
    check(f"{what}: ping", pong.command == 1 and pong.cookie == cookie)
    v = pebble.send_and_read(WatchVersion(command=0, data=WatchVersionRequest()), WatchVersion,
                             timeout=5).data
    address = bytes(v.bt_address)[::-1].hex(":").upper()
    check(f"{what}: version", v.running.version_tag.endswith("-sandos") and address == WATCH_ADDRESS,
          f"{v.running.version_tag} {v.serial} {address}")
    check_negotiation(check, watch, pebble, what)
    since = watch.mark()
    Notifications(pebble).send_notification(
        subject="Plans", message="Lunch at noon? " + "We could try the new place. " * 12, sender="Alice")
    try:
        watch.wait("sandos: notification from Alice", 5, since)
        check(f"{what}: notification", True)
        started = time.time()
        rows = Screenshot(pebble).grab_image()
        check(f"{what}: screenshot", len(rows) == 228 and len(set(map(bytes, rows))) > 5,
              f"{time.time() - started:.1f} s")
    except TimeoutError as e:
        check(f"{what}: notification", False, str(e))


def check_iphone(check, watch, phone, ancs):
    """Notifications of iOS itself (ANCS), the phone connected and left so."""

    def logs(what, pattern, act, timeout=5):
        since = watch.mark()
        result = act()
        try:
            watch.wait(pattern, timeout, since)
            check(f"iPhone: {what}", True)
        except TimeoutError as e:
            check(f"iPhone: {what}", False, str(e))
        return result

    def posted(sender):
        return f"sandos: notification from {sender}\n"

    def set_clock():
        phone.pebble.send_packet(TimeMessage(kind=3, message=SetUTC(
            unix_time=int(time.time()), utc_offset=0, tz_name="UTC")))
        time.sleep(0.5)

    ancs.clock = time.time
    set_clock()
    ancs.wait_subscribed()
    asked = ancs.requests.mark()
    first = logs("a message", posted("Carol"), lambda: ancs.post(
        "Dinner at eight? I found a place with a garden \u2068right\u2069 by the river.", title="\u2068Carol\u2069"))
    watch.shot("iphone")
    logs("cleared on the phone", "sandos: notification removed", lambda: ancs.remove(first.uid))
    watch.shot("iphone-cleared")
    second = logs("another", posted("Dan"), lambda: ancs.post("On my way", title="Dan"))
    names = [r for r in ancs.requests.since(asked) if r.command == Command.GET_APP_ATTRIBUTES]
    check("iPhone: the app's name is asked once", len(names) == 1)
    logs("changed on the phone", "sandos: notification changed",
         lambda: ancs.modify(second.uid, message="Running late"))
    logs("a silent one", r"notification from Erin \(quiet\)",
         lambda: ancs.post("Shh", title="Erin", flags=EventFlag.SILENT))
    logs("without a title, the app's name", posted("WhatsApp"),
         lambda: ancs.post("Backup finished", app_id="net.whatsapp.WhatsApp"))
    logs("a long one", posted("Frank"), lambda: ancs.post("All work and no play. " * 60, title="Frank"))

    # Done with it on the watch: Select in the popup
    message = logs("one to clear", posted("Ivan"), lambda: ancs.post(
        "Read me", title="Ivan", negative_action="Clear"))
    time.sleep(0.5)
    watch.press("select")
    act = ancs.wait_action(message.uid, 5)
    check("iPhone: cleared on the phone from the watch", act.action == Action.NEGATIVE)
    ancs.remove(message.uid)

    for button, action in (("up", Action.POSITIVE), ("down", Action.NEGATIVE)):
        call = logs("a call", posted("Judy"), lambda: ancs.post(
            "Incoming Call", title="Judy", app_id="com.apple.mobilephone", category=Category.INCOMING_CALL,
            positive_action="Answer", negative_action="Decline"))
        time.sleep(1)
        watch.shot("iphone-call")
        watch.press(button)
        act = ancs.wait_action(call.uid, 5)
        check(f"iPhone: {button} on a call", act.action == action)
        logs("the call is over", "sandos: notification removed", lambda: ancs.remove(call.uid))
    watch.shot("iphone-call-over")

    def burst():
        for i in range(60):
            ancs.post("One of many", title=f"Burst {i}")
    logs("the last of 60 at once", posted("Burst 59"), burst, 20)

    check_app_settings(check, watch, phone, ancs, logs, posted)

    # While away. iOS then tells of all it has, as there before.
    phone.disconnect()
    watch.wait("sandos: phone disconnected", 5, phone.since)
    phone.connect()
    ancs.wait_subscribed()
    since = watch.mark()
    ancs.post("Long gone", title="Old", flags=EventFlag.PRE_EXISTING, date=time.time() - 3600)
    ancs.post("You were away", title="Missed", flags=EventFlag.PRE_EXISTING)
    watch.wait(posted("Missed"), 5, since)
    check("iPhone: what came while away, and nothing older", "from Old" not in watch.log()[since:])

    # The user does not share notifications with the watch
    ancs.control_point_error = WRITE_NOT_PERMITTED
    logs("not shared: the watch says so", posted("No notifications"), lambda: ancs.post("?", title="Gina"))
    watch.shot("iphone-denied")
    ancs.control_point_error = None
    logs("shared again", posted("Heidi"), lambda: ancs.post("Hello", title="Heidi"))


def check_app_settings(check, watch, phone, ancs, logs, posted):
    """What the user chose for an app in the Pebble app: BlobDB's database 6."""
    import queue
    import struct
    pebble = phone.pebble
    inbound = queue.Queue()
    handle = pebble.register_raw_inbound_handler(inbound.put)

    def receive(endpoint, timeout=5):
        end = time.monotonic() + timeout
        while (left := end - time.monotonic()) > 0:
            try:
                packet = inbound.get(timeout=left)
            except queue.Empty:
                break
            if struct.unpack(">H", packet[2:4])[0] == endpoint:
                return packet[4:]
        return b""

    def send(endpoint, payload):
        pebble.send_raw(struct.pack(">HH", len(payload), endpoint) + payload)

    def choose(app_id, *attributes):
        value = struct.pack("<IBB", 0, len(attributes), 0) + b"".join(
            struct.pack("<BH", i, len(v)) + v for i, v in attributes)
        key = app_id.encode()
        send(0xB1DB, struct.pack("<BHBB", 1, 77, 6, len(key)) + key + struct.pack("<H", len(value)) + value)
        answer = receive(0xB1DB)
        check(f"iPhone: settings of {app_id} taken", answer == struct.pack("<HB", 77, 1), answer.hex())

    app = "com.example.news"
    logs("from an app not known", posted("Kim"), lambda: ancs.post("News", title="Kim", app_id=app))
    told = receive(0xB2DB)
    check("iPhone: the Pebble app is told of it, as of 1970",
          told[:1] == b"\x08" and told[3:8] == b"\x06" + bytes(4) and app.encode() in told, told.hex())
    send(0xB2DB, b"\x88" + told[1:3] + b"\x01")

    choose(app, (30, b"News"), (40, b"\x7f"))
    logs("from a muted app, left out", f"sandos: notification left out, {app} is muted",
         lambda: ancs.post("More news", title="Muted", app_id=app))
    choose(app, (30, b"News"), (40, b"\x00"), (51, b"\x01\x00\x00\x00sport\x00"))
    logs("with a filtered word, left out", f"sandos: notification left out, {app} is filtered",
         lambda: ancs.post("Sports today", title="Filtered", app_id=app))
    logs("allowed again", posted("Lee"), lambda: ancs.post("Quiet day", title="Lee", app_id=app))
    check("iPhone: nothing of those left out", not re.search("from (Muted|Filtered)", watch.log()))
    watch.wait("sandos: settings of 1 apps kept", 5)
    pebble.unregister_endpoint(handle)


async def read_battery(peer):
    from bumble.core import UUID
    service, = peer.get_services_by_uuid(UUID.from_16_bits(0x180F))
    await service.discover_characteristics()
    level, = service.get_characteristics_by_uuid(UUID.from_16_bits(0x2A19))
    return bytes(await level.read_value())


def check_music(check, watch, ams):
    """What plays on an iPhone (AMS), in the Music app: the launcher's
    seventh entry. A notification is open."""

    def sent(what, command, act):
        since = ams.commands.mark()
        act()
        try:
            ams.wait_command(command, 5, since)
            check(f"music: {what}", True)
        except Exception as e:  # noqa: BLE001
            check(f"music: {what}", False, f"{e!r}, sent {ams.commands.since(since)}")

    ams.set_volume(0.6)
    ams.play("Sinnerman", artist="Nina Simone", album="Pastel Blues", duration=622, elapsed=61)
    time.sleep(0.5)
    check("music: nothing is asked for while nobody looks", not ams.registrations.since(0))
    since = watch.mark()
    watch.press("back", "select", *["down"] * 6, "select")
    watch.wait("sandos: playing Sinnerman", 5, since)
    check("music: what plays", True)
    watch.shot("music")
    sent("select plays and pauses", RemoteCommand.TOGGLE_PLAY_PAUSE, lambda: watch.press("select"))
    ams.set_playback(PlaybackState.PAUSED, elapsed=70)
    sent("down goes to the next", RemoteCommand.NEXT_TRACK, lambda: watch.press("down"))
    ams.set_track("Don't Let Me Be Misunderstood, the long version of the title", artist="Nina Simone", duration=165)
    watch.wait("sandos: playing Don't", 5, since)
    watch.shot("music-paused")
    sent("up goes to the one before", RemoteCommand.PREVIOUS_TRACK, lambda: watch.press("up"))

    watch.press("back")
    since = watch.mark()
    ams.set_track("Unheard")
    time.sleep(0.5)
    check("music: closed, it no longer listens", "Unheard" not in watch.log()[since:])


def refused(connect):
    """The SMP error a pairing ended with, None if it did not fail so."""
    from bumble.core import ProtocolError
    try:
        connect()
    except ProtocolError as e:
        return e.error_code if e.error_namespace == "smp" else None
    return None


def bob_again(watch, bob, alice):
    alice.disconnect()
    watch.wait("sandos: phone disconnected", 5, alice.since)
    bob.connect(watch=WATCH_ADDRESS)


def check_memory(check, watch):
    """The threads' stacks and the kernel heap, after all of the above. The
    System app, next to Bluetooth in the launcher, prints them."""
    since = watch.mark()
    watch.press("select", "down", "down", "down", "down", "select")
    heap = watch.wait(r"sandos: kernel heap: .* one block", 5, since)
    log = watch.log()[since:]
    low = []
    for name, unused, size in re.findall(r"sandos: thread (.*): (\d+) of (\d+) B", log):
        print(f"  {name}: {int(size) - int(unused)} of {size} B of stack used")
        if int(unused) < MIN_STACK_LEFT:
            low.append(name)
    print(f"  {heap.group(0)[5:]}")
    check(f"every stack has {MIN_STACK_LEFT} B to spare", not low, " ".join(low))


def run(check, watch):
    ancs, ams = ANCS(), AMS()  # Alice has an iPhone, Bob does not
    alice = Phone(watch, "F0:BB:1E:00:00:01", "Alice's phone", services=[ancs, ams])
    bob = Phone(watch, "F0:BB:1E:00:00:02", "Bob's phone", ppogatt=FORWARD)
    try:
        watch.boot(keep_flash=False)

        # Refused on the watch, then accepted
        error = refused(lambda: alice.connect(answer="down", shot="pairing"))
        check("refusing on the watch fails the pairing", error is not None, f"SMP error {error}")
        watch.shot("refused")
        alice.disconnect()
        watch.wait("sandos: Bluetooth not paired")

        alice.connect(answer="up")
        code = alice.asked and alice.asked[0]
        check("the codes match", bool(code) and code[0] == code[1], str(code))
        check("the watch shows the phone's name", bool(code) and code[2] == "Alice's phone")
        watch.wait("sandos: phone connected")
        watch.shot("paired")
        check_protocol(check, watch, alice, "watch's service")
        check_iphone(check, watch, alice, ancs)
        level = alice.link._run(read_battery(alice.link._peer), 5)
        check("the phone reads the battery level", len(level) == 1 and 1 <= level[0] <= 100, str(list(level)))
        check_music(check, watch, ams)

        # Again, with the bond
        alice.disconnect()
        watch.wait("sandos: phone disconnected")
        alice.connect()
        check("the phone reconnects without asking", not alice.asked)
        alice.disconnect()

        # Another phone is not let in
        error = refused(lambda: bob.connect(watch=WATCH_ADDRESS))
        check("another phone is turned away", error == PAIRING_NOT_SUPPORTED and not bob.asked,
              f"SMP error {error}")
        bob.disconnect()

        # Across a reboot
        watch.stop()
        shutil.copy(watch.log_path, os.path.join(watch.out, "boot1.log"))
        watch.boot(keep_flash=True)
        alice.connect()
        check("the phone reconnects after a reboot", not alice.asked)
        check_protocol(check, watch, alice, "after a reboot")
        ancs.wait_subscribed()
        since = watch.mark()
        ancs.post("The watch was off", title="Nora", flags=EventFlag.PRE_EXISTING)
        watch.wait("sandos: notification from Nora\n", 5, since)
        check("after a reboot: what the iPhone got meanwhile pops up", True)
        since = watch.mark()
        ancs.post("All work and no play. " * 60, title="Ivan")
        watch.wait("sandos: notification from Ivan", 5, since)
        check("after a reboot: iPhone notification", True)
        since = watch.mark()
        ancs.post("Sports today", title="Filtered", app_id="com.example.news")
        watch.wait("left out, com.example.news is filtered", 5, since)
        check("after a reboot: iPhone's app settings kept", True)

        # Forgotten from the Bluetooth screen: the launcher's fifth entry
        time.sleep(0.5)  # it is told of before it shows
        watch.press("back")  # the notification
        since = watch.mark()
        watch.press("select", "down", "down", "down", "select")
        watch.shot("bluetooth")
        watch.press("select")
        watch.shot("forget")
        watch.press("select")
        watch.wait("phones paired: 0", 5, since)
        alice.link.wait_disconnected(5)
        check("forgetting the phone drops it", True)
        watch.shot("forgotten")
        alice.disconnect()

        # The next phone, hosting the service itself
        bob.connect(answer="up")
        check("the next phone pairs", bool(bob.asked) and bob.asked[0][0] == bob.asked[0][1])
        check_protocol(check, watch, bob, "phone's service")

        # Lost in the middle of it all: the watch notices, and is found again
        since = watch.mark()
        bob.link.drop()
        watch.wait("sandos: phone disconnected", 10, since)
        bob.connect()
        check("the phone comes back after a drop", not bob.asked)
        bob.disconnect()

        # A phone that lost its keys, or a new one: only with the screen open
        time.sleep(3)  # "Paired", in front of the notification, closes by itself
        watch.press("back")  # the notification
        watch.press("select", "down", "down", "down", "select")
        alice.connect(answer="up")
        check("the Bluetooth screen lets a new phone in", bool(alice.asked))
        watch.wait("phones paired: 1", 5, alice.since)
        time.sleep(3.5)  # "Paired" closes by itself
        error = refused(lambda: bob_again(watch, bob, alice))
        check("the phone it replaced is turned away", error == PAIRING_NOT_SUPPORTED and not bob.asked,
              f"SMP error {error}")
        bob.disconnect()

        check_memory(check, watch)

        # Gone for 25 s by now, or soon: the first time in this boot
        watch.wait("sandos: Bluetooth phone out of reach", 27)
        check("the watch notices that the phone is gone",
              watch.log().count("sandos: Bluetooth phone out of reach") == 1)
    finally:
        for phone in (alice, bob):
            try:
                phone.disconnect()
            except Exception as e:  # noqa: BLE001
                print(f"  closing {phone.name}: {e!r}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--build", default=os.path.join(ROOT, "build", "qemu_bt"))
    args = parser.parse_args()
    build = os.path.abspath(args.build)
    out = os.path.join(build, "bt-check")
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    link = VirtualLink(os.path.join(out, "virtual.log"))
    link.start()
    watch = Watch(build, out, link)
    check = Checks()
    start = time.monotonic()
    try:
        run(check, watch)
    except Exception as e:  # noqa: BLE001
        import traceback
        traceback.print_exc()
        check("ran to the end", False, repr(e))
        print("\n".join("  watch: " + line for line in watch.log().splitlines()[-40:]))
    finally:
        watch.stop()
        link.stop()
    if re.search(r"crashed|panic|assert|lost event", watch.log(), re.I):
        check("the watch's log is clean", False)
    print(f"bt-check: {'FAIL' if check.failed else 'PASS'} ({time.monotonic() - start:.0f} s, {out})")
    sys.exit(1 if check.failed else 0)


if __name__ == "__main__":
    main()

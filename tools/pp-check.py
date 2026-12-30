#!/usr/bin/env python3
"""Talk to the watch as the phone would, over the emulator's console:
ping, read the watch's versions, set and read its time, take a screenshot,
send a notification, timeline pins and a reminder that comes due.

    CONSOLE_PORT=23456 tools/qemu-headless.sh build/qemu_watch 40 &
    tools/pp-check.py localhost:23456

Run with PebbleOS's venv (tools/env.sh): libpebble2 and pbl-console.
"""
import struct
import sys
import threading
import time
import uuid
import warnings

warnings.simplefilter("ignore", SyntaxWarning)

from libpebble2.communication import PebbleConnection
from libpebble2.services.blobdb import BlobDBClient
from libpebble2.services.notifications import Notifications
from libpebble2.services.screenshot import Screenshot
from libpebble2.protocol.blobdb import BlobDatabaseID, BlobStatus
from libpebble2.protocol.system import (GetTimeRequest, GetTimeResponse, Ping, PingPong,
                                        SetUTC, TimeMessage, WatchVersion, WatchVersionRequest)
from libpebble2.protocol.timeline import TimelineAttribute, TimelineItem
from pblconsole.link import ConsoleLink
from pblconsole.protocol import FrameTransport

addr = sys.argv[1] if len(sys.argv) > 1 else "localhost:23456"
logs = []
link = ConsoleLink(f"socket://{addr}", on_log=lambda line, m: logs.append(line))
for _ in range(50):
    try:
        link.open()
        break
    except Exception:
        time.sleep(0.2)
# Connect once the system is up, as a phone would to a running watch.
deadline = time.time() + 20
while not any("sandos: system up" in line for line in logs) and time.time() < deadline:
    time.sleep(0.1)
pebble = PebbleConnection(FrameTransport(link))
pebble.connect()
ok = True


def dump_logs():
    for line in logs:
        print("  watch:", line.strip())


try:
    # Also asks for the watch's versions, as the phone app does first.
    pebble.run_async()
except Exception as e:
    print(f"connect: FAILED {e!r}")
    time.sleep(0.5)
    dump_logs()
    sys.exit(1)


def check(name, cond, detail=""):
    global ok
    ok &= bool(cond)
    print(f"{name}: {'ok' if cond else 'FAILED'} {detail}")


pong = pebble.send_and_read(PingPong(command=0, cookie=0x1234ABCD, message=Ping(idle=False)),
                            PingPong, timeout=5)
check("ping", pong.command == 1 and pong.cookie == 0x1234ABCD, f"cookie {pong.cookie:#x}")

v = pebble.send_and_read(WatchVersion(command=0, data=WatchVersionRequest()), WatchVersion,
                         timeout=5).data
check("version", v.running.version_tag.endswith("-sandos"),
      f"{v.running.version_tag!r}, platform {v.running.hardware_platform:#x}, "
      f"board {v.board!r}, capabilities {v.capabilities:#x}")
# Without it the phone app sends no weather.
check("reports the weather app", v.capabilities & 1 << 11)

now = int(time.time())
pebble.send_packet(TimeMessage(kind=3, message=SetUTC(unix_time=now, utc_offset=-300,
                                                      tz_name="America/New_York")))
t = pebble.send_and_read(TimeMessage(kind=0, message=GetTimeRequest()), TimeMessage,
                         timeout=5).message
local = now - 300 * 60
check("time", abs(t.time - local) <= 2, f"watch local {t.time}, expected {local}")

# Timeline items, as the phone app sends calendar events. The clock is set
# close to a full minute, when reminders are looked at.
blobdb = BlobDBClient(pebble)
minute = now - now % 60 + 60


CALENDAR_APP = uuid.UUID("6c6c6fc2-1912-4d25-8396-3547d1dfac5b")


def insert(database, start, title, minutes=0, **attributes):
    """Sends an item and returns the watch's answer."""
    ids = {"title": 1, "subtitle": 2, "body": 3, "location": 11, "headings": 25, "paragraphs": 26}
    key, answer, answered = uuid.uuid4(), [], threading.Event()
    item = TimelineItem(
        item_id=key, parent_id=CALENDAR_APP, timestamp=start, duration=minutes,
        type=TimelineItem.Type.Pin if database == BlobDatabaseID.Pin else TimelineItem.Type.Reminder,
        flags=0, layout=1, actions=[],
        attributes=[TimelineAttribute(attribute_id=ids[k], content=v.encode())
                    for k, v in dict(attributes, title=title).items()])
    blobdb.insert(database, key, item.serialise(), lambda status: (answer.append(status), answered.set()))
    answered.wait(5)
    return answer[0] if answer else None


answers = [
    insert(BlobDatabaseID.Pin, minute - 5 * 3600, "Breakfast", 30),
    insert(BlobDatabaseID.Pin, minute + 600, "Stand-up", 15, location="Room 2",
           headings="\0Attendees\0Calendar",
           paragraphs="What we did.\nWhat is next, and what is in the way.\0Alice, Bob\0Work"),
    insert(BlobDatabaseID.Pin, minute + 86400, "Dentist", 60, location="Main Street 5", body="Bring the card.",
           headings="Calendar", paragraphs="Family and friends"),
    insert(BlobDatabaseID.Reminder, minute, "Stand-up", location="Room 2"),
]
check("timeline", answers == [BlobStatus.Success] * 4, answers)
pebble.send_packet(TimeMessage(kind=3, message=SetUTC(unix_time=minute - 2, utc_offset=-300,
                                                      tz_name="America/New_York")))


def weather(name, says, here, *numbers):
    """A place, as BlobDB's weather database has it (version 3)."""
    strings = b"".join(struct.pack("<H", len(t.encode())) + t.encode() for t in (name, says))
    record = struct.pack("<BhBhhBhhIB", 3, *numbers, now, here) + struct.pack("<H", len(strings)) + strings
    answer, answered = [], threading.Event()
    blobdb.insert(5, uuid.uuid4(), record, lambda status: (answer.append(status), answered.set()))
    answered.wait(5)
    return answer[0] if answer else None


answers = [weather("Lisbon", "Sunny", 0, 17, 7, 18, 9, 0, 16, 10),
           weather("New York", "Light snow", 1, -2, 2, 1, -6, 8, 3, -1)]
check("weather", answers == [BlobStatus.Success] * 2, answers)
deadline = time.time() + 6
while time.time() < deadline and not any("sandos: reminder" in line for line in logs):
    time.sleep(0.1)
check("reminder", any("sandos: reminder" in line for line in logs))

# A notification, as libpebble2 sends one (BlobDB insert, notification db).
Notifications(pebble).send_notification(subject="Plans", message="Lunch at noon? We could try the new place on Main Street.", sender="Alice")
time.sleep(1)
check("notification", any("sandos: notification from Alice" in line for line in logs))

# The popup is on the screen. A second screenshot while the first is sent is
# turned down, so ask one at a time.
started = time.time()
rows = Screenshot(pebble).grab_image()
colors = {bytes(row[i:i + 3]) for row in rows for i in range(0, len(row), 3)}
check("screenshot", len(rows) == 228 and len(rows[0]) == 200 * 3 and len(colors) > 2,
      f"{len(rows[0]) // 3}x{len(rows)}, {len(colors)} colours, {time.time() - started:.1f} s")
if len(sys.argv) > 2:
    with open(sys.argv[2], "wb") as f:
        f.write(b"P6 200 228 255\n" + b"".join(bytes(row) for row in rows))

time.sleep(0.5)
dump_logs()
print("pp-check:", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)

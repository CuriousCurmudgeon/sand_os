#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Checks the alarms in the emulator, setting its clock as a phone would: one
is added with the buttons, rings, comes back in front of a notification, is
snoozed, and rings again after a reboot. About 40 s.

    tools/run-elixir.sh Watch elixir/watch 5     # build it
    tools/alarm-check.py                         # with PebbleOS's venv

Leaves pictures in build/qemu_watch/alarm-check.
"""

import calendar
import os
import sys
import time

import screenshots
from libpebble2.protocol.system import SetUTC, TimeMessage
from libpebble2.services.notifications import Notifications

OUT = os.path.join(screenshots.BUILD, "alarm-check")


def main():
    os.makedirs(OUT, exist_ok=True)
    failed = []

    def check(what, ok):
        print(f"{what}: {'ok' if ok else 'FAILED'}", flush=True)
        if not ok:
            failed.append(what)

    def clock(day, h, m, s):
        t = calendar.timegm((2026, 12, day, h, m, s))
        watch.phone.send_packet(TimeMessage(kind=3, message=SetUTC(unix_time=t, utc_offset=0, tz_name="UTC")))
        time.sleep(0.5)

    def says(what, text, seconds=6, since=0):
        end = time.time() + seconds
        while not any(text in line for line in watch.logs[since:]):
            if time.time() > end:
                check(what, False)
                return
            time.sleep(0.05)
        check(what, True)

    def shot(name):
        watch.shot().save(os.path.join(OUT, name + ".png"))

    def quiet(what, text, since):
        time.sleep(1)
        check(what, not any(text in line for line in watch.logs[since:]))

    watch = screenshots.Watch()
    try:
        clock(29, 6, 50, 0)
        watch.open(screenshots.entries()[0].index("SandOS.Alarm.App"))
        shot("empty")
        watch.press("select")
        watch.press("up", "down")
        shot("time")
        watch.press("select", "select")
        shot("alarm")
        watch.press("select", "down", "select", "back")  # every day
        shot("list")
        watch.press("back")

        clock(29, 6, 59, 58)
        says("it rings", "alarm of 7:00 rings")
        shot("rings")
        n = len(watch.logs)
        Notifications(watch.phone).send_notification(subject="Early", message="Are you up?", sender="Alice")
        says("a notification comes", "notification from Alice", since=n)
        time.sleep(1.5)
        shot("in-front-again")
        n = len(watch.logs)
        watch.press("up")
        says("up snoozes", "alarm snoozed", since=n)
    finally:
        watch.monitor.sendall(b"quit\n")
        watch.run.wait(10)

    os.environ["KEEP_FLASH"] = "1"
    watch = screenshots.Watch()
    try:
        time.sleep(3.5)
        clock(29, 7, 8, 58)
        quiet("not before its time", "rings", 0)
        clock(29, 7, 9, 58)
        says("it rings again after a reboot", "alarm of 7:00 rings")
        time.sleep(0.5)
        watch.press("down")
        says("down dismisses", "alarm dismissed")
        n = len(watch.logs)
        clock(29, 7, 19, 58)
        time.sleep(2)
        quiet("dismissed, it stays quiet", "rings", n)
        clock(30, 6, 59, 58)
        says("and the next day", "alarm of 7:00 rings", since=n)
        time.sleep(0.5)
        watch.press("back")
        says("back snoozes", "alarm snoozed", since=n)
        check("nothing crashed", not any("crash" in line for line in watch.logs))
    finally:
        watch.monitor.sendall(b"quit\n")
        watch.run.wait(10)
    print("alarm-check:", "FAIL" if failed else "PASS")
    sys.exit(bool(failed))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
#
# Plays the phone side of the Jira app (elixir/apps/jira) over the
# emulator's console: what jira_pebble's PebbleKit JS does, with a made-up
# sprint instead of Jira Cloud. When the app starts (app run state), it sends
# the sprint and its columns; when the app asks for a column, its issues.
# Each message waits for the watch's ack, as Pebble.sendAppMessage is paced
# in index.js.
#
#   CONSOLE_PORT=23456 tools/qemu-headless.sh build/qemu_emery_watch 60 &
#   tools/jira-phone.py [host:port] [seconds]

import queue
import sys
import threading
import time
import uuid as uuidlib

from libpebble2.communication import PebbleConnection
from libpebble2.protocol.apps import AppRunState, AppRunStateRequest, AppRunStateStart
from libpebble2.services.appmessage import AppMessageService, CString, Int32
from pblconsole.link import ConsoleLink
from pblconsole.protocol import FrameTransport

APP = uuidlib.UUID("250203db-957c-4b1f-9116-075ea289d4c5")

# jira_pebble's messageKeys, numbered from 10000 in order.
NAMES = """Error SprintName SprintDaysLeft SprintPoints ColumnTotal ColumnIndex ColumnName
ColumnIssues ColumnCategory ColumnPoints RequestColumn ListColumn ListCount IssueIndex
IssueKey IssueSummary IssueStatus IssueCategory IssuePriority IssueAssignee IssueUrgent
IssueType IssueKind IssuePoints IssueEpic IssueStatusDays""".split()
KEY = {name: 10000 + i for i, name in enumerate(NAMES)}
NAME = {v: k for k, v in KEY.items()}

TODO, IN_PROGRESS, DONE = 0, 1, 2
STORY, BUG, TASK, SUBTASK, EPIC = 1, 2, 3, 4, 5


def issue(key, summary, status, category, kind, type_, assignee="", points="", epic="",
          priority="Medium", days=-1, urgent=False):
    return dict(IssueKey=key, IssueSummary=summary, IssueStatus=status, IssueCategory=category,
                IssueKind=kind, IssueType=type_, IssueAssignee=assignee, IssuePoints=points,
                IssueEpic=epic, IssuePriority=priority, IssueStatusDays=days,
                IssueUrgent=int(urgent))


SPRINT = dict(SprintName="Sprint 42", SprintDaysLeft=5, SprintPoints="9/31")
COLUMNS = [
    ("To Do", TODO, "8", [
        issue("WR-118", "Show the sprint goal on the home screen", "To Do", TODO, STORY, "Story",
              "Ada Lovelace", "3", "Wrist review", days=4),
        issue("WR-121", "Crash when a column has no name", "To Do", TODO, BUG, "Bug",
              priority="Highest", days=1, urgent=True),
        issue("WR-124", "Cache the board configuration between launches", "To Do", TODO, TASK,
              "Task", "Grace Hopper", "5", days=0),
    ]),
    ("In Progress", IN_PROGRESS, "14", [
        issue("WR-110", "Page through columns with more than fifty issues", "In Progress",
              IN_PROGRESS, STORY, "Story", "Alan Turing", "8", "Wrist review", days=6),
        issue("WR-115", "Days in status counts weekends", "In Progress", IN_PROGRESS, BUG, "Bug",
              "Ada Lovelace", "1", priority="High", days=2),
        issue("WR-116", "Write the release notes", "In Progress", IN_PROGRESS, SUBTASK,
              "Sub-task", "Katherine Johnson", "", days=0),
    ]),
    ("Done", DONE, "9", [
        issue("WR-101", "Sign in with a scoped API token", "Done", DONE, STORY, "Story",
              "Grace Hopper", "5", "Settings", days=9),
        issue("WR-104", "Group issues by the board's columns", "Done", DONE, STORY, "Story",
              "Alan Turing", "3", "Wrist review", days=7),
        issue("WR-107", "Wrap long summaries", "Done", DONE, TASK, "Task", "Ada Lovelace", "1",
              days=3),
    ]),
]


def typed(value):
    return CString(value) if isinstance(value, str) else Int32(value)


def main():
    addr = sys.argv[1] if len(sys.argv) > 1 else "localhost:23456"
    seconds = float(sys.argv[2]) if len(sys.argv) > 2 else 60
    logs = []
    def on_log(line, m):
        logs.append(line)
        if "pos:" in line:
            print("  watch:", line.strip())

    link = ConsoleLink(f"socket://{addr}", on_log=on_log)
    for _ in range(50):
        try:
            link.open()
            break
        except Exception:
            time.sleep(0.2)
    # Wait for a watch that is still booting, but not long: one that is
    # already up printed this before we connected.
    deadline = time.time() + 5
    while not any("pos: system up" in line for line in logs) and time.time() < deadline:
        time.sleep(0.1)

    # Every handler is in place before connecting: the app announces itself
    # as soon as the session opens.
    pebble = PebbleConnection(FrameTransport(link))
    service = AppMessageService(pebble)
    acks = queue.Queue()
    service.register_handler("ack", lambda txid, uuid: acks.put(True))
    service.register_handler("nack", lambda txid, uuid: acks.put(False))
    work = queue.Queue()

    def send_all(messages):
        for message in messages:
            service.send_message(APP, {KEY[k]: typed(v) for k, v in message.items()})
            try:
                if not acks.get(timeout=5):
                    print("jira-phone: the watch turned a message down")
                    return
            except queue.Empty:
                print("jira-phone: no ack from the watch")
                return

    def on_run_state(packet):
        if isinstance(packet.data, AppRunStateStart) and packet.data.uuid == APP:
            print("jira-phone: the app started, sending the sprint")
            work.put([dict(SPRINT, ColumnTotal=len(COLUMNS))] + [
                dict(ColumnIndex=i, ColumnName=name, ColumnIssues=len(issues),
                     ColumnCategory=category, ColumnPoints=points)
                for i, (name, category, points, issues) in enumerate(COLUMNS)])

    def on_appmessage(txid, uuid, data):
        named = {NAME.get(k, k): v for k, v in data.items()}
        if uuid == APP and "RequestColumn" in named:
            i = named["RequestColumn"]
            print(f"jira-phone: the app asked for column {i}")
            if 0 <= i < len(COLUMNS):
                issues = COLUMNS[i][3]
                work.put([dict(ListColumn=i, ListCount=len(issues))] +
                         [dict(it, IssueIndex=n) for n, it in enumerate(issues)])

    pebble.register_endpoint(AppRunState, on_run_state)
    service.register_handler("appmessage", on_appmessage)
    pebble.connect()
    pebble.run_async()
    # Ask which app runs, as the phone app does when it connects.
    pebble.send_packet(AppRunState(data=AppRunStateRequest()))

    # Send from one thread, in order, as the JS side does.
    def sender():
        while True:
            send_all(work.get())

    threading.Thread(target=sender, daemon=True).start()
    time.sleep(seconds)


if __name__ == "__main__":
    main()

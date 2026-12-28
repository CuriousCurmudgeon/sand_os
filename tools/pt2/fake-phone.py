#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""A stand-in for the Pebble app's Developer Connection, in front of the
emulator, to test the tools/pt2 scripts without a phone or a watch.

    CONSOLE_PORT=23456 tools/qemu-headless.sh build/qemu_watch 120 &
    tools/pt2/fake-phone.py localhost:23456 &       # serves ws://localhost:9000/
    tools/pt2/identify.py --address localhost

It relays Pebble protocol packets between the websocket and the emulated
watch's console, as the app relays them over Bluetooth. An install request
(a firmware bundle) is only acknowledged, never installed: it logs the
bundle's size and answers success, or failure with FAKE_INSTALL=fail.

The emulated watch is passed off as an obelix@pvt, the hardware our bundles
are for. FAKE_HW_PLATFORM=22 makes it an obelix@pvt2, which install.py must
refuse.
"""

import asyncio
import os
import struct
import sys
import threading

import websockets
from pblconsole.link import ConsoleLink
from pblconsole.protocol import FrameTransport

RELAY_FROM_WATCH, RELAY_TO_WATCH, APP_LOG, INSTALL_STATUS, INSTALL_FIRMWARE = 0, 1, 2, 5, 0x0D

# In a version response (endpoint 16, command 1), after the 4 byte packet
# header: the hw_platform of the running and of the recovery firmware.
VERSION_RESPONSE = b"\x00\x10\x01"
HW_PLATFORM_OFFSETS = (4 + 46, 4 + 46 + 47)
HW_PLATFORM = int(os.environ.get("FAKE_HW_PLATFORM", "18"))


def as_watch(packet):
    if packet[2:5] != VERSION_RESPONSE:
        return packet
    packet = bytearray(packet)
    for offset in HW_PLATFORM_OFFSETS:
        packet[offset] = HW_PLATFORM
    return bytes(packet)


def main():
    console = sys.argv[1] if len(sys.argv) > 1 else "localhost:23456"
    link = ConsoleLink(f"socket://{console}", on_log=lambda line, m: None)
    for _ in range(50):
        try:
            link.open()
            break
        except Exception:
            import time
            time.sleep(0.2)
    watch = FrameTransport(link)
    watch.connect()
    clients = set()
    loop = None

    def from_watch():
        while True:
            _, packet = watch.read_packet()
            for ws in list(clients):
                asyncio.run_coroutine_threadsafe(ws.send(bytes([RELAY_FROM_WATCH]) + as_watch(packet)), loop)

    async def serve(ws):
        clients.add(ws)
        try:
            async for message in ws:
                if not isinstance(message, bytes) or not message:
                    continue
                if message[0] == RELAY_TO_WATCH:
                    watch.send_packet(message[1:])
                elif message[0] == INSTALL_FIRMWARE:
                    note = f"fake-phone: received a {len(message) - 1} byte bundle, not installed"
                    print(note, flush=True)
                    await ws.send(bytes([APP_LOG]) + note.encode())
                    failed = os.environ.get("FAKE_INSTALL") == "fail"
                    await ws.send(bytes([INSTALL_STATUS]) + struct.pack(">I", 1 if failed else 0))
        finally:
            clients.discard(ws)

    async def run():
        nonlocal loop
        loop = asyncio.get_running_loop()
        threading.Thread(target=from_watch, daemon=True).start()
        async with websockets.serve(serve, "localhost", 9000, max_size=None):
            print("fake-phone: Developer Connection on ws://localhost:9000/", flush=True)
            await asyncio.Future()

    asyncio.run(run())


if __name__ == "__main__":
    main()

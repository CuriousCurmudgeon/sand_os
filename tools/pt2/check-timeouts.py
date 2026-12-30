#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Checks that the tools/pt2 scripts give up, saying why, when the phone or
the watch does not answer. Needs no phone, watch or emulator; about 20 s.

    tools/pt2/check-timeouts.py
"""

import base64
import hashlib
import os
import socket
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import pt2lib  # noqa: E402

PORT = pt2lib.DEV_CONNECTION_PORT


def phone(host, handshake):
    """A phone at host that accepts connections, answers the websocket's
    handshake or not, and then neither reads nor says anything."""
    server = socket.create_server((host, PORT))
    held = []

    def run():
        while True:
            conn, _ = server.accept()
            held.append(conn)
            if handshake:
                request = b""
                while b"\r\n\r\n" not in request:
                    request += conn.recv(4096)
                key = next(line.split(b":", 1)[1].strip() for line in request.split(b"\r\n")
                           if line.lower().startswith(b"sec-websocket-key"))
                accept = base64.b64encode(hashlib.sha1(
                    key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
                conn.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                             b"Connection: Upgrade\r\nSec-WebSocket-Accept: " + accept + b"\r\n\r\n")

    threading.Thread(target=run, daemon=True).start()


def identify(address, limit, expect):
    start = time.monotonic()
    try:
        p = subprocess.run([sys.executable, os.path.join(HERE, "identify.py"), "--address", address],
                           capture_output=True, text=True, timeout=limit)
    except subprocess.TimeoutExpired:
        return False, f"still waiting after {limit} s"
    out = p.stdout + p.stderr
    ok = p.returncode == 1 and expect in out and "Traceback" not in out
    return ok, f"{time.monotonic() - start:.0f} s: {out.strip()}"


def bundle(address):
    pebble = pt2lib._open(address)
    pt2lib.SEND_TIMEOUT = 3
    try:
        pt2lib._send(pebble, bytes(32 << 20))  # more than the sockets buffer
    except RuntimeError as e:
        return "not all of it was taken" in str(e), str(e)
    return False, "sent, to a phone that does not read"


def main():
    phone("127.0.0.2", handshake=False)
    phone("127.0.0.3", handshake=True)
    checks = {
        "nothing at the address": lambda: identify("127.0.0.4", 8, "does not answer"),
        "the app is asleep": lambda: identify("127.0.0.2", 20, "does not answer"),
        "no watch connected": lambda: identify("127.0.0.3", 25, "no watch does"),
        "the app stops taking the bundle": lambda: bundle("127.0.0.3"),
    }
    with ThreadPoolExecutor() as pool:
        results = {name: pool.submit(check) for name, check in checks.items()}
    failed = False
    for name, result in results.items():
        ok, detail = result.result()
        failed |= not ok
        print(f"{name}: {'ok' if ok else 'FAILED'}\n    {detail}")
    print(f"check-timeouts: {'FAIL' if failed else 'PASS'}")
    sys.exit(failed)


if __name__ == "__main__":
    main()

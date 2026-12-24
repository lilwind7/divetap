#!/usr/bin/env python3
"""Refresh one installed DiveTap registration in the running local Codex server."""
import base64
import hashlib
import json
import os
from pathlib import Path
import signal
import socket
import stat
import struct
import sys

MARKER = "DIVETAP_INSTALL_SHA256"
LIMIT = 4 * 1024 * 1024


def require(ok):
    if not ok:
        raise ValueError("Unexpected local Codex response")


class Codex:
    """Bounded WebSocket client for the local Unix socket. No TCP or remote URLs."""

    def __init__(self, home):
        self.home = home.resolve()
        self.path = home / "app-server-control/app-server-control.sock"
        self.counter = 0

    def __enter__(self):
        info = self.path.stat()
        require(stat.S_ISSOCK(info.st_mode) and info.st_uid == os.getuid())
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(4)
        self.stream = self.sock.makefile("rb")
        try:
            self.sock.connect(str(self.path))
            key = base64.b64encode(os.urandom(16))
            self.sock.sendall(b"GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\n"
                              b"Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\n"
                              b"Sec-WebSocket-Key: " + key + b"\r\n\r\n")
            require(self.stream.readline(512).startswith(b"HTTP/1.1 101 "))
            headers = {}
            for _ in range(32):
                line = self.stream.readline(2048)
                if line == b"\r\n":
                    break
                name, value = line.split(b":", 1)
                headers[name.lower()] = value.strip()
            else:
                raise ValueError()
            accept = hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest()
            require(headers.get(b"sec-websocket-accept") == base64.b64encode(accept))
            hello = self.call("initialize", {"clientInfo": {"name": "divetap_installer", "version": "1"}})
            require(Path(hello["codexHome"]).resolve() == self.home)
            self.send({"method": "initialized", "params": {}})
            return self
        except BaseException:
            self.close()
            raise

    def close(self):
        self.stream.close()
        self.sock.close()

    def __exit__(self, *_):
        self.close()

    def frame(self, opcode, payload):
        size = len(payload)
        require(size < 65536)
        tag = bytes([size | 128]) if size < 126 else b"\xfe" + struct.pack("!H", size)
        mask = os.urandom(4)
        body = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(bytes([128 | opcode]) + tag + mask + body)

    def send(self, message):
        self.frame(1, json.dumps(message).encode())

    def receive(self):
        message = bytearray()
        while True:
            first, size = struct.unpack("BB", self.stream.read(2))
            require(not first & 0x70 and size < 128)
            if size in (126, 127):
                size = int.from_bytes(self.stream.read(2 if size == 126 else 8), "big")
            require(size <= LIMIT - len(message))
            data = self.stream.read(size)
            require(len(data) == size)
            opcode = first & 15
            if opcode in (9, 10):
                require(first & 128 and size <= 125)
                if opcode == 9:
                    self.frame(10, data)
                continue
            require(opcode == (0 if message else 1))
            message.extend(data)
            if first & 128:
                return json.loads(message)

    def call(self, method, params):
        self.counter += 1
        self.send({"method": method, "params": params, "id": self.counter})
        while True:
            msg = self.receive()
            if msg.get("id") == self.counter and "method" not in msg:
                return msg["result"]


def refresh(home, automatic=False):
    server = Codex(home)
    if not server.path.is_socket():
        print("No running local Codex server. New connections will use the installed version.")
        return False
    config = home / "config.toml"
    exe = home / "skills/divetap/scripts/divetap"
    require(not config.is_symlink() and not exe.is_symlink() and exe.is_file())
    revision = hashlib.sha256(exe.read_bytes()).hexdigest()
    with server:
        # Codex versions the parsed layer, not the bytes of config.toml.
        layers = server.call("config/read", {"includeLayers": True})["layers"]
        user, = [layer for layer in layers if layer["name"]["type"] == "user"
                 and Path(layer["name"]["file"]).resolve() == config.resolve()]
        entry = user["config"]["mcp_servers"]["divetap"]
        require(entry["command"] == str(exe) and entry["args"] == ["mcp"] and entry.get("enabled", True))
        previous = entry.get("env", {}).get(MARKER)
        if automatic and previous == revision:
            print("DiveTap MCP build unchanged. No refresh needed.")
            return True
        if previous != revision:
            written = server.call("config/value/write", {
                "keyPath": "mcp_servers.divetap.env." + MARKER, "value": revision,
                "mergeStrategy": "replace", "expectedVersion": user["version"]})
            require(written["status"] == "ok" and Path(written["filePath"]).resolve() == config.resolve())
        # Codex handles RPCs concurrently. Await the write before queuing the reload.
        server.call("config/mcpServer/reload", {})
    print("Codex queued an MCP refresh for loaded chats. Check divetap_doctor in the next turn.")
    return True


def timeout(*_):
    raise TimeoutError()


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(12)
    try:
        root = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
        sys.exit(0 if refresh(root, sys.argv[1:] == ["--auto"]) else 1)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, struct.error):
        sys.exit("Could not confirm the local Codex refresh. Run make reload or reconnect the client.")

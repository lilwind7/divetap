#!/usr/bin/env python3
"""Upgrade two independent Codex stdio sessions using only local doctor calls."""
import hashlib
import json
import os
from pathlib import Path
import signal
import shutil
import subprocess
import tempfile

from check_codex import Client, ROOT
from refresh_mcp import timeout


def build_fixture(folder):
    source = ROOT / "Sources/DiveTap"
    override = folder / "Support.swift"
    original = (source / "Support.swift").read_text()
    version = original.split('let version = "')[1].split('"')[0]
    override.write_text(original.replace('let version = "' + version + '"', 'let version = "local-update-test"'))
    files = [p for p in sorted(source.glob("*.swift")) if p.name != "Support.swift"]
    out = folder / "next"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", *files, override, "-o", out], check=True)
    return version, out


def replace(binary, exe, valid=True):
    marker = exe.parents[1] / ".divetap-stdio-v1"
    value = hashlib.sha256(binary.read_bytes()).hexdigest() if valid else "0" * 64
    marker.write_text(value + "\n")
    staged = exe.with_suffix(".new")
    shutil.copy2(binary, staged)
    staged.chmod(0o700)
    staged.replace(exe)


def direct(exe, other, original, version):
    with subprocess.Popen([exe, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
        def batch(method, ids):
            data = [{"jsonrpc": "2.0", "id": i, "method": method,
                     "params": {"protocolVersion": "2025-06-18"} if method == "initialize"
                     else {"name": "divetap_doctor", "arguments": {}}} for i in ids]
            p.stdin.write("".join(json.dumps(d) + "\n" for d in data))
            p.stdin.flush()
            results = []
            changes = 0
            for i in ids:
                reply = json.loads(p.stdout.readline())
                if reply.get("method") == "notifications/tools/list_changed":
                    changes += 1
                    reply = json.loads(p.stdout.readline())
                assert reply["id"] == i and "result" in reply
                if method == "tools/call":
                    results.append(reply["result"]["structuredContent"]["version"])
            return changes, results

        batch("initialize", [0])
        assert batch("tools/call", [1]) == (0, [version])
        replace(other, exe, valid=False)
        assert batch("tools/call", [2]) == (0, [version])
        replace(other, exe)
        burst = batch("tools/call", list(range(3, 11)))
        assert burst == (1, ["local-update-test"] * 8), burst
        replace(original, exe)
        assert batch("tools/call", [11]) == (1, [version])
        p.stdin.close()
        p.wait(timeout=5)
    print("Invalid marker, eight pipelined requests and rollback passed.", flush=True)


def main():
    original = ROOT / ".build/release/divetap"
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        home = Path(tmp).resolve()
        os.environ["CODEX_HOME"] = str(home)
        version, other = build_fixture(home)
        exe = home / "skills/divetap/scripts/divetap"
        exe.parent.mkdir(parents=True)
        replace(original, exe)
        direct(exe, other, original, version)
        subprocess.run(["codex", "mcp", "add", "divetap", "--", exe, "mcp"], cwd=home, check=True)
        p = subprocess.Popen(["codex", "--no-daemon", "app-server", "--stdio"], cwd=home, text=True,
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             start_new_session=True)
        try:
            c = Client(p)
            c.send("initialize", {"clientInfo": {"name": "divetap_test", "version": "1"},
                                  "capabilities": {"experimentalApi": True}})
            c.send("initialized", {}, notification=True)
            threads = [c.send("thread/start", {"cwd": str(home), "ephemeral": True})["thread"]["id"]
                       for _ in range(2)]

            def verify(expected):
                for tid in threads:
                    result = c.send("mcpServer/tool/call", {"threadId": tid, "server": "divetap",
                                    "tool": "divetap_doctor", "arguments": {}})
                    actual = result["structuredContent"]["version"]
                    print("original thread", threads.index(tid) + 1, actual, flush=True)
                    assert actual == expected

            verify(version)
            replace(other, exe)
            verify("local-update-test")
            replace(original, exe)
            verify(version)
        finally:
            p.stdin.close()
            try:
                p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(p.pid, signal.SIGTERM)
                p.wait(timeout=5)


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(80)
    main()

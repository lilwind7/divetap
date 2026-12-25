#!/usr/bin/env python3
"""Resume only disposable Codex threads. --live spends two Skydive calls."""
import argparse
from contextlib import contextmanager
import json
import os
from pathlib import Path
import secrets
import signal
import subprocess
import time

from check_browser import FIXTURE, HOST, chrome, pages
from check_codex import Client, ROOT, frontmost, temporary_home
from check_navigation import fixture

RUN, RESULT = "divetap_run", "divetap_result"
BOARD = "https://board.example.test/"
RECONNECT = ROOT / ".build/reconnect-fixture"


def require(condition, why):
    if not condition:
        raise RuntimeError(why)


def register(home, binary, args):
    env = dict(os.environ, CODEX_HOME=str(home))
    subprocess.run(["codex", "mcp", "add", "divetap", "--", str(binary), "mcp", *args],
                   env=env, check=True, stdout=subprocess.DEVNULL, timeout=15)
    return env


@contextmanager
def session(env, threads):
    process = subprocess.Popen(["codex", "--no-daemon", "app-server", "--stdio"],
                               env=env, cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, text=True, start_new_session=True)
    try:
        client = Client(process)
        client.send("initialize", {"clientInfo": {"name": "divetap_reconnect", "version": "1"},
                                   "capabilities": {"experimentalApi": True}})
        client.send("initialized", {}, notification=True)
        if not threads:
            for _ in range(2):
                t = client.send("thread/start", {"cwd": str(ROOT), "ephemeral": False})["thread"]["id"]
                # Force persistence without submitting a model turn or reading user history.
                client.send("thread/inject_items", {"threadId": t, "items": [
                    {"type": "message", "role": "user",
                     "content": [{"type": "input_text", "text": "Synthetic recovery check"}]}]})
                threads.append(t)
            require(threads[0] != threads[1], "Distinct threads required")
        else:
            for t in reversed(threads):
                restored = client.send("thread/resume", {"threadId": t, "cwd": str(ROOT)})
                require(restored["thread"]["id"] == t, "Thread changed")
        for t in threads:
            status = client.send("mcpServerStatus/list", {"threadId": t, "serverName": "divetap"})
            catalog = next((s["tools"] for s in status["data"] if s["name"] == "divetap"), {})
            require(RUN in catalog and RESULT in catalog, "MCP server unavailable")
            run = catalog[RUN]["inputSchema"]["properties"]
            require("inspect" in run["mode"]["enum"], "Stale lookup modes after reconnect")
            for name in (RUN, RESULT):
                wait = catalog[name]["inputSchema"]["properties"]["wait_seconds"]
                require(wait.get("default") == 40, "Stale receipt wait after reconnect")

        def call(index, name, args, error=None):
            reply = client.send("mcpServer/tool/call", {"threadId": threads[index], "server": "divetap",
                                                        "tool": name, "arguments": args})
            body = reply.get("structuredContent") or json.loads(reply["content"][0]["text"])
            require(bool(reply.get("isError")) == bool(error) and body.get("code") == error,
                    f"{name} expected {error}, got {body.get('code')}")
            if error:
                require(not {"answer", "data", "browser_from", "id"}.intersection(body), "Receipt disclosure")
            return body

        yield call
    finally:
        process.stdin.close()
        try:
            process.wait(timeout=8)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGTERM)
            process.wait(timeout=5)


def blocked(call, index, receipt, key):
    call(index, RESULT, {"id": receipt}, "unknown_id")
    call(index, RESULT, {"key": key}, "unknown_key")


def offline(home, legacy):
    env = register(home, RECONNECT, [str(home)])
    threads = []
    if legacy:
        old = subprocess.check_output([str(legacy), "mcp", str(home)], text=True, timeout=10).strip()
        require(len(old) == 32, "Legacy receipt missing")
    initial = {"task": "Read first row", "browser_url": BOARD, "key": "first", "wait_seconds": 0}
    with session(env, threads) as call:
        if legacy:
            blocked(call, 0, old, "legacy")
            call(0, RUN, {"task": "Read board", "browser_from": old}, "browser_reference_unavailable")
            call(0, RUN, {"task": "Open board", "browser_url": BOARD, "key": "legacy"}, "key_unavailable")
        (home / "pending").write_text("2" if legacy else "1")
        pending = call(0, RUN, initial)
        require(pending["status"] == "pending", "Expected pending")
        first = pending["id"]
        blocked(call, 1, first, initial["key"])
    (home / "pending").unlink()
    with session(env, threads) as call:
        blocked(call, 1, first, initial["key"])
        rejected = call(0, RUN, {"task": "Check the dashboard", "mode": "inspect",
                                 "browser_title": "Dashboard"}, "invalid_arguments")
        require(rejected.get("sent") is False and "Do not poll" in rejected["next"],
                "A preflight failure must not lead to a receipt lookup")
        recovered = call(0, RESULT, {"key": initial["key"]})
        require(recovered["browser_from"] == first, "Wrong pending receipt")
        require(call(0, RUN, initial).get("reused"), "Step replayed")
        call(1, RUN, initial, "key_unavailable")
        follow = {"task": "Read second row", "browser_from": first}
        call(1, RUN, follow, "browser_reference_unavailable")
        second = call(0, RUN, follow)["browser_from"]
        other = call(1, RUN, dict(initial, key="other"))["browser_from"]
        blocked(call, 0, other, "other")
        call(0, RUN, dict(follow, browser_from=other), "browser_reference_unavailable")
    with session(env, threads) as call:
        require(call(0, RUN, follow).get("reused"), "Implicit replay")
        require(call(0, RESULT, {"id": second})["browser_from"] == second, "Lost A")
        require(call(1, RESULT, {"id": other})["browser_from"] == other, "Lost B")
        (home / "disconnect").touch()
        try:
            call(0, RUN, dict(follow, key="interrupted", browser_from=second))
        except (RuntimeError, KeyError, ValueError):
            pass  # Simulation exits after commit. Verify by counter and receipt below.
        else:
            raise RuntimeError("Expected a broken transport")
    (home / "disconnect").unlink()
    with session(env, threads) as call:
        call(1, RESULT, {"key": "interrupted"}, "unknown_key")
        after = call(0, RESULT, {"key": "interrupted"})
        require(after["browser_from"] == after["id"] and after["answer"] == "synthetic", "Lost reply")
        blocked(call, 1, after["id"], "interrupted")
    require(int((home / "sends").read_text()) == (5 if legacy else 4), "Duplicate submission")
    receipts = (home / "receipts/receipts.json").read_text()
    require(all(t not in receipts for t in threads), "Raw thread ID persisted")
    print("Restart, two-way isolation, pending recovery, duplicate suppression and lost reply passed.")
    if legacy:
        print("Legacy receipt rejected, exact tab reselected.")


def live(home):
    require(frontmost(HOST), "Start in Codex Desktop")
    with pages() as (base, codes, seen), chrome(base, str(home), seen) as args:
        fixture("check", args)
        env = register(home, FIXTURE, args)
        threads = []
        for index, label in enumerate(("BUILD", "REVIEW")):
            if index:
                fixture("hide", args)
            with session(env, threads) as call:
                if index:
                    blocked(call, 1, receipt, key)
                    old = call(0, RESULT, {"key": key, "wait_seconds": 0})
                    require(old["browser_from"] == receipt and old["answer"] == codes["BUILD"], "Lost receipt")
                    selector = {"browser_from": receipt}
                else:
                    selector = {"browser_url": base + "/target"}
                key = "resume-" + secrets.token_hex(12)
                deadline = time.monotonic() + 10
                while not call(0, "divetap_doctor", {})["ready"]:
                    require(time.monotonic() < deadline, "Skydive unavailable")
                    time.sleep(0.3)
                require(frontmost(HOST), "Start in Codex Desktop")
                print("Dispatch", index + 1, flush=True)
                result = call(0, RUN, dict(selector, key=key, focus_app="com.google.Chrome", mode="observe",
                    task=f"On DiveTap Review read only the six digits beside {label}. Return only those digits.",
                    context="Only this selected local test page. No other pages or apps.",
                    expect_answer=codes[label], wait_seconds=45, return_to_codex=True))
                for _ in range(3):
                    if result.get("status") != "pending":
                        break
                    result = call(0, RESULT, {"id": result["id"], "wait_seconds": 30})
                print({k: result.get(k) for k in ("status", "focus", "browser", "answer_match")}, flush=True)
                require(result.get("status") == "reported" and result.get("focus") == "restored"
                        and result.get("answer_match") and result.get("browser") == "tab_reused"
                        and result.get("browser_from") == result["id"] and not result.get("reused")
                        and frontmost(HOST) and sorted(seen) == ["left", "other", "right", "target"],
                        "Stop. Inspect the original receipt. Do not resubmit.")
                receipt = result["browser_from"]
                blocked(call, 1, receipt, key)
        print("Live recovery after full server restart passed. No extra page loads.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    choice = parser.add_mutually_exclusive_group()
    choice.add_argument("--live", action="store_true", help="Two real Skydive observations")
    choice.add_argument("--legacy", type=Path, help="Trusted 0.8.0 fixture built with LEGACY_RECEIPT")
    options = parser.parse_args()

    def timeout(*_):
        raise TimeoutError("Recovery check timed out")

    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(360 if options.live else 120)
    with temporary_home() as directory:
        if options.live:
            live(Path(directory))
        else:
            offline(Path(directory), options.legacy)
    signal.alarm(0)

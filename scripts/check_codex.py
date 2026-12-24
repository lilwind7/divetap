#!/usr/bin/env python3
"""Check the real Codex app-server without a model turn, login or saved thread."""
import argparse
from contextlib import contextmanager
import errno
import json
import os
from pathlib import Path
import plistlib
import secrets
import select
import shutil
import signal
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
EXPECTED = {"divetap_doctor", "divetap_run", "divetap_result", "divetap_demo"}


@contextmanager
def temporary_home():
    home = tempfile.mkdtemp(prefix="divetap-codex-")
    try:
        yield home
    finally:
        # A Codex or Chrome cache writer can rename a file during cleanup.
        for attempt in range(10):
            try:
                shutil.rmtree(home)
                break
            except OSError as exc:
                if exc.errno == errno.ENOENT and not os.path.exists(home):
                    break
                if exc.errno not in (errno.ENOTEMPTY, errno.ENOENT) or attempt == 9:
                    raise
                time.sleep(0.15)


def frontmost(bundle, seconds=2):
    """Independent AppKit check. Only a boolean leaves the system query."""
    script = ('ObjC.import("AppKit"); '
              '$.NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier.js === '
              + json.dumps(bundle))
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if subprocess.check_output(["/usr/bin/osascript", "-l", "JavaScript", "-e", script],
                                   text=True, timeout=3).strip() == "true":
            return True
        time.sleep(0.08)
    return False


def live_check(call, binary, home, roundtrip=False):
    """Exercise the actual run/result path against a different local process."""
    host = "com.openai.codex"
    if roundtrip and not frontmost(host):
        raise RuntimeError("Bring the Codex desktop window to the front before testing")
    contents = Path(home) / "DiveTap Lab.app" / "Contents"
    executable = contents / "MacOS" / "divetap"
    executable.parent.mkdir(parents=True)
    shutil.copy2(binary, executable)
    bundle = "local.divetap.lab"
    (contents / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": bundle, "CFBundleExecutable": executable.name,
        "CFBundleName": "DiveTap Lab", "CFBundlePackageType": "APPL", "LSUIElement": True,
    }))
    lab = subprocess.Popen([str(executable), "lab"], stdout=subprocess.PIPE,
                           stdin=subprocess.DEVNULL, bufsize=0)

    def receive(timeout):
        if not select.select([lab.stdout], [], [], timeout)[0]:
            raise RuntimeError("No event from the local test board")
        return json.loads(lab.stdout.readline())

    try:
        ready = receive(5)
        if ready["status"] != "ready":
            raise RuntimeError("The board failed to open")
        if roundtrip and not frontmost(bundle):
            raise RuntimeError("The work window did not come to the front")
        request = {
            "task": "Click View log once for the Failed row. Return only the six digits of the failure code.",
            "context": "Use only the DiveTap Lab window. Do not use other windows or apps.",
            "mode": "act", "key": "lab-" + secrets.token_hex(10), "wait_seconds": 40 if roundtrip else 0,
            "check_app": bundle, "check_text": ready["expected_label"],
        }
        sent = call("divetap_run", request)
        print(json.dumps({"first_status": sent["status"], "dispatch_ms": sent.get("dispatch_ms"),
                          "focus": sent.get("focus")}), flush=True)
        if roundtrip and (sent.get("focus") != "restored" or not frontmost(host)):
            raise RuntimeError("The direct call did not return to Codex")
        result = call("divetap_result", {"id": sent["id"], "wait_seconds": 40})
        event = receive(2)
        proof = {
            "status": result["status"], "verified": result["verified"], "check": result.get("check"),
            "wait_ms": result["elapsed_ms"], "clicks": event["clicks"], "right_button": event["right_button"],
            "same_id": result["id"] == sent["id"], "code_matches": event["code"] == result.get("answer"),
        }
        print(json.dumps(proof), flush=True)
        if not all([proof["verified"], proof["same_id"], proof["code_matches"], proof["right_button"],
                    proof["clicks"] == 1, not select.select([lab.stdout], [], [], 0.2)[0]]):
            raise RuntimeError("The live check did not verify. Inspect Skydive before any further action.")
        if roundtrip:
            # Same thread and same board. No result read until the server
            # has independently returned to Codex after the second step.
            deadline = time.monotonic() + 4
            while not call("divetap_doctor", {})["ready"]:
                if time.monotonic() >= deadline:
                    raise RuntimeError("Skydive did not become idle after the direct task")
                time.sleep(0.25)
            follow = call("divetap_run", {
                "task": "In DiveTap Lab, read the name of the Failed check. Return only its exact name.",
                "context": "Use only the DiveTap Lab window. Do not use any other window.",
                "focus_app": bundle, "mode": "observe", "key": "lab-" + secrets.token_hex(10),
                "wait_seconds": 0,
            })
            if follow["status"] != "pending" or follow.get("focus") != "pending" or follow["id"] == sent["id"]:
                raise RuntimeError("Expected a fresh asynchronous step with a return target")
            if not frontmost(bundle):
                raise RuntimeError("The follow-up did not bring back the work window")
            returned = frontmost(host, 40)
            final = call("divetap_result", {"id": follow["id"], "wait_seconds": 5})
            name = ["Unit tests", "Layout snapshots", "Accessibility"][ready["row"] - 1]
            checks = {
                "returned_before_result": returned, "same_window": final.get("focus") == "restored",
                "still_in_codex": frontmost(host), "answer_matches": final.get("answer") == name,
                "no_extra_click": not select.select([lab.stdout], [], [], 0.2)[0],
                "same_receipt": final.get("id") == follow["id"] and final["status"] == "reported",
            }
            print(json.dumps(checks), flush=True)
            if not all(checks.values()):
                raise RuntimeError("The asynchronous follow-up did not verify. Do not resubmit.")
    finally:
        lab.terminate()
        lab.wait(timeout=4)


class Client:
    def __init__(self, process):
        self.process = process
        self.counter = 0

    def send(self, method, params, notification=False):
        request = {"method": method, "params": params}
        if not notification:
            self.counter += 1
            request["id"] = self.counter
        self.process.stdin.write(json.dumps(request) + "\n")
        self.process.stdin.flush()
        if notification:
            return
        for line in self.process.stdout:
            response = json.loads(line)
            if response.get("id") != self.counter or "method" in response:
                continue
            if "error" in response:
                raise RuntimeError(f"{method} failed: {response['error']}")
            return response["result"]
        raise RuntimeError(f"Codex disconnected during {method}")

    def check(self, live, binary, home, receipt, roundtrip=False):
        info = self.send("initialize", {
            "clientInfo": {"name": "divetap_check", "version": "1"},
            "capabilities": {"experimentalApi": True},
        })
        self.send("initialized", {}, notification=True)
        entries = self.send("skills/list", {"cwds": [str(ROOT)], "forceReload": True})["data"]
        if not any(s["name"] == "divetap" and s.get("enabled", True) for e in entries for s in e["skills"]):
            raise RuntimeError("Codex did not discover the DiveTap skill")
        started = self.send("thread/start", {"cwd": str(ROOT), "ephemeral": True})
        thread = started["thread"]["id"]
        status = self.send("mcpServerStatus/list", {"threadId": thread, "serverName": "divetap"})
        tools = {tool for item in status["data"] if item["name"] == "divetap" for tool in item["tools"]}
        if tools != EXPECTED:
            raise RuntimeError(f"Unexpected Codex tools: {sorted(tools)}")
        print(json.dumps({"client": info.get("userAgent", "").split(" ")[0], "skill": "divetap", "tools": sorted(tools)}), flush=True)

        def call(name, arguments):
            result = self.send("mcpServer/tool/call", {
                "threadId": thread, "server": "divetap", "tool": name, "arguments": arguments
            })
            body = result.get("structuredContent") or json.loads(result["content"][0]["text"])
            if result.get("isError"):
                raise RuntimeError(f"{name} failed: {body.get('code')}")
            return body

        doctor = call("divetap_doctor", {})
        demo = call("divetap_demo", {})
        if doctor.get("status") != "doctor" or demo.get("status") != "simulated" or demo.get("desktop_used") is not False:
            raise RuntimeError("Unexpected doctor or demo result")
        print(json.dumps({"ready": doctor["ready"], "offline": demo["steps"]}), flush=True)
        if receipt:
            try:
                call("divetap_result", {"id": receipt, "wait_seconds": 0})
            except RuntimeError as error:
                if str(error) != "divetap_result failed: unknown_id":
                    raise
            else:
                raise RuntimeError("A fresh thread unexpectedly retrieved a receipt")
            print("Fresh thread denied receipt access.", flush=True)
        if live or roundtrip:
            if not doctor["ready"]:
                raise RuntimeError("Run divetap doctor first")
            live_check(call, binary, home, roundtrip)
        return call


def main():
    p = argparse.ArgumentParser(description=__doc__)
    mode = p.add_mutually_exclusive_group()
    mode.add_argument("--live", action="store_true", help="Use your real screen and Skydive allowance for one task")
    mode.add_argument("--live-roundtrip", action="store_true",
                      help="Use your screen and allowance for two steps in one Codex Desktop session")
    p.add_argument("--binary", default=ROOT / ".build/release/divetap", type=Path)
    p.add_argument("--receipt", help="Check that a new thread cannot read a receipt from another thread")
    args = p.parse_args()
    binary = args.binary.expanduser().resolve(strict=True)
    with temporary_home() as home:
        env = dict(os.environ, CODEX_HOME=home)
        shutil.copytree(ROOT / "skills/divetap", Path(home) / "skills/divetap")
        subprocess.run(["codex", "mcp", "add", "divetap", "--", str(binary), "mcp"], env=env,
                       stdout=subprocess.DEVNULL, check=True, timeout=15)
        proc = subprocess.Popen(["codex", "--no-daemon", "app-server", "--stdio"], cwd=ROOT,
                                env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                text=True, start_new_session=True)

        def timeout(*_):
            raise TimeoutError("Codex verification timed out")

        signal.signal(signal.SIGALRM, timeout)
        signal.alarm(140 if args.live_roundtrip else 95)
        try:
            Client(proc).check(args.live, binary, home, args.receipt, args.live_roundtrip)
        finally:
            signal.alarm(0)
            proc.stdin.close()
            try:
                proc.wait(timeout=4)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGTERM)
                proc.wait(timeout=4)


if __name__ == "__main__":
    main()

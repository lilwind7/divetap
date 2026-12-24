#!/usr/bin/env python3
"""Isolated Chrome integration check. No Skydive dispatch unless --live is explicit."""
import argparse
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import subprocess
import threading
import time

from check_codex import Client, ROOT, frontmost, temporary_home

CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
FIXTURE = ROOT / ".build/browser-fixture"
HOST = "com.openai.codex"


@contextmanager
def pages(scenario=None):
    prefix = "/a" + secrets.token_hex(10)
    titles = {"left": "Left", "target": "Review", "right": "Right", "other": "Other"}
    codes = {label: str(100000 + secrets.randbelow(900000)) for label in ("BUILD", "REVIEW")}
    seen = []

    class Board(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            name = self.path.split("/")[-1]
            if (name == "signin" and self.path == prefix + "/signin"
                    and hasattr(scenario, "redirect")):
                self.send_response(302)
                self.send_header("Location", scenario.redirect)
                self.end_headers()
                return
            if (name in ("advance", "wait") and self.path == prefix + "/" + name
                    and hasattr(scenario, "route")):
                body = scenario.route(name).encode()
                self.send_response(200)
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(body)
                return
            if self.path != prefix + "/" + name or name not in titles:
                self.send_error(404)
                return
            seen.append(name)
            content = "<p>Local test page</p>"
            if name == "target":
                content = "".join(f"<p>{label} &nbsp; <b>{value}</b></p>" for label, value in codes.items())
                if scenario:
                    content = scenario.html()
            doc = f"""<!doctype html><title>DiveTap {titles[name]}</title>
                <style>body{{font:28px system-ui;margin:12%;background:#f3faf8;color:#143b38}}
                b{{font:600 44px monospace}} h1{{font-size:32px}}</style>
                <h1>DiveTap {titles[name]}</h1>{content}""".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(doc)))
            self.end_headers()
            self.wfile.write(doc)

        def do_POST(self):
            if scenario and self.path in {f"{prefix}/{i}" for i in range(len(scenario.codes))}:
                index = int(self.path.split("/")[-1])
                scenario.clicks.append(index)
                body = scenario.codes[index].encode()
                self.send_response(200)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            else:
                self.send_error(404)

    with ThreadingHTTPServer(("127.0.0.1", 0), Board) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            yield f"http://127.0.0.1:{server.server_port}{prefix}", codes, seen
        finally:
            server.shutdown()


@contextmanager
def chrome(base, home, seen, *, allow_test_popups=False):
    command = [str(CHROME), "--user-data-dir=" + str(Path(home) / "profile"),
               "--no-first-run", "--no-default-browser-check", "--disable-background-networking",
               "--disable-sync", "--disable-extensions", "--disable-component-update", "--window-size=960,700"]
    if allow_test_popups:
        command.append("--disable-popup-blocking")
    browser = subprocess.Popen(command + [base + "/left", base + "/target"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        def loaded(expected):
            deadline = time.monotonic() + 12
            while not expected.issubset(seen):
                if time.monotonic() > deadline or browser.poll() is not None:
                    raise RuntimeError("Isolated Chrome did not load the test pages")
                time.sleep(0.08)
        loaded({"left", "target"})
        subprocess.run(command + ["--new-window", base + "/right", base + "/other"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10, check=True)
        loaded({"right", "other"})
        time.sleep(0.6)
        if browser.poll() is not None:
            raise RuntimeError("Isolated browser exited")
        yield [str(browser.pid), base]
    finally:
        if browser.poll() is None:
            browser.terminate()
            browser.wait(timeout=10)


@contextmanager
def codex(args, fixture=FIXTURE):
    with temporary_home() as home:
        env = dict(os.environ, CODEX_HOME=home)
        shutil.copytree(ROOT / "skills/divetap", Path(home) / "skills/divetap")
        subprocess.run(["codex", "mcp", "add", "divetap", "--", str(fixture), "mcp", *args],
                       env=env, check=True, stdout=subprocess.DEVNULL, timeout=15)
        proc = subprocess.Popen(["codex", "--no-daemon", "app-server", "--stdio"], cwd=ROOT,
                                env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                text=True, start_new_session=True)
        try:
            yield Client(proc).check(False, fixture, home, None)
        finally:
            proc.stdin.close()
            try:
                proc.wait(timeout=4)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGTERM)
                proc.wait(timeout=4)


def verify(args, seen):
    subprocess.run([str(FIXTURE), "verify", *args], timeout=10, check=True)
    if sorted(seen) != ["left", "other", "right", "target"]:
        raise RuntimeError("A fixture page reloaded or opened twice")


def check_live(call, args, codes, seen):
    for label, digits in codes.items():
        deadline = time.monotonic() + 4
        while not call("divetap_doctor", {})["ready"]:
            if time.monotonic() >= deadline:
                raise RuntimeError("Skydive is unavailable. No further action.")
            time.sleep(0.25)
        if not frontmost(HOST):
            raise RuntimeError("Codex must be in front before each handoff")
        result = call("divetap_run", {
            "focus_app": "com.google.Chrome", "browser_url": args[1] + "/target",
            "task": f"In the selected DiveTap Review page only, read the six digits beside {label}. "
                    "Return only those digits. Do not use any other page or app.",
            "mode": "observe", "key": "tab-" + secrets.token_hex(10), "wait_seconds": 40,
        })
        if (result.get("status") != "reported" or result.get("answer") != digits
                or result.get("browser") != "tab_reused" or result.get("focus") != "restored"
                or result.get("reused") or not frontmost(HOST)):
            print(json.dumps({k: result.get(k) for k in ("status", "focus", "browser", "code")}), flush=True)
            raise RuntimeError("Live browser verification stopped. Do not resubmit.")
        verify(args, seen)
        print(f"{label}: correct answer, existing tab, original window count, returned to Codex.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", help="Allow two real read-only tasks on your screen")
    parser.add_argument("--codex", action="store_true", help="Also check the MCP connection without dispatch")
    options = parser.parse_args()
    if not CHROME.is_file() or not FIXTURE.is_file():
        parser.error("Install Google Chrome and build with make .build/browser-fixture first.")
    if options.live and not frontmost(HOST):
        parser.error("Start the live check with Codex Desktop in front.")

    def timeout(*_):
        raise TimeoutError("Browser check timed out")

    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(175)
    with pages() as (base, codes, seen), temporary_home() as home, chrome(base, home, seen) as args:
        subprocess.run([str(FIXTURE), "check", *args], check=True, timeout=25)
        if sorted(seen) != ["left", "other", "right", "target"]:
            raise RuntimeError("Unexpected loads during window selection")
        if options.live or options.codex:
            with codex(args) as call:
                if options.live:
                    check_live(call, args, codes, seen)
    signal.alarm(0)


if __name__ == "__main__":
    main()

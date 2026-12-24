#!/usr/bin/env python3
"""Exercise Chrome landings in disposable profiles. Only --live uses Skydive."""
import argparse
import json
import secrets
import threading
import time
from urllib.parse import urljoin

from check_browser import HOST, chrome, codex, frontmost, pages, temporary_home
from check_navigation import fixture


class Terminal:
    def __init__(self):
        self.codes = [str(code) for code in secrets.SystemRandom().sample(range(100000, 1000000), 2)]
        self.clicks = []

    def html(self):
        return """
        <script>
        document.title = document.querySelector('h1').textContent = 'Test Terminal';
        </script>
        <p>Session code <b>""" + self.codes[0] + """</b></p>
        <button style="padding:16px;font:24px system-ui" id="status">Check status</button>
        <p id="health"></p>
        <script>
        document.querySelector('#status').onclick = async () => {
          const response = await fetch('./1', {method:'POST'});
          document.querySelector('#health').textContent = 'Health code ' + await response.text();
        };
        </script>"""


class Portal:
    def __init__(self, flow, target, visits, live):
        self.target, self.visits, self.live = target, visits, live
        self.flow = flow
        self.redirect = target
        self.start = threading.Event()

    def route(self, name):
        if self.live:
            return ""
        if name == "wait":
            return "go" if self.start.wait(20) else ""
        self.start.set()
        deadline = time.monotonic() + 7
        while self.visits.count("target") < (2 if self.flow == "double" else 1):
            if time.monotonic() >= deadline:
                return ""
            time.sleep(0.05)
        return "ready"

    def html(self):
        script = {
            "redirect": "location.replace('./signin')",
            "popup": "window.open(url, '_blank', 'popup,width=800,height=620')",
            "double": "window.open(url); window.open(url)",
        }.get(self.flow, "const child = window.open('about:blank'); setTimeout(()=>child.location=url,250)")
        return """
        <p>Local test environment</p>
        <button style="padding:16px;font:24px system-ui">Open terminal</button>
        <script>
        const button = document.querySelector('button');
        const url = """ + json.dumps(self.target) + """;
        button.onclick = () => { """ + script + """ };
        </script>""" + ("" if self.live else """
        <script>fetch('./wait').then(r=>r.text()).then(v=>{if(v==='go')button.click()})</script>""")


def live_steps(args, board, visits, seen, flow):
    fixture("check", args)
    selector = {"browser_url": args[1] + "/target",
                "browser_destination_origin": urljoin(args[2], "/")}
    with codex(args) as call:
        for step, task in enumerate((
            "On DiveTap Review click Open terminal once. On arrival only read the six digits next to Session code.",
            "On Test Terminal click Check status once and read the six digits next to Health code.",
        )):
            deadline = time.monotonic() + 10
            while not call("divetap_doctor", {})["ready"]:
                if time.monotonic() >= deadline:
                    raise RuntimeError("Skydive unavailable")
                time.sleep(0.3)
            if not frontmost(HOST):
                raise RuntimeError("Start in Codex Desktop")
            print(flow, "dispatch", step + 1, flush=True)
            result = call("divetap_run", dict(
                task=task + " Return just those six digits.",
                context="Only this local test. No other clicks, apps, typing or refresh.",
                mode="act", focus_app="com.google.Chrome", key="landing-" + secrets.token_hex(12),
                expect_answer=board.codes[step], wait_seconds=45, return_to_codex=True, **selector))
            for _ in range(3):
                if result.get("status") != "pending":
                    break
                result = call("divetap_result", dict(id=result["id"], wait_seconds=30))
            print(json.dumps({k: result.get(k) for k in
                              ("status", "browser_transition", "focus", "answer_match", "code")}), flush=True)
            expected = "same_tab" if step else ("cross_origin" if flow == "redirect" else "new_tab")
            if (result.get("status") != "reported" or result.get("focus") != "restored"
                    or not result.get("answer_match") or result.get("browser") != "tab_reused"
                    or not result.get("browser_from") or result["browser_from"] != result["id"]
                    or result.get("browser_transition") != expected or not frontmost(HOST)
                    or result.get("reused") or board.clicks != ([1] if step else [])
                    or visits != ["target"] or sorted(seen) != ["left", "other", "right", "target"]):
                raise RuntimeError("Unexpected result. Do not resubmit.")
            fixture("arrived", args)
            selector = {"browser_from": result["browser_from"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", help="Two real tasks per flow, four by default")
    parser.add_argument("--flow", choices=["redirect", "new"])
    options = parser.parse_args()
    flows = ["redirect", "new"] if options.live else ["redirect", "new", "popup", "double", "wrong", "unknown"]
    for flow in [options.flow] if options.flow else flows:
        if options.live and not frontmost(HOST):
            parser.error("Start in Codex Desktop")
        board = Terminal()
        with pages(board) as (end, _, visits), temporary_home() as home:
            # Exercise a hostname change as well as separate loopback ports.
            target = (end.replace("127.0.0.1", "localhost") if flow == "new" else end) + "/target"
            if flow == "unknown":
                target += "#session=" + secrets.token_hex(18)
            portal = Portal(flow, target, visits, options.live)
            with pages(portal) as (base, _, seen), chrome(
                    base, home, seen, allow_test_popups=not options.live) as child:
                args = child + [target, flow]
                if options.live:
                    live_steps(args, board, visits, seen, flow)
                else:
                    fixture("transition", args)
                    if flow not in ("double", "wrong"):
                        fixture("arrived", args)
                if (sorted(seen) != ["left", "other", "right", "target"]
                        or visits != ["target"] * (2 if flow == "double" else 1)):
                    raise RuntimeError("Unexpected page loads")
                print(flow, "passed", flush=True)


if __name__ == "__main__":
    main()

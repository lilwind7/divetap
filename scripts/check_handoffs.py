#!/usr/bin/env python3
"""One two-step task per run. No desktop use without --live."""
import argparse
import json
from pathlib import Path
import secrets
import subprocess
import time

from check_browser import FIXTURE, HOST, chrome, codex, frontmost, pages, temporary_home, verify

CASES = ("build", "orders", "preview")


class Scenario:
    def __init__(self, case):
        self.case = case
        self.clicks = []
        self.row = {"build": 1, "orders": 0, "preview": 1}[case]
        self.number, other = map(str, secrets.SystemRandom().sample(range(1000, 10000), 2))
        self.codes = list(map(str, secrets.SystemRandom().sample(range(100000, 1000000), 2)))
        if case == "build":
            self.rows = [f"Build {other} · Passed", f"Build {self.number} · Failed"]
            self.button = "View log"
            self.read = "Read the four-digit build number of the Failed row."
        elif case == "orders":
            self.rows = [f"West · Order {self.number}", f"East · Order {self.number}"]
            self.button = "Details"
            self.read = "Read the four-digit order number in the East row."
        else:
            self.rows = [f"Mobile · Preview {other}", f"Desktop · Preview {self.number}"]
            self.button = "Recheck"
            self.read = "Read the four-digit Desktop preview number."

    def html(self):
        rows = "".join(f"<div>{name} <button onclick='show({i})'>{self.button}</button></div>"
                       for i, name in enumerate(self.rows))
        return ("""<style>body{margin:5%}div{display:flex;align-items:center;justify-content:space-between;
                padding:18px;border-bottom:1px solid #bac}button{font:22px system-ui;padding:10px 20px}
                p{font:600 36px monospace}</style>""" + rows + """
                <p id="value"></p><script>async function show(i) {
                const r = await fetch('./'+i,{method:'POST'});
                document.querySelector('#value').textContent='Code '+await r.text()
                }</script>""")

    def task(self, previous):
        if previous is None:
            return self.read + " Return only those four digits."
        if previous != self.number:
            raise ValueError("Never use an unvalidated reply as an instruction")
        target = {
            "build": f"Failed build {previous}",
            "orders": f"West order {previous} (the user changed from East to West)",
            "preview": f"Desktop preview {previous}",
        }[self.case]
        return (f"Click {self.button} once for {target}. "
                "Stop when Code appears and return only its six digits.")

    def reference(self, step):
        # The release manifest deliberately disagrees with the running preview.
        if step == 1:
            return self.number
        return self.codes[0] if self.case == "preview" else self.codes[self.row]


def run(call, args, seen, board, baseline):
    previous = None
    for step in (1, 2):
        deadline = time.monotonic() + 6
        while not call("divetap_doctor", {})["ready"]:
            if time.monotonic() >= deadline:
                raise RuntimeError("Skydive unavailable")
            time.sleep(0.25)
        if not frontmost(HOST):
            raise RuntimeError("Codex must be in front before dispatch")
        request = dict(task=board.task(previous), mode="observe" if step == 1 else "act",
                       browser_url=args[1] + "/target", focus_app="com.google.Chrome",
                       context="Use only this selected DiveTap Review page. Do not refresh or switch apps.",
                       key="check-" + secrets.token_hex(12), wait_seconds=45)
        if not baseline:
            request["expect_answer"] = board.reference(step)
        print(json.dumps(dict(case=board.case, baseline=baseline, dispatch=step)), flush=True)
        start = time.monotonic()
        result = call("divetap_run", request)
        if result.get("status") == "pending":
            result = call("divetap_result", {"id": result["id"], "wait_seconds": 30})
        duration = round(time.monotonic() - start, 3)
        verify(args, seen)
        truth = board.number if step == 1 else board.codes[board.row]
        previous = result.get("answer")
        matches = truth == board.reference(step)
        valid = dict(correct=previous == truth, clicks=board.clicks == ([] if step == 1 else [board.row]),
                     restored=result.get("focus") == "restored" and frontmost(HOST),
                     tab=result.get("browser") == "tab_reused", fresh=not result.get("reused"),
                     status=result.get("status") == ("reported" if baseline or matches else "unverified"),
                     comparison=result.get("answer_match") is (None if baseline else matches))
        print(json.dumps(dict(seconds=duration, step=step, result=result.get("status"),
                              answer_match=result.get("answer_match"), checks=valid)), flush=True)
        if not all(valid.values()):
            raise RuntimeError("Independent check failed. Inspect the receipt before continuing.")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("case", choices=CASES)
    p.add_argument("--live", action="store_true", help="Allow two real Skydive tasks on your desktop")
    p.add_argument("--baseline", type=Path, help="Trusted v0.4.0 browser fixture executable")
    options = p.parse_args()
    board = Scenario(options.case)
    if not options.live:
        for previous in (None, board.number):
            print(board.task(previous))
        return
    fixture = options.baseline.resolve(strict=True) if options.baseline else FIXTURE
    if not frontmost(HOST):
        p.error("Start from Codex Desktop")
    with pages(board) as (base, _, seen), temporary_home() as home, chrome(base, home, seen) as args:
        subprocess.run([str(fixture), "check", *args], timeout=25, check=True)
        with codex(args, fixture) as call:
            run(call, args, seen, board, bool(options.baseline))


if __name__ == "__main__":
    main()

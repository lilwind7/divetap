#!/usr/bin/env python3
"""Exercise Chrome history changes. Only --live sends three Skydive tasks."""
import argparse
import json
import secrets
import subprocess
import threading
import time

from check_browser import FIXTURE, HOST, chrome, codex, frontmost, pages, temporary_home


class Navigation:
    def __init__(self, live):
        self.live = live
        self.codes = list(map(str, secrets.SystemRandom().sample(range(100000, 1000000), 3)))
        self.clicks = []
        self.ready = [threading.Event(), threading.Event()]
        self.index = {"advance": 0, "wait": 0}

    def route(self, name):
        i = self.index[name]
        self.index[name] += 1
        if self.live or i >= 2:
            return ""
        if name == "wait":
            return str(i) if self.ready[i].wait(15) else ""
        self.ready[i].set()
        deadline = time.monotonic() + 5
        while len(self.clicks) <= i and time.monotonic() < deadline:
            time.sleep(0.02)
        return ["/detail", "/target"][i] if self.clicks == list(range(i + 1)) else ""

    def html(self):
        return """
        <style>button{font:24px system-ui;padding:16px}output{display:block;margin:24px}</style>
        <button id="nav">Details</button><output></output>
        <script>
        const button=document.querySelector('button'), result=document.querySelector('output');
        async function render(detail) {
            document.title=detail?'DiveTap Detail':'DiveTap Review';
            document.querySelector('h1').textContent=document.title;
            button.textContent=detail?'Back to list':'Details';
            result.textContent='';
            const response=await fetch('./'+step++,{method:'POST'});
            result.textContent='Code '+await response.text();
        }
        let step=0;
        button.onclick=()=>{
            if(location.pathname.endsWith('/detail')) return history.back();
            history.pushState({},'', './detail');
            render(true)
        };
        onpopstate=()=>render(false);
        </script>""" + ("" if self.live else """
        <script>
        (async()=>{for(let i=0;i<2;i++){
            if(await (await fetch('./wait')).text()===String(i))button.click();
        }})();
        </script>""")


def fixture(action, args):
    subprocess.run([str(FIXTURE), action, *args], check=True, timeout=25)


def live_steps(call, board, args, seen):
    selector = {"browser_url": args[1] + "/target"}
    for i, task in enumerate((
        "In DiveTap Review click Details once.",
        "In DiveTap Detail click Back to list once.",
        "In DiveTap Review click Details once.",
    )):
        if i:
            fixture("hide", args)
        deadline = time.monotonic() + 8
        while not call("divetap_doctor", {})["ready"]:
            if time.monotonic() > deadline:
                raise RuntimeError("Skydive unavailable")
            time.sleep(0.3)
        if not frontmost(HOST):
            raise RuntimeError("Codex must be in front")
        print(json.dumps({"attempt": i + 1}), flush=True)
        result = call("divetap_run", dict(
            task=task + " Stop and return only the six digits next to Code.",
            context="Use only the selected local test page. No other apps, tabs or refresh.",
            mode="act", focus_app="com.google.Chrome", key="nav-" + secrets.token_hex(12),
            expect_answer=board.codes[i], wait_seconds=45, return_to_codex=True, **selector))
        if result.get("status") == "pending":
            result = call("divetap_result", dict(id=result["id"], wait_seconds=30))
        print(json.dumps({k: result.get(k) for k in
                          ("status", "browser", "focus", "answer_match", "code")}), flush=True)
        if (result.get("status") != "reported" or result.get("focus") != "restored"
                or not result.get("answer_match") or result.get("browser") != "tab_reused"
                or not result.get("browser_from") or result["browser_from"] != result.get("id")
                or result.get("reused") or not frontmost(HOST)
                or board.clicks != list(range(i + 1)) or sorted(seen) != ["left", "other", "right", "target"]):
            raise RuntimeError("Navigation check failed. Do not resubmit.")
        selector = {"browser_from": result["browser_from"]}
        fixture("detail" if i % 2 == 0 else "verify", args)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", help="Run three real local Chrome tasks via Skydive")
    live = parser.parse_args().live
    board = Navigation(live)
    if live and not frontmost(HOST):
        parser.error("Start with Codex Desktop in front")
    with pages(board) as (base, _, seen), temporary_home() as home, chrome(base, home, seen) as args:
        if live:
            fixture("check", args)
            with codex(args) as call:
                live_steps(call, board, args, seen)
        else:
            fixture("follow", args)
            if board.clicks != [0, 1]:
                raise RuntimeError("Unexpected history changes")
        if sorted(seen) != ["left", "other", "right", "target"]:
            raise RuntimeError("Unexpected navigation or duplicate load")
        print("History check passed. Original windows and tabs intact.", flush=True)


if __name__ == "__main__":
    main()

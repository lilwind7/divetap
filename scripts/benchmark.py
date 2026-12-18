#!/usr/bin/env python3
"""Paired live CLI comparison. Preview the schedule by default. Never retry a slot."""
import argparse
import json
import os
from pathlib import Path
import random
import re
import secrets
import select
import sqlite3
import subprocess
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
BENCH = ROOT / ".build/bench"
TASK = ("In the DiveTap Lab window only, click View log once for the Failed row. "
        "Return only the six digits of the failure code. Do not use any other window.")
TAP, OTHER = "divetap", "skydive-mac-cli"
# Same row and first mover in each phase. Each stratum is balanced AB / BA.
PAIRS = [("warm", TAP), ("closed", OTHER), ("warm", OTHER), ("cold", TAP),
         ("warm", TAP), ("closed", TAP), ("warm", OTHER), ("cold", OTHER)]


def schedule():
    rng = random.Random(20261218)
    rows = [1, 2, 3, 1, 2, 3, 1, 3]
    rng.shuffle(rows)
    for i, ((state, first), row) in enumerate(zip(PAIRS, rows)):
        for offset, tool in enumerate([first, OTHER if first == TAP else TAP]):
            yield dict(slot=i * 2 + offset + 1, pair=i + 1, state=state, row=row, tool=tool)


def connect():
    # Never hold the store open across app restarts. Export only two timestamps.
    root = Path.home() / "Library/Application Support/com.openai.sky.dive/Tasks"
    profiles = [p for p in root.iterdir() if re.fullmatch("[a-fA-F0-9]{64}", p.name)]
    if len(profiles) != 1 or root.is_symlink() or profiles[0].is_symlink():
        raise ValueError("Expected one live store")
    file = profiles[0] / "primary.sqlite3"
    for suffix in ("", "-wal", "-shm"):
        path = file.with_name(file.name + suffix)
        if path.is_symlink() or not path.is_file() or path.stat().st_uid != os.getuid():
            raise ValueError("Store unavailable")
    db = sqlite3.connect(file.as_uri() + "?mode=ro", uri=True, timeout=0.01)
    db.execute("PRAGMA trusted_schema=OFF")
    db.execute("PRAGMA query_only=ON")
    return db


class Observer:
    """Sample only new typed records containing the lab task. No title, answer or ID leaves SQLite."""
    def __init__(self):
        self.stop = threading.Event()
        self.record = self.done = None
        self.floor = None
        try:
            db = connect()
            try:
                self.floor = db.execute("SELECT ifnull(max(id),0) FROM tasks").fetchone()[0]
            finally:
                db.close()
        except (sqlite3.Error, OSError, ValueError):
            pass  # App already stopped. Omit this diagnostic instead of guessing.

    def watch(self):
        if self.floor is None:
            return
        db = None
        try:
            while not self.stop.is_set():
                try:
                    if db is None:
                        db = connect()
                    rows = db.execute("""
                        SELECT json_extract(CAST(record AS TEXT),'$.state')='done'
                        FROM tasks WHERE id > ? AND json_valid(CAST(record AS TEXT))
                        AND json_extract(CAST(record AS TEXT),'$.source')='typed'
                        AND instr(json_extract(CAST(record AS TEXT),'$.request'), ?) > 0 LIMIT 2
                    """, (self.floor, TASK)).fetchall()
                    if len(rows) > 1:
                        self.record = self.done = None
                        return
                    if rows:
                        now = time.perf_counter()
                        self.record = self.record or now
                        if rows[0][0]:
                            self.done = now
                            return
                except (sqlite3.Error, OSError, ValueError):
                    if db is not None:
                        db.close()
                        db = None
                self.stop.wait(0.015)
        finally:
            if db is not None:
                db.close()


def score(tool, report, exit_code, clicks, expected):
    one = (len(clicks) == 1 and clicks[0].get("clicks") == 1
           and clicks[0].get("right_button") is True and clicks[0].get("code") == expected)
    match = report.get("answer") == expected
    if tool == TAP:
        replied = (report.get("status") == "reported" and report.get("receipt") == "matched"
                   and not report.get("reused"))
        reason = report.get("code", report.get("status"))
    else:
        replied = report.get("ok") is True and report.get("submitted") is True and report.get("mode") == "title"
        reason = report.get("kind")
    success = exit_code == 0 and replied and one and match
    if success:
        reason = "ok"
    elif replied:
        reason = "click_mismatch" if not one else "answer_mismatch"
    if not isinstance(reason, str) or not re.fullmatch("[a-z_]{1,48}", reason):
        reason = "cli_error"
    return dict(success=success, outcome=reason, clicks=len(clicks), correct_click=one, exact=match)


def command(args, case):
    if case["tool"] == TAP:
        launch = ["--launch"] if args.launch and case["state"] == "cold" else []
        stay = ["--stay"] if args.stay else []
        return [args.divetap, "run", "--act", *launch, *stay, "--key", "bench-" + secrets.token_hex(16),
                "--wait", "35", TASK]
    launch = [] if case["state"] == "cold" else ["--no-launch"]
    return [args.rival, "--title", "--keep-open", "--json", "--timeout", "35", *launch, TASK]


def setup(state):
    check = subprocess.run([BENCH / "state", state], capture_output=True, text=True, timeout=20)
    if check.returncode or check.stdout.strip() != state:
        raise RuntimeError("Unsafe initial state. Inspect Skydive before continuing. " + check.stdout.strip())
    time.sleep(0.55)


def trial(args, case, journal):
    observer = Observer()
    setup(case["state"])
    board = subprocess.Popen([BENCH / "board", "lab", "--row", str(case["row"])],
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, bufsize=0)
    try:
        if not select.select([board.stdout], [], [], 5)[0]:
            raise RuntimeError("Board did not start")
        ready = json.loads(board.stdout.readline())
        if ready.get("status") != "ready" or ready.get("row") != case["row"]:
            raise RuntimeError("Wrong fixture")
        expected = ready["expected_label"].split()[-1]
        if not re.fullmatch("[0-9]{6}", expected) or select.select([board.stdout], [], [], 0)[0]:
            raise RuntimeError("Invalid or disturbed fixture")
        argv = command(args, case)
        monitor = threading.Thread(target=observer.watch, daemon=True)
        monitor.start()
        # A crash after this reservation consumes the slot. Never replay an uncertain task.
        print(json.dumps(dict(case, outcome="reserved")), file=journal, flush=True)
        os.fsync(journal.fileno())
        clicks, first_click = [], None
        start = time.perf_counter()
        child = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        try:
            while child.poll() is None:
                if time.perf_counter() - start > 85:
                    raise RuntimeError("Timed out. Inspect Skydive. Do not resubmit.")
                if select.select([board.stdout], [], [], 0.005)[0]:
                    first_click = first_click or time.perf_counter()
                    clicks.append(json.loads(board.stdout.readline()))
            raw = child.stdout.read()
            end = time.perf_counter()
        finally:
            observer.stop.set()
            if child.poll() is None:
                child.terminate()
                child.wait(timeout=5)
            monitor.join(timeout=1)
        try:
            report = json.loads(raw)
        except (ValueError, UnicodeError):
            report = {}
        # Keep the board around briefly so a duplicate click after the reply still counts.
        cutoff = time.perf_counter() + 0.45
        while select.select([board.stdout], [], [], max(0, cutoff - time.perf_counter()))[0]:
            first_click = first_click or time.perf_counter()
            clicks.append(json.loads(board.stdout.readline()))
        def ms(t):
            return round(1000 * (t - start)) if t is not None else None
        result = dict(case, **score(case["tool"], report, child.returncode, clicks, expected),
                      total_ms=ms(end), click_ms=ms(first_click), record_ms=ms(observer.record),
                      done_ms=ms(observer.done))
        if case["tool"] == TAP and type(report.get("dispatch_ms")) is int:
            result["dispatch_ms"] = report["dispatch_ms"]
        return result
    finally:
        if board.poll() is None:
            board.terminate()
        board.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--divetap", type=Path, default=ROOT / ".build/release/divetap")
    parser.add_argument("--rival", type=Path, default=BENCH / OTHER)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--first", type=int, default=1)
    parser.add_argument("--last", type=int, default=16)
    parser.add_argument("--live", action="store_true", help="Allow GUI interaction and account usage")
    parser.add_argument("--allow-quit", action="store_true", help="Allow quitting an idle Skydive for cold cases")
    parser.add_argument("--launch", action="store_true", help="Use DiveTap's optional --launch for cold slots")
    parser.add_argument("--stay", action="store_true", help="Disable the return to Codex for DiveTap 0.3+")
    args = parser.parse_args()
    if not 1 <= args.first <= args.last <= 16:
        parser.error("Invalid slot range")
    cases = [case for case in schedule() if args.first <= case["slot"] <= args.last]
    if not args.live:
        for case in cases:
            print(json.dumps(case))
        return
    if not args.output or not all(path.is_file() for path in
                                   (BENCH / "state", BENCH / "board", args.divetap, args.rival)):
        parser.error("Specify --output and build both CLIs, the state helper and the board first.")
    if not args.allow_quit and any(case["state"] == "cold" for case in cases):
        parser.error("Cold cases require --allow-quit.")
    with args.output.open("a+") as journal:
        import fcntl
        fcntl.flock(journal, fcntl.LOCK_EX | fcntl.LOCK_NB)
        journal.seek(0)
        used = {json.loads(line)["slot"] for line in journal}
        if any(case["slot"] in used for case in cases):
            parser.error("Slot already reserved. Never repeat a submitted or ambiguous task.")
        for case in cases:
            result = trial(args, case, journal)
            print(json.dumps(result), file=journal, flush=True)
            print(json.dumps(result), flush=True)
            if not result["success"]:
                raise SystemExit("Stopped on failure. Check app state before starting a different slot.")
            time.sleep(1.0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Offline tests for the paired schedule, action evidence and journal."""
import argparse
from collections import Counter
import json
from pathlib import Path
import tempfile
import unittest

from benchmark import TAP, OTHER, TASK, command, schedule, score
from bench_report import read_journal, summarize

DIGITS = "123456"
CLICK = {"clicks": 1, "right_button": True, "code": DIGITS}
TAP_REPLY = {"answer": DIGITS, "status": "reported", "receipt": "matched"}
OTHER_REPLY = {"answer": DIGITS, "ok": True, "submitted": True, "mode": "title"}


class BenchmarkTests(unittest.TestCase):
    def test_schedule_is_balanced_and_paired(self):
        plan = list(schedule())
        self.assertEqual(list(range(1, 17)), [item["slot"] for item in plan])
        first = Counter((item["state"], item["tool"]) for item in plan[::2])
        for state in ("warm", "closed", "cold"):
            self.assertGreater(first[state, TAP], 0)
            self.assertEqual(first[state, TAP], first[state, OTHER])
        for a, b in zip(plan[::2], plan[1::2]):
            for attr in ("state", "pair", "row"):
                self.assertEqual(a[attr], b[attr])
            self.assertNotEqual(a["tool"], b["tool"])

    def test_both_commands_use_the_same_challenge(self):
        args = argparse.Namespace(divetap="tap", rival="other", launch=True, stay=True)
        keys = set()
        for case in schedule():
            argv = command(args, case)
            self.assertEqual(TASK, argv[-1])
            self.assertNotIn(DIGITS, argv[-1])
            if case["tool"] == TAP:
                self.assertIn("--stay", argv)
                args.stay = False
                self.assertNotIn("--stay", command(args, case))
                args.stay = True
                self.assertEqual("--launch" in argv, case["state"] == "cold")
                keys.add(argv[argv.index("--key") + 1])
            else:
                self.assertNotIn("--stay", argv)
                self.assertIn("--title", argv)
                self.assertEqual("--no-launch" in argv, case["state"] != "cold")
        self.assertEqual(8, len(keys))

    def test_exit_code_or_text_alone_can_never_pass(self):
        for name, reply in ((TAP, TAP_REPLY), (OTHER, OTHER_REPLY)):
            self.assertTrue(score(name, reply, 0, [CLICK], DIGITS)["success"])
            for events in ([], [CLICK, CLICK], [dict(CLICK, right_button=False)], [dict(CLICK, clicks=2)]):
                self.assertFalse(score(name, reply, 0, events, DIGITS)["success"])
            self.assertFalse(score(name, reply, 1, [CLICK], DIGITS)["success"])
            self.assertFalse(score(name, dict(reply, answer="654321"), 0, [CLICK], DIGITS)["success"])
        self.assertFalse(score(TAP, dict(TAP_REPLY, reused=True), 0, [CLICK], DIGITS)["success"])
        self.assertFalse(score(OTHER, dict(OTHER_REPLY, submitted=False), 0, [CLICK], DIGITS)["success"])

    def test_all_failures_count_and_unpaired_times_do_not(self):
        lines = []
        for item in schedule():
            lines.append(json.dumps(dict(item, outcome="reserved")))
            failed = item["slot"] == 1
            proof = score(item["tool"], TAP_REPLY if item["tool"] == TAP else OTHER_REPLY,
                          0, [] if failed else [CLICK], DIGITS)
            lines.append(json.dumps(dict(item, **proof, total_ms=item["slot"])))
        with tempfile.TemporaryDirectory() as d:
            journal = Path(d) / "phase.jsonl"
            journal.write_text("\n".join(lines))
            result = list(summarize(read_journal(journal)))
            self.assertEqual((7, 8), (result[-2]["ok"], result[-2]["n"]))
            self.assertEqual(7, result[-1]["paired_n"])
            self.assertEqual(9, result[-1]["total_ms"])
            self.assertEqual(10, result[-1]["paired_ms"])
            for incomplete in (lines[:-1], lines + lines[:2], lines[1:]):
                journal.write_text("\n".join(incomplete))
                with self.assertRaises(ValueError):
                    read_journal(journal)


if __name__ == "__main__":
    unittest.main()

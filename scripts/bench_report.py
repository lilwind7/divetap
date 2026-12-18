#!/usr/bin/env python3
"""Validate a complete paired journal and print success rates and medians."""
import argparse
import csv
import json
from pathlib import Path
import statistics

from benchmark import OTHER, TAP, schedule

COLUMNS = ("slot", "pair", "state", "row", "tool", "success", "outcome", "clicks",
           "correct_click", "exact", "total_ms", "click_ms", "record_ms", "done_ms", "dispatch_ms")


def read_journal(path):
    plan = {r["slot"]: r for r in schedule()}
    reserved, seen = set(), {}
    for line in path.read_text().splitlines():
        item = json.loads(line)
        slot = item["slot"]
        if slot not in plan or any(item[key] != value for key, value in plan[slot].items()):
            raise ValueError("Row does not match the comparison schedule")
        if item["outcome"] == "reserved":
            if slot in reserved:
                raise ValueError("Duplicate reservation")
            reserved.add(slot)
            continue
        if slot in seen or slot not in reserved:
            raise ValueError("Missing reservation or duplicate result")
        success = item["outcome"] == "ok"
        if success != item["success"] or (success and not (
                item["clicks"] == 1 and item["correct_click"] and item["exact"])):
            raise ValueError("Inconsistent proof")
        seen[slot] = item
    if set(seen) != set(plan):
        raise ValueError("Incomplete journal. Do not discard failed or reserved slots.")
    return [seen[slot] for slot in sorted(seen)]


def med(rows, attr):
    values = [r[attr] for r in rows if r.get(attr) is not None]
    return statistics.median(values) if values else None


def summarize(rows):
    for state in ("warm", "closed", "cold", "warm+closed", "all"):
        cases = [r for r in rows if state == "all" or r["state"] in state.split("+")]
        paired = {r["pair"] for r in cases if r["success"] and r["tool"] == TAP} & {
            r["pair"] for r in cases if r["success"] and r["tool"] == OTHER}
        for name in (TAP, OTHER):
            group = [r for r in cases if r["tool"] == name]
            good = [r for r in group if r["success"]]
            common = [r for r in good if r["pair"] in paired]
            yield dict(state=state, tool=name, ok=len(good), n=len(group), total_ms=med(good, "total_ms"),
                       click_ms=med(good, "click_ms"), record_ms=med(good, "record_ms"),
                       paired_n=len(common), paired_ms=med(common, "total_ms"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("journal", type=Path)
    parser.add_argument("--csv", type=Path, help="Also export the individual trials")
    args = parser.parse_args()
    rows = read_journal(args.journal)
    for summary in summarize(rows):
        print(json.dumps(summary))
    if args.csv:
        with args.csv.open("x", newline="") as out:
            writer = csv.DictWriter(out, fieldnames=COLUMNS, lineterminator="\n")
            writer.writeheader()
            writer.writerows(rows)


if __name__ == "__main__":
    main()

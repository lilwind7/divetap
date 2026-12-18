#!/usr/bin/env python3
"""Measure fresh processes on one Mac. No desktop input, setup or live tasks."""
import argparse
import itertools
import json
import math
from pathlib import Path
import statistics
import subprocess
import time


def measure(program, command, expected=None):
    start = time.perf_counter_ns()
    result = subprocess.run([str(program), *command], stdin=subprocess.DEVNULL, capture_output=True, timeout=10)
    elapsed = (time.perf_counter_ns() - start) / 1e6
    if result.returncode:
        raise RuntimeError("Preflight failed. Check the app state and permissions.")
    if expected is not None:
        report = json.loads(result.stdout)
        if report.get("ready") is not True or report.get("composer") != expected:
            raise RuntimeError("Composer state changed during the comparison.")
    elif not result.stdout.strip():
        raise RuntimeError("Missing version output.")
    return round(elapsed, 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("divetap", type=Path)
    parser.add_argument("rival", type=Path)
    parser.add_argument("--baseline", type=Path, help="Also time a previous DiveTap build in each round")
    parser.add_argument("--pairs", type=int, default=30)
    parser.add_argument("--composer", choices=["empty", "closed"], default="empty")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    programs = {"divetap": args.divetap.resolve(), "skydive-mac-cli": args.rival.resolve()}
    checks = {"divetap": ["doctor"], "skydive-mac-cli": ["--check", "--json", "--title"]}
    if args.baseline:
        programs["baseline"] = args.baseline.resolve()
        checks["baseline"] = ["doctor"]
    orders = list(itertools.permutations(programs))
    if args.pairs <= 0 or args.pairs % len(orders):
        parser.error(f"Use a positive multiple of {len(orders)} rounds to balance execution order.")
    modes = {"process": {name: ["--version"] for name in programs}, "ready": checks}
    with args.output.open("x") as out:
        for mode, commands in modes.items():
            timings = {name: [] for name in programs}
            for index in range(args.pairs):
                for name in orders[index % len(orders)]:
                    elapsed = measure(programs[name], commands[name], args.composer if mode == "ready" else None)
                    timings[name].append(elapsed)
                    record = dict(mode=mode, pair=index + 1, tool=name, ms=elapsed)
                    print(json.dumps(record), file=out, flush=True)
            for name, values in timings.items():
                print(mode, name, "n", len(values), "median_ms", round(statistics.median(values), 2),
                      "p95_ms", sorted(values)[math.ceil(0.95 * len(values)) - 1], flush=True)


if __name__ == "__main__":
    main()

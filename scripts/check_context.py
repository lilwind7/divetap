#!/usr/bin/env python3
"""Run the same labeled handoff examples through any DiveTap CLI, offline."""
import argparse
import json
from pathlib import Path
import subprocess

PHRASES = [
    "再查一下刚才那笔。", "继续刚才的操作", "还是那个页面", "按照之前的要求",
    "再看看上次那个订单", "请继续。", "重复上一步", "打开之前那个页面",
    "Check the previous order.", "Do that again!", "Same as before.",
    "Continue where we left off.", "Check it again.", "Click that one.",
    "Inspect the previous tab.", "Repeat the last step.",
    "和刚才一样", "继续上一步", "依照上次的要求操作", "按刚才说的做", "再查一下刚刚那个订单。",
    "照旧", "继续上次的任务", "照着之前那样做", "Do the same thing.", "Try that one again.",
    "Check that order again.", "Repeat the previous step", "Continue as before.",
    "Open the same page", "Recheck the same row",
]
MISSING = [{"task": text} for text in PHRASES] + [{"task": "再查一下刚才那笔。", "context": "还是刚才那个"}]
SPECIFIC = [
    {"task": "读取订单 A-102 的状态。"},
    {"task": "查一下刚才那笔订单 A-102，返回它的状态。"},
    {"task": "读出页面上「继续」按钮附近的报错。"},
    {"task": "打开之前那个页面", "browser_url": "http://localhost:3000/demo"},
    {"task": "再查一下刚才那笔。", "context": "只读取北区订单 A-102 的状态。"},
    {"task": "检查当前窗口的错误提示，返回错误码。"},
    {"task": "按之前的要求检查北区订单 123 的状态，不要提交。"},
    {"task": "继续检查第 2 行并报告测试名。"},
    {"task": "Read the selected build's status."},
    {"task": "Click the button labeled Continue once.", "mode": "act"},
    {"task": "Inspect the previous tab.", "browser_title": "Local Preview"},
    {"task": "Check it again.", "context": "Read the revision on the Desktop card only."},
    {"task": "Read the first failed row and its error code.", "fields": ["row", "code"]},
    {"task": "Open the same order A-102 and stop at the details view.", "mode": "act"},
    {"task": "Read the status of the previous build 1357 in West."},
    {"task": "Check whether the heading says 'Same as before'."},
    {"task": "Read the last row"},
    {"task": "Inspect the last tab"},
    {"task": "Check the previous order A-42 for its shipping status."},
    {"task": "Read build 8123. Do the same for 8124."},
    {"task": "按刚才说的做，只查西区 124 的版本号。"},
    {"task": "点开最后一条订单，读编号后停下。"},
    {"task": "继续查看报错代码。"},
    {"task": "在当前页查看上一笔付款的状态。"},
]


def preview(cli, request):
    proc = subprocess.run([str(cli), "preview", "--json"], input=json.dumps(request),
                          text=True, capture_output=True, timeout=5)
    reply = json.loads(proc.stdout)
    if proc.returncode == 0 and reply.get("status") == "preview" and reply.get("sent") is False:
        return True
    if proc.returncode == 1 and reply.get("code") == "missing_context":
        return False
    raise ValueError("Unexpected CLI response")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("cli", type=Path)
    p.add_argument("--require-pass", action="store_true")
    args = p.parse_args()
    blocked = sum(not preview(args.cli, item) for item in MISSING)
    accepted = sum(preview(args.cli, item) for item in SPECIFIC)
    print(json.dumps(dict(blocked=blocked, ambiguous=len(MISSING), accepted=accepted, specific=len(SPECIFIC))))
    if args.require_pass and (blocked != len(MISSING) or accepted != len(SPECIFIC)):
        raise SystemExit(1)


if __name__ == "__main__":
    main()

# Measuring a Skydive bridge

[Design](design.md) · [One Codex integration check](verification.md) · [Security](../SECURITY.md)

These are native macOS CLI tests. They exclude installation, model planning in Codex and MCP client startup. Keep raw logs private in `local-results/`. Use a new journal for each planned phase. Never recycle a failed slot.

## Prepare local builds

Use Apple silicon or Intel macOS 26+, Xcode 26 and Python 3.9+. Build the local fixture and test helpers outside the install path. None of these commands opens Skydive.

```sh
umask 077
mkdir -p .build/bench local-results
make build
cp .build/release/divetap .build/bench/board
xcrun swiftc -parse-as-library -swift-version 5 -O \
  Sources/DiveTap/Support.swift Sources/DiveTap/Accessibility.swift \
  scripts/bench_state.swift -o .build/bench/state
python3 scripts/test_benchmark.py
python3 scripts/benchmark.py
```

The comparison adapter expects [skydive-mac-cli v1.1.0](https://github.com/PallavAg/skydive-mac-cli/tree/301cb37ae773f619f7913ec3e1df6c5ea01012df). Review the pinned code before building. A third-party CLI runs with your terminal's permissions. The following uses a reviewed source archive in `.build/bench/other/` with its top-level directory stripped. No global installation or package launcher is required.

```sh
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macosx14.0" \
  .build/bench/other/Sources/*.swift -o .build/bench/skydive-mac-cli
.build/bench/skydive-mac-cli --version
```

Record both revisions, build flags, hardware, app versions, UI languages, signing and terminal permissions locally. Keep the same fixture and comparator binaries throughout. If a bridge changes mid-run, mark the slot and report each build separately.

## Offline receipt benchmark

This uses a temporary SQLite writer and DiveTap’s production receipt reader. It never opens a user profile. Each iteration schedules a completed synthetic row at a different offset, measures the time between the writer’s commit and a validated reply, then checks the answer. The temporary database is removed on exit.

```sh
xcrun swiftc -parse-as-library -swift-version 5 -O \
  $(find Sources/DiveTap -name '*.swift' ! -name main.swift) \
  scripts/bench_receipt.swift -o .build/bench/receipt
.build/bench/receipt > local-results/receipt.bench.jsonl
```

To compare another revision, compile the same fixture with that revision's source files. This isolates the reader and local ledger. It says nothing about model time or desktop actions.

## Startup without live work

Start Skydive manually, leave an empty composer open, and use a host with existing Accessibility permissions. This test alternates new processes for `--version` and the native readiness commands. System disk and framework caches remain warm. A readiness command performs different checks in each program. The timing covers spawning the CLI through its exit. The script aborts if the initial state changes.

```sh
python3 scripts/bench_startup.py .build/release/divetap .build/bench/skydive-mac-cli \
  --output local-results/startup.bench.jsonl
```

For three-way comparisons include `--baseline PATH` to an older DiveTap binary. The test cycles all permutations equally. Use `--composer closed` only when the text composer is already closed.

## Optional live comparison

**Live tests use the real screen, pointer and account allowance.** Get explicit authorization for the entire batch and for quitting Skydive. Hide private material and stay present. The board background is cosmetic. Voice may start briefly. A task may continue after a CLI exits. Stop in Skydive or press Esc twice within a second. Never run this in CI.

The default command prints a plan without launching apps. Each pair uses the same failure row and fresh hidden six-digit codes. The seed is fixed for repeatability. Each state has equal numbers of first and second turns for each CLI. A full plan has 16 slots. Start with a smaller range using `--first` and `--last`.

| State | Setup outside the clock |
| --- | --- |
| warm | The running app has an open, empty composer. Keyboard focus can vary. |
| closed | The app is running and its composer is closed. The CLI must reopen it. |
| cold | The app is stopped. The signed-in ChatGPT host stays open with its sidebar visible. |

`--allow-quit` permits the helper to ask one signed, idle Skydive instance with an empty, visible editor to quit normally. It never force-quits or closes ChatGPT. `--launch` opts DiveTap into sidebar launch on cold slots. Omit this option when evaluating an earlier release without launch support. The comparison CLI uses its own launch behavior on cold slots. Both CLIs use title replies. The comparator uses `--keep-open` and no package wrapper. Each request has the same task text and a 35-second reply wait. Neither bridge is permitted a second submission.

```sh
python3 scripts/benchmark.py --live --allow-quit --launch --stay \
  --output local-results/phase.bench.jsonl
```

Use `--stay` with DiveTap 0.3 or later so window return cannot affect a paired run started in Codex Desktop. Omit that flag with earlier binaries.

On a failure the harness stops. Inspect the outcome before proceeding. When a cold trial fails, the app may stay closed. Restore the requested next state manually if necessary. To continue with an independent, unused slot, set `--first` and `--last` and keep the same output file. A reservation is written before spawning a child. If a trial has no outcome, leave it unresolved. The summarizer rejects incomplete phases.

```sh
python3 scripts/bench_report.py local-results/phase.bench.jsonl \
  --csv local-results/phase.bench.csv
```

### Read the output

- Success requires a new matching title reply, a successful exit, one click on the failed row, and the exact random answer. Failures before submission count. The fixture stays open briefly after exit to catch duplicate clicks.
- `total_ms` is elapsed time from process start through exit, including launch and any cleanup. `click_ms` is the first click observed by the board client. `dispatch_ms` is a DiveTap-only internal diagnostic described in [usage](usage.md).
- For `record_ms` and `done_ms`, a local read-only observer samples new typed rows containing the test prompt every 15 ms. It reads no title or answer. These times can be absent if the store was unavailable or the CLI won the race. They measure what the observer saw, including app delays. They do not identify the instant Return was posted.
- Compare paired medians on trials where both succeeded. Also show all denominators and failures, including cases with no valid speed comparison. A short run on one machine cannot establish overall reliability or a universal speed ranking.

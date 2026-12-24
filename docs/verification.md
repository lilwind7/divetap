# Verification

[Quick start](../README.md) · [Run a check](../CONTRIBUTING.md) · [简体中文](../README.zh-CN.md)

## One live Codex run with the original build

On December 18, 2026 we exercised a native Swift build on Apple silicon with macOS 26.6.2, Codex CLI 0.162.1 and Skydive 26.1216.1002597. The composer was already open and empty.

The [test client](../scripts/check_codex.py) started an ephemeral Codex app-server thread and called the registered MCP tools directly. This tests Codex transport and the actual desktop round trip. It excludes model reasoning, setup, app-server startup and natural-language tool selection.

1. A separate local app randomized one failed build check and a six-digit code. The code stayed hidden until the correct button was clicked.
2. The client called `divetap_run` with a short task and a separate context field. The local verifier knew the expected label. The Skydive prompt contained no expected code.
3. The client called `divetap_result` in the same thread with the returned ticket ID. It checked the new static label, compared the returned digits to the window’s independent event and required exactly one click on the right row.

```json
{"first_status":"pending","dispatch_ms":534}
{"status":"verified","verified":true,"check":"new_static_label","wait_ms":6552,"clicks":1,"right_button":true,"same_id":true,"code_matches":true}
```

The sum of the two instrumented calls was **7.086 seconds**. A separate CLI live demo verified one click and an exact random code in **10.54 seconds**. The [cart walkthrough](usage.md#in-codex) is a separate simulation. These observations do not establish a median, a reliability rate or a speedup over another tool.

## What failed along the way

Two earlier preflight attempts stopped before sending a task. One did not find the composer within three seconds after opening it. The other could not identify a test app launched from the shell because macOS supplied no launch date.

We extended the bounded cold-open check and now use the kernel process start time for independent checks. The process fix passed an isolated AppKit test and the live Codex run above. That original run used an already open composer. The [paired benchmark](benchmark.md) covers both a closed composer and a stopped app.

Later offline changes tightened duplicate scoping, cancellation, key-based recovery and reply binding. Older versions allowed recovery from another client. Starting with 0.9, recovery requires the original thread or fallback scope.

## Reproduce it

From a checkout with Codex CLI installed, use `make codex-check` to register the binary under a temporary Codex home, inspect the four tools and run the simulation. This leaves your usual configuration alone. Some Codex versions attempt background connections from that temporary unauthenticated home. The test starts no model turn.

A live test uses the visible desktop and allowance. Finish Skydive onboarding, leave the composer empty, hide private windows and watch the test. Run once.

```sh
make build
python3 scripts/check_codex.py --live
```

If the outcome is uncertain, inspect Skydive before another attempt. Click Stop or press Esc twice to interrupt it. The client prints status and timing without the random answer, receipt ID or profile path.

## Check restart and disconnection

Use `make reconnect-check` for a local two-thread check. It runs real temporary Codex app servers, a synthetic desktop and a private test ledger. The script resumes both threads in reverse order, refuses cross-thread access and exits the test MCP process after committing a step but before replying. A separate counter checks for duplicate submissions. The temporary Codex home contains only generated test threads. No model turn or Skydive task is requested.

To include a trusted 0.8.0 checkout from local Git history, build the fixture against the old sources and pass it to the same test.

```sh
make .build/reconnect-fixture
mkdir -p .build/legacy-check
git archive v0.8.0 Sources/DiveTap | tar -x -C .build/legacy-check
xcrun swiftc -parse-as-library -swift-version 5 -D LEGACY_RECEIPT \
  $(find .build/legacy-check/Sources/DiveTap -name '*.swift' ! -name main.swift) \
  scripts/reconnect_fixture.swift -o .build/legacy-check/seed
python3 -B scripts/check_reconnect.py --legacy .build/legacy-check/seed
```

For a live check, build `make .build/browser-fixture` and start `python3 -B scripts/check_reconnect.py --live` in Codex Desktop. It spends **two real Skydive observations** on one disposable Chrome tab. Hide private material first. The harness stops its own app server between calls, switches away from the target, verifies that the second thread cannot get the first reply and checks the original tab after recovery.

## Check consecutive window returns

With Codex Desktop in front, `make focus-check` exercises returns from a disposable test board to Codex and from Codex to the original board without sending a Skydive task. It also checks a mismatched window and a changed work process.

For an optional end-to-end check, use `python3 scripts/check_codex.py --live-roundtrip` from Codex Desktop after building. This uses your screen and allowance for **two real Skydive tasks**. Keep private windows hidden. The same temporary thread first opens the failed row and verifies the code. After returning to Codex, it brings the board back for a read-only follow-up. The client checks the foreground application independently before requesting the asynchronous result and rejects another click. Keep the output local.

For reproducible comparisons use the [benchmark instructions](benchmark.md). Keep the same hardware, Skydive version, app state and task distribution. Separate cold and warm starts, include preflight failures and report correctness and duplicate actions. Do not make a speed claim from one result.

## Compare multi-step handoffs

Run `python3 -B scripts/check_context.py .build/release/divetap` against each CLI to compare English and Chinese follow-ups offline. This is a regression set used during development. It does not estimate performance on unfamiliar requests.

Run `make .build/browser-fixture` and then `python3 -B scripts/check_handoffs.py build` to preview the steps. The cases are `build` (find the failed build and open its log), `orders` (change tenants while preserving the order ID) and `preview` (detect a mismatch with the reference revision).

Adding `--live` authorizes **two real desktop tasks per case** and consumes Skydive allowance. Start in Codex Desktop, hide private material and keep the desktop available. To test v0.4.0, first save a trusted copy of that version's `.build/browser-fixture` and pass its path via `--baseline`. Alternate the order between cases. Keep timing and outcomes local.

Each case runs through an ephemeral Codex app-server thread and MCP on an isolated Chrome profile. The script fixes the wording and validates the first reply before using it in the second request. This tests the bridge and Skydive. Evaluating how a model writes tasks from a conversation requires separate testing. The server checks clicks and returned digits independently of the optional answer comparison. The preview case expects a discrepancy. Durations cover the tool round trip and any pending wait, excluding client and browser setup.

## Check browser reuse

After building the fixture, run `python3 -B scripts/check_navigation.py` with existing Chrome Automation permission. The local test page switches from a list to a detail view and back between selection and the final preflight check. The test checks that a receipt follows the original tab, its old URL stops matching and the tab can still be selected after switching windows. No Skydive task is sent.

Adding `--live` runs **three real Skydive actions** in a temporary Codex thread. Start in Codex Desktop and hide private windows. The script passes the previous result's `browser_from` on each follow-up, selects a different window between steps and checks the page, random codes, browser layout and return to Codex. Keep results local.

Run `make browser-check` with Google Chrome in `/Applications`. The test uses an isolated temporary profile, two windows and four loopback pages. It exercises the Accessibility fallback, missing targets and changed selections. With existing Chrome Automation access it injects one read timeout, locates a background tab by URL and verifies that a subsequent tab switch invalidates the selection. The browser lookup is pinned to the test child. This check sends no Skydive tasks.

For an optional end-to-end check, run `python3 -B scripts/check_browser.py --live` from Codex Desktop after building the fixture. This spends allowance on **two real observations** and exposes the desktop to Skydive. Hide sensitive windows first. A temporary Codex thread reads separate random values on the same page. The script checks the answers, return to Codex, window and tab counts and HTTP requests. The fixture uses the production MCP server with browser lookup restricted to the temporary Chrome process. Keep results local.

## Check redirects and new tabs

Run `make .build/browser-fixture` and `python3 -B scripts/check_transitions.py` with Chrome Automation available. Two random loopback origins simulate a portal and a terminal. The suite covers a login redirect, delayed blank tab, popup, two competing tabs, an unexpected site and an initially unknown destination with a random session fragment. The last case checks unique and ambiguous title matches, rejects an incorrect site and reselects the exact tab using confirmation after arrival. It checks native window and tab counts, HTTP loads and the selected destination after returning focus. Only the disposable non-live profile allows scripted popups.

Adding `--live` sends **four real Skydive tasks** and exposes the desktop. Start in Codex Desktop with private material hidden. Use `--flow redirect` or `--flow new` for just two tasks. The second step uses the first receipt, checks a fresh status code and verifies one server-side action. Keep results local.

## Refreshing active clients

Run `make refresh-check` with a Codex CLI that supports a local Unix app server. A temporary Codex home hosts two ephemeral threads and a synthetic MCP server. The test changes the tool schema and response while a call is outstanding, checks both original threads and confirms a repeat install skips the refresh. The second exercise compiles an alternate local build, changes the executable behind two independent stdio sessions, checks both versions, then switches back. It also checks an invalid marker and a batch of eight requests. No model turn or Skydive task is submitted.

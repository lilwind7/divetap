# Using DiveTap

[Quick start](../README.md#quick-start) · [简体中文](usage.zh-CN.md) · [Design](design.md) · [Privacy](../SECURITY.md)

## In Codex

Use `$divetap` or mention Skydive in your request. Tell Codex what to do **after** the UI step.

> Use `$divetap` to check the cart in my local preview. Two bags of coffee cost ¥99, but the cart still charges shipping. Fix the bug and retest in the same Chrome tab. Only change quantities. Don’t place an order.

[![Simulated cart. Codex fixes the threshold and Skydive retests the same tab. The total drops from ¥107 to ¥99.](flow.svg)](https://lilwind7.github.io/skydive-mcp/#demo)

The [interactive demo](https://lilwind7.github.io/skydive-mcp/#demo) uses sample data. To try this workflow on your Mac, open your own test page. Skydive checks the visible UI. Codex inspects the code, makes the change and asks Skydive to check again.

The skill puts relevant facts in `context`. A short task is easier to verify. Do not paste a conversation transcript. If the target window could contain private data, prepare a separate test case first.

| MCP tool | Purpose |
| --- | --- |
| `divetap_doctor` | Check the running app, signature, Accessibility access, event access, supported controls and local store. No task. |
| `divetap_run` | Send one authorized goal. Returns a ticket, a reply when available and the status of any independent check. |
| `divetap_result` | Read a ticket by `id` or `key`. Can wait up to 45 seconds. Never submits a task. |
| `divetap_demo` | Simulate recovery offline. Only `{"live":true}` requests the isolated Lab exercise on the real desktop. |

### Look up several facts in one call

Use `mode: "inspect"` (CLI `--inspect`) for questions that require navigation. Provide the goal and scope. Skydive chooses how to find the views, compare them and return the results. No tab title, address or preliminary browser call is needed.

```json
{
  "mode": "inspect",
  "focus_app": "com.google.Chrome",
  "task": "In the existing release dashboard, compare the payments service build versions and health in staging and production. Report both environments together. Do not deploy."
}
```

Inspection skips the native tab picker. A required tab or receipt cannot be silently dropped. Use the strict selection options below with `observe` or `act` when the exact tab matters.

### Following each step

In Codex Desktop, each fresh `divetap_run` can make its own trip out and back. Each step remembers the foreground window before switching apps. Start in Codex and you return there. Start in another app and you return to that window. The reply always goes to the calling chat. An agent can use the same `focus_app` with a **new key** for the next step. For example, after a code change it could send the following request.

```json
{
  "task": "In Example Preview, read the first failing check. Do not click.",
  "focus_app": "org.example.Preview",
  "key": "layout-after-fix-83b5"
}
```

- `focus_app` (CLI `--focus-app ID`) brings an already running app to the front before sending. Use a known bundle ID. When set, a missing, hidden or ambiguous app prevents dispatch. Browser selection is described below. This option cannot restrict Skydive's access.
- Omit `return_to_codex` for automatic return in MCP and in CLI calls from Codex Desktop. The legacy option name now refers to the starting window. Use `false` (CLI `--stay`) to leave the work page in view for that step, or `true` (`--return-to-codex`) to request a return from another client. DiveTap never launches Codex. Neither option is included in the Skydive prompt.
- The return waits for a matching completed reply and any local label check. It also works for a question or blocker. An open MCP server watches a pending step for up to two minutes while idle. A CLI that exited after `--wait 0` leaves completion to the next `result` call. Keep the normal result check to get the answer in either case.
- `focus` is optional. `pending` means the return is armed. `restored` or `already_front` records what happened on completion. Reading that receipt again cannot repeat the switch. A switch does not prove the task succeeded. Always check `status` and `verified`.
- A changed, hidden or minimized starting window, a different foreground app when the work process is known, cancellation, an uncertain outcome, a newer task or an expired receipt can suppress the return. With existing Chrome Automation access, DiveTap can reselect the original Chrome tab when the known work tab is still active. A manual switch to a third tab wins. It never navigates back through history. Other apps support window return only.

### Reusing browser tabs

Ask for the page you want, for example “Check the build status in the Chrome tab I already have open. After the fix, check that same tab again.” Give each new check a fresh key.

```json
{
  "task": "Read the first failing check in the selected preview.",
  "focus_app": "com.google.Chrome",
  "browser_url": "http://localhost:3000/preview",
  "key": "build-after-fix"
}
```

- **Continue in Chrome.** When a successful result includes `browser_from`, pass that value as `browser_from` (CLI `--browser-from ID`) on the next step in that tab. Omit the URL and title selectors. Name the expected page and action, even when following a receipt. The browser process, tab ID, scheme, host and port must still match. Ordinary same-tab steps tolerate same-origin navigation. The first follow-up after a site change or new tab also checks the entire landing URL. Explicit URL and title selectors stay exact. For up to 24 hours a reference follows the original Codex thread across MCP restarts when the host supplies its thread ID. Other clients without a thread ID use the current connection. CLI receipts remain in the CLI scope. It requires existing Chrome Automation permission. A missing tab, changed origin or stale reference stops the step. Resolve the current page with an exact selector before continuing. Never open a replacement to recover from a failed lookup.
- **Redirect or new tab.** Separate the opening click from later actions. With `mode: "act"` and one explicit Chrome selector, pass `browser_destination_origin` (CLI `--browser-destination-origin`) only when trusted context identifies the destination. For example, use `https://terminal.example.org` for a terminal whose session path is generated on arrival. Ask for one click and a visible identity check. Verify the account and environment before taking another action.
- **Unknown destination.** Ask for one click and a visible identity check. Stop on arrival. On the next step, pass `browser_candidate` as `browser_from` with `browser_confirm_origin` (CLI `--browser-confirm-origin`) from a trusted source independent of the page. For example, supply `https://terminal.example.org` after confirming the site and instance. DiveTap compares the entire captured address locally. Never paste a session URL. An independently known nonsecret `browser_confirm_url` is also accepted. Without evidence, stop and ask for the intended site. Never replay the navigation.
- **In-site search.** If the site opens its own result tab, keep it. A Chrome window action can return a candidate when the only change is one new foreground tab. Confirm the trusted site before continuing. A switch to a pre-existing tab cannot establish this handoff.
- **Missing address.** For an observation, `browser_title_contains` (CLI `--browser-title-contains`) accepts 3–128 characters. It matches all space-separated title terms literally in any order, ignoring case, across eligible Chrome tabs. Chrome Automation must already be available. A unique match is required even when one candidate is active. Verify the page identity in the observation before using its receipt to act.
- **Unknown title.** Observe a unique Chrome tab with `browser_resource_type` and `browser_resource_id` (CLI `--browser-resource-type` and `--browser-resource-id`). For example, `projects` and `483` match adjacent, literal path segments in `/projects/483/detail`. Verify the visible record and account before acting.
- **Several matching tabs.** For an observation with `browser_title_contains`, add a known nonsecret record ID using `browser_resource_id` (CLI `--browser-resource-id`). Only an entire path segment qualifies. For instance, `483` selects `/env/483/detail` but cannot match `/env/4832` or `?id=483`. The selector stays local. Confirm the environment and instance before acting.
- **Known open page.** Use `browser_url` or `browser_title` (CLI `--browser-url` or `--browser-title`). Supply just one. It must match an existing tab. A URL must use HTTP or HTTPS without credentials. Scheme and host case, default ports and an empty root path are normalized. Path, query and fragment still matter. Titles match exactly. The selected tab wins a tie. Otherwise an ambiguous or missing selector stops the handoff. Use `browser_tab_ambiguous` or `browser_tab_not_found` to resolve the target before trying again.
- **Ordinary visit.** Name the running browser with `focus_app` or set `reuse_browser: true` (`--reuse-browser`) for the default browser. DiveTap also recognizes common Chrome, Safari and browser requests. Put one destination URL in `task` with `mode: "act"` for authorized navigation. DiveTap looks for an open match first. When only a window matches, it asks Skydive to check existing tabs and use at most one new tab there if necessary. For a read-only check with a recognized URL, an existing match is required.
- **Separate window or tab.** Only when the user asks, set `reuse_browser: false` (`--no-browser-reuse`), omit the selectors and describe the desired new window or tab in the task.

`browser: "tab_reused"` means the bridge selected and rechecked a matching tab before dispatch. `window_reused` means it brought forward an existing window. The picker never navigates, closes a tab, or opens a window. Skydive can still operate the desktop after dispatch. The `browser` field describes the starting state. After a successful Chrome step, `browser_transition` describes the landing. Only `browser_from` authorizes a direct follow-up in the same thread or fallback scope.

Chrome can match background tab URLs in normal, non-minimized windows when macOS already allows Automation. Otherwise DiveTap uses Accessibility to check the selected page in each eligible window and native tab titles when exposed. Other recognized browsers use this fallback. If an inactive tab cannot be matched, select it manually or try its exact title. Do not put secrets in selectors. A preview prints the planned instructions without inspecting your browser.

Browser errors with `sent: false` occur before dispatch. There is no new Skydive receipt to poll. The browser may already have switched tabs. DiveTap briefly waits for Chrome to settle. Per selection it allows one timeout retry and one fresh lookup for a lost Chrome reference, including during the final check. It never retries a write or a Skydive task.

| Code | What to check |
| --- | --- |
| `browser_read_timeout` or `browser_read_failed` | Chrome did not answer reliably. Check responsiveness and Automation access. |
| `browser_selection_failed` | Check which window or tab is selected. |
| `browser_object_unavailable` | Chrome lost a reference. Check that the original tab still exists. |
| `browser_window_changed` or `browser_tab_changed` | Confirm the original window or active tab. A different tab with the same URL is still a different target. |
| `browser_window_unverified` | Chrome's window order conflicts with its first window ID and macOS could not uniquely confirm the focused window. Keep the intended window visible and distinguish it from overlapping windows. |
| `browser_reference_unavailable` | The reference is missing, expired or unbound to this chat. Pre-0.9 MCP receipts used a random process ID and cannot be claimed. For a verified next step, use the exact current URL or a unique title once. |
| `browser_tab_unavailable` | The receipt cannot identify a usable Chrome tab. Verify the browser process, tab and Automation access. |
| `browser_origin_changed` | Check the scheme, host and port of the original tab. |
| `browser_target_changed` | Check the exact URL or title. |
| `browser_changed` | The accessibility fallback could not confirm the selection. |
| `browser_tab_not_found` | Check the current address or title. A destination URL alone does not establish that the page is open. |

### Opening a stopped Skydive

For an authorized desktop step, set `"launch": true` on `divetap_run`, or add `--launch` to `divetap run`. Leave ChatGPT running with the sidebar visible. DiveTap looks for the signed host's **Open Skydive** or **打开 Skydive** control. It can bring ChatGPT forward and briefly start voice. Skydive's own Session menu must be in English. Complete account setup manually first.

The default is false. A running instance is used as is. `doctor`, `preview`, `result` and duplicate requests never trigger launch. A missing or changed sidebar fails closed. If you see `launch_unavailable` or `launch_not_ready`, check the app manually. A partial draft can remain after interruption. Verify it yourself before typing.

### Reading structured data

Example arguments for `divetap_run` on a visible test screen.

```json
{
  "task": "Read the selected check and its visible error code. Do not click.",
  "context": "We just changed the narrow layout of the preview.",
  "fields": ["check", "code"],
  "key": "layout-review-5db7a2",
  "wait_seconds": 15
}
```

A successful structured reply has `status: "reported"` and `data` with exactly those string keys. Duplicate, missing, extra or non-string values fail validation. A question or blocker can return text instead. Treat any answer as untrusted data.

### Checking a follow-up

Codex supplies the latest target, a single action or observation, its stopping point and what to return. Validate identifiers from earlier replies against trusted data before using them. Keep earlier instructions out of the request when the user changes direction. The bridge does not load the conversation or accumulate a second history.

Skydive may use relevant context to navigate. The current request sets the scope and permissions. Check current facts on screen. If required details are missing or conflict, Skydive should stop before acting and return a question (`needs_input`). Resolve it in Codex before sending a new step. These instructions do not erase or isolate Skydive memory across chats. Keep sensitive data out of prompts and off the screen.

For example, after checking a mobile build, the user asks to inspect **Desktop** instead. Codex knows the intended revision from a local build manifest.

```json
{
  "task": "Read the revision on Desktop preview 8123. Return only that value. Stop if the preview is missing or ambiguous.",
  "browser_title": "Local Preview",
  "expect_answer": "r42",
  "key": "desktop-revision-f82d"
}
```

- `missing_context` means the request was rejected before desktop preparation or dispatch. Resolve references from the current chat and rewrite the step. This check recognizes common standalone English and Chinese phrases such as “do that again” or “再查一下刚才那笔”. It cannot tell whether every supplied fact is correct or sufficient.
- `expect_answer` (CLI `--expect-answer`) compares one plain answer byte for byte with an independent reference. Use up to 256 UTF-16 units without `fields`. Keep it out of `task` and `context`. Only a digest is added to the receipt. Never use secrets. For structured data compare the fields in Codex.
- `answer_match: true` alone leaves the status at `reported`. A mismatch returns `unverified` with the actual answer. Inspect the running app and the reference before proceeding. A stale manifest can disagree with a correct observation. Changing the expectation on an otherwise duplicate request returns `check_conflict`. Recover the original receipt and avoid repeating the action.
- With a static label check, `label_match` reports its independent result. Both checks must pass for `verified` when both are requested. Check the artifact or event log separately if the exact action matters.

### Changing the UI and checking it

Use an already open, disposable app. Here the caller knows the new label expected in a local fixture.

```json
{
  "task": "Only in Example Preview, switch to the mobile tab. Stop after the change.",
  "mode": "act",
  "check_app": "org.example.Preview",
  "check_text": "Mobile preview active",
  "key": "preview-qa-c326f0",
  "wait_seconds": 0
}
```

Replace the example bundle ID and label with a real running target and a distinct static label. The target must expose an accessible window with readable static text. The verifier looks for an exact label or heading that was absent before the action. It skips editable and secure fields and refuses large or incomplete baselines. It checks the same process and records the first outcome. Finish the check within two minutes of submission. Keep the expectation out of your task and context. The app ID selects the verification target only.

A zero-second wait returns after dispatch and an initial lookup. If the request is still pending, call `divetap_result` with the same receipt. If the original call disconnected before returning its ID, look up the original key.

```json
{"key":"preview-qa-c326f0","wait_seconds":20}
```

### Options and limits

- `task` is required. `context` is optional. Together they may use 700 UTF-16 units on one line, excluding surrounding whitespace and control characters.
- `mode` defaults to `observe`, which asks Skydive to look only. Use `inspect` for read-only navigation or `act` for authorized changes. These are instructions, not OS-level restrictions.
- `fields` accepts 1–8 unique keys. Use 1–24 ASCII letters, digits or underscores per key and start with a letter. Omit it for a short text answer.
- `check_app` and `check_text` go together in `act` mode. The expected label can use up to 256 UTF-16 units.
- Omit `wait_seconds` for ordinary work. Runs and MCP receipt checks wait up to 40 seconds and return early on completion. Explicit waits of 0 to 45 seconds are honored. CLI receipt checks default to 0. UI preparation takes additional time.
- `sent: false` means this attempt created no new task to poll. If a previous attempt has an uncertain outcome, keep its original receipt.
- Choose a fresh, hard-to-guess `key` for each intentional step. Use up to 80 ASCII letters, digits, underscores, hyphens or dots. A leading dot is invalid. Within 24 hours the same key and input return the prior ticket. Different input with the same key is rejected. Both key and ID recovery require the original thread or fallback scope. A key already reserved outside that scope returns `key_unavailable` without sending a task. Resume the original thread to check an interrupted step. Do not change its key to retry.
- Without a key, identical inputs reuse the previous ticket for 90 seconds in that same Codex thread, fallback connection or CLI scope (thread, session or parent process). Use an explicit key for recovery after a restart. Use a fresh key for an intentional new observation after the screen changes.
- A wait never restarts the task. Cancellation stops the bridge’s wait. To stop desktop activity, use Skydive’s Stop control or press Esc twice within a second.

### Reading the outcome

| Status | Meaning and next step |
| --- | --- |
| `pending` | The task may be running. Wait by ID or key. The first Skydive record can take up to 45 seconds before DiveTap reports it missing. |
| `reported` | A complete reply matched. Verify consequential work in Codex. |
| `verified` | The named local check passed. The live lab additionally checks one specific click and the exact code. |
| `unverified` | The reply arrived but independent proof failed or was too late. Inspect the target. |
| `needs_input` / `blocked` | Review the question or reason. Resolve it before requesting any further action. |
| `unconfirmed` | No reliable answer. Follow `next`. Stop polling when the task has failed or the store has changed. Never resubmit to recover an answer. |
| `error` | Check the error code and setup. A receipt lookup error gives no assurance about an earlier action. |
| `simulated` | Local fixture only. It proves no desktop outcome. |

`receipt: "matched"` identifies the native task. `awaiting_record` means it has not been observed yet. `elapsed_ms` measures the runner's work, excluding client setup, opening Skydive and opening the local store. A new submission also reports `dispatch_ms`, the time within that runner through posting Return. `reused: true` means a prior ticket was selected. Use an external clock to measure startup and the full round trip.

## Command line

The examples below assume `~/.local/bin` is on PATH. The installer does not edit your shell profile. The first three commands never dispatch work.

```sh
divetap doctor
divetap demo
divetap preview --context 'Local test build' 'Read the selected label.'
```

After preparing your screen, run one appropriate example. The JSON form uses stdin to keep task text out of the process argument list.

```sh
divetap run --json <<'JSON'
{"task":"Read the visible first row.","fields":["name","status"],"key":"row-9b3a7f","wait_seconds":0}
JSON
divetap result --key row-9b3a7f --wait 20
```

```sh
divetap run --act --app org.example.Preview --expect 'Mobile preview active' \
  --key preview-qa-c326f0 'Only in Example Preview, switch to the mobile tab.'
```

Use `divetap run -` to read a single task line from stdin. `divetap result ID` fetches a receipt. CLI exit code 0 includes pending and reported calls, 1 indicates an error, and 2 indicates an unready doctor, an uncertain or failed check, or an input requirement. Always examine the JSON status.

## Setup and troubleshooting

The [installer](../scripts/setup.sh) builds a Swift CLI, installs the [Codex skill](../skills/divetap/SKILL.md) and registers a local MCP server. No separate API key is required. In a new chat, ask Codex to run `divetap_doctor` and then `divetap_demo` with `live=false`. This checks recovery without spending Skydive allowance. Check the version with `divetap_doctor` in the original chat.

**First live check** Live tasks use your desktop and allowance. Hide private windows and stay present. Opening the composer may briefly enable voice. Ask Codex to run the live demo once, limiting interaction to the DiveTap Lab window, or run `~/.local/bin/divetap demo --live`. This separate [verification exercise](verification.md) checks one click on a randomized failed build check and an exact answer.

**Remove DiveTap** Run `make uninstall` from the checkout to remove the MCP registration, skill and CLI link. The installer preserves locally edited skills.

The installer uses `$CODEX_HOME/skills/divetap` (default `~/.codex/skills/divetap`) for the skill and executable. It registers that executable by absolute path. Codex can normalize existing TOML defaults when adding or removing a server. Review changes if your configuration is version-controlled. The installer leaves unrelated server names in place. Re-run `make install` from a reviewed update to upgrade.

**Updating open chats** The installer asks the running local Codex app server to refresh loaded chats when the executable changes. It updates only the DiveTap registration's `DIVETAP_INSTALL_SHA256` marker. Codex may also apply other pending MCP configuration edits. Use `DIVETAP_SKIP_REFRESH=1 make install` to skip this request.

A queued refresh does not guarantee an immediate switchover in every client. An active call can finish on the old build. Keep its receipt and check the version with `divetap_doctor` in the next turn. The current turn may retain earlier tool definitions or skill instructions. Run `make reload` from this checkout to retry without reinstalling. For independent stdio connections, load 0.11.1 or newer once. Older running clients need a one-time reconnect. Future compatible builds can take over the existing connection between requests without a shared server. Clients that cache tool definitions may still need to refresh them. Without a Codex thread ID a replacement starts a new receipt scope. Never replay a task to test a refresh.

**Missing tools** Check `codex mcp get divetap`, start a fresh chat and run the doctor from that chat. Existing conversations can use the CLI. A sandboxed CLI may not see the actual desktop. Follow the host's normal approval flow.

**Not ready** Open Skydive from ChatGPT, complete onboarding and try a typed request. Keep one instance running, with voice off and the English text composer empty. Check the actual host’s Accessibility permission. The doctor cannot check remaining allowance, account eligibility or connectivity.

**Desktop unavailable** `screen_locked` and `desktop_unavailable` prevent new submissions. Unlock the Mac or resume its active session. Existing receipts remain queryable. An unreadable editor returns `editor_unavailable`. Only confirmed unsent text returns `existing_draft`.

**Draft or focus error** Check the composer yourself. A partial draft may remain. Do not press Return on text you have not reviewed. Avoid moving the mouse during a task.

**Unsupported store or UI** The tested schema is version 4 with one active profile. Preserve your data. Do not delete profiles or bypass signature checks. File a sanitized compatibility report with the app versions and error code.

**Using another MCP client** Build with `make build` and start the absolute path to `.build/release/divetap` with the single argument `mcp` over stdio. No network endpoint is needed.

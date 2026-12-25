# Design and prior work

[English](../README.md) · [简体中文](../README.zh-CN.md) · [Protocol](usage.md)

The unit of work is one authorized outcome. A read-only lookup can cover multiple views without a tab selector or an intermediate receipt per click. Suppose a user is debugging a layout regression. Codex knows the current branch, the preview and the previous fix. It can ask Skydive for the one missing observation, then use the answer to inspect the right source files and run tests. The [skill](../skills/divetap/SKILL.md) teaches this division of work. The executable has no chat-history reader.

## Where the ideas came from

We reviewed these projects on December 18, 2026. The table covers the approaches documented by their maintainers. It is not a head-to-head performance test.

| Project | Approach | DiveTap decision |
| --- | --- | --- |
| [skydive-mac-cli](https://github.com/PallavAg/skydive-mac-cli/blob/77c9baef50f7a3031497bd788f88c7f0a02738ff/docs/title-replies.md) | A marked task title can carry the answer without an extra reply window. | Use this fast path only. If matching is uncertain, stop and retain the ticket. |
| [skydive-cli](https://github.com/wangyuxinwhy/skydive-cli) | Follow the native task lifecycle through SQLite. | Bind the result to one store, typed request, task ID and submission. Avoid the newest-row heuristic. |
| [Skydive Bridge for Codex](https://github.com/1510207073/skydive-bridge) | Validate a visible result with Accessibility and a live test fixture. | Withhold the expected label from Skydive. Pair label discovery with a separate click log and a hidden answer in the lab. |
| [Skydive Tandem](https://github.com/junhyeongkim2/skydive-tandem) | Job tracking, multiple clients, target checks and optional HTTP. | Keep the process local to the client and share a small disk ledger across calls. |
| [Skydive MCP](https://github.com/nullarch/skydive-mcp) and [Skydive Handoff](https://github.com/zhouzichun0315/skydive-handoff) | Visible report controls for structured feedback. | Return short machine-readable values through MCP. The everyday path requires no additional clicks on a reporting panel. |
| [Skydive CLI by Wangnov](https://github.com/Wangnov/skydive-cli) | Read visual annotations via OCR or return a window image. | The bridge takes no screenshots. When the user needs a visual judgment, Skydive must express the observation in a reply. |
| [Skydive Skill](https://github.com/Envious-Labs-LLC/skydive-skill) | Route a report back through a visible agent chat. | Keep output in a tool result so it cannot enter the conversation as a new user message. |

See [MIT notices](../THIRD_PARTY_NOTICES.md). Skydive, ChatGPT and Codex are separate products.

## One trip through the bridge

1. Codex supplies a short `task`, optional `context` and optional return fields to the local stdio server. The CLI uses the same Swift runner.
2. A private advisory lock serializes DiveTap calls on this Mac. Each tool call reads the host's `_meta.threadId` outside the tool arguments. A canonical UUID with a versioned prefix identifies the thread independently of the executable version. Only its digest reaches the ledger. Missing metadata gets a random connection scope. Invalid IDs stop the call. Lookup by ID or key, implicit reuse and browser continuation require matching ownership before collection or focus return. Keys stay reserved globally for 24 hours to prevent replay from another thread.
3. Only a new request with `launch: true` can open a stopped Skydive. DiveTap verifies the running ChatGPT host and checks for a unique enabled button in its sidebar. It sends no text to that host. The bridge verifies one supported local store. With an independent label check, it captures the running target’s bundle, PID and kernel start timestamp. The expected static label must be absent.
4. The adapter checks the live Skydive process against its signed bundle identifier and Apple developer team, then inspects the Session menu. A draft, active voice session or busy UI stops submission. It uses a short typing probe and targeted text entry, then compares the entire editor value and focus.
5. The bridge saves a ticket before posting Return to that PID. The prompt carries a fresh marker. The ticket contains a digest of the exact prompt. A failure near Return is ambiguous, so the code never sends a second Return to obtain a reply.
6. A write notification on SQLite’s write-ahead log can wake the reader early. A bounded poll covers missed events. Each check opens a short read transaction. Only a newer typed task with the right marker, exact request digest and consistent submission can match. Ambiguity, a changed profile or a different database fails the check. The title must be complete, marked and in the requested format.
7. A matching reply can report a value, ask a question or explain a blocker. The optional static-label check runs independently on the same target process. The first recorded check outcome is retained even if the window changes later.
8. Before any launch or work-app activation, the bridge records the foreground process generation and window number. It checks the Codex signature for Codex windows. When Chrome Automation is available, it can also restore the original tab by native ID after checking that the active tab is still the work target. A matching completed reply consumes that target under the receipt lock before attempting a switch. The same path handles direct replies, result reads and pending steps in the idle stdio server. Each fresh step can return once.

## Trade-offs

[Chrome continuation](../Sources/DiveTap/ChromeJourney.swift) compares the final page with the pre-dispatch state. A successful recent receipt must still be the latest task before and after sampling. Two matching reads of a loaded HTTP(S) page precede focus return. A pending action retains a digest of sorted normal tab IDs. Removing the one new foreground ID must reproduce that digest. An existing unrelated tab, a missing source or multiple changes cannot qualify.

A Chrome window action can suggest a single new foreground result tab, even without an initial tab selector. This path always requires independent confirmation and cannot transfer to an existing background tab.

For a selected tab, only an action can cross origins or transfer to a new tab. A trusted destination origin enables automatic continuation. Otherwise the client receives a candidate and must independently confirm its origin or exact URL. Origin confirmation never replaces the local digest of the full landing URL. The first continuation checks the landing address, native tab ID and process generation through dispatch. Subsequent same-tab transitions retain same-origin flexibility. Receipt replay uses the saved decision. Changing only a destination check cannot resend the navigation.

Title discovery can narrow matches by an independently known record ID. When the title is unknown, resource type and ID can instead match two adjacent path segments. Selection requires a unique eligible tab, even if a matching tab is already active. DiveTap checks the native ID and address from the scan, then rechecks the full address and, for title searches, the exact title at preflight. The observation verifies visible identity before the next step.
Chrome's first scriptable window can report an index above one. DiveTap compares the first window ID with the selected ID before raising a window and during preflight. On an index conflict, the focused standard window must uniquely match the selected window's bounds. Coordinates stay in memory. A different window ID always vetoes dispatch.

- The Accessibility window must match a unique normal WindowServer window by bounds. Matching uses no chat titles or transcript. A work app named by `focus_app` is raised only for a new dispatch. When a work process is known, the return accepts that process or signed Skydive in front. An idle timer alone cannot distinguish desktop automation from manual input.
- The bridge requires a configured Skydive account. Optional launch relies on the existing signed ChatGPT app, a visible sidebar and a recognized English or Simplified Chinese button. It does not sign in, start voice deliberately, read tokens, call a private network API or bundle Skydive.
- Before typing, a busy app is left alone. If a busy indicator appears while preparing DiveTap's own draft, the bridge waits briefly only while the exact draft and focus are intact. A change to the native task floor still blocks submission. Cleanup before Return requires the full unchanged text, an idle signed app and an exact selection.
- A fast title reply trades compatibility for fewer UI steps. The app may change the store, title behavior or English labels. An unsupported version stops the handoff.
- A lock covers DiveTap calls. A human or a different automation tool can still move the mouse, edit a draft or change the visible UI.
- A newly visible matching label is narrow evidence. Another actor can make it appear. For consequential results, verify the underlying artifact, test or log in Codex.
- An explicit key and a saved receipt improve recovery across interruptions. There is no transaction spanning macOS input and SQLite. The bridge cannot guarantee exactly-once effects.

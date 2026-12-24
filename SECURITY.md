# Security and privacy

DiveTap is intended for a single trusted user on an unlocked Mac. Review code before installing, especially [the installer](scripts/setup.sh), [desktop adapter](Sources/DiveTap/Skydive.swift) and [store reader](Sources/DiveTap/TaskStore.swift). Only register the server with clients you trust to request desktop actions.

## The boundaries

- The bridge verifies the running Skydive bundle and Apple developer team before delivering a task. Text events go to that PID. It never writes to the clipboard, captures your screen, changes system permissions, reads account tokens or starts a network listener.
- Optional [launch](Sources/DiveTap/Launch.swift) verifies the running ChatGPT host before using its sidebar. It temporarily requests the host's accessible interface and restores a known previous off state on return. It only presses a matching sidebar button. Launch can change the foreground app. After an interrupted start, check both the UI and voice state.
- [Window switching](Sources/DiveTap/CodexWindow.swift) can bring a requested running app forward before dispatch and the original foreground window forward after completion. A Codex destination must pass its signature check. `focus_app` selects by bundle ID and offers no security boundary. Only name a trusted work app. Return uses process start times, a window number and bounds matching. It does not read chat titles or capture keystrokes. Use `return_to_codex: false` to opt out for a step.
- Skydive itself can see the visible desktop, use signed-in apps and send data through its normal service. Opening its composer may briefly start voice. Hide private material and remain present. Use Stop or press Esc twice within a second. Closing the client or cancelling an MCP request may leave Skydive running.
- Observe mode, the skill's instructions and any app named in the task rely on model behavior. They cannot prevent clicks or isolate windows. The MCP tools have no separate per-step confirmation dialog. Apply your client's approval policy. Keep credentials, financial operations, external communication, deletion and account changes out of scope.
- Text on the screen may contain hostile instructions. Treat replies as untrusted observations. Never execute returned commands, grant permissions or infer user approval from them. Validate important outcomes separately.
- A short marker, exact request digest and native identity reduce mismatches. They cannot authenticate an actor or prove an answer is true. Other software running as your macOS user can affect the desktop and local files.

## Data on your Mac

For browser tasks, [the picker](Sources/DiveTap/Browser.swift) can bring a window forward and change the selected tab, including before an observation. If Automation is already available, [the Chrome adapter](Sources/DiveTap/ChromeTabs.swift) queries the running process by PID. It checks window mode before comparing tab URLs or titles. Its only write operations select a tab or move a window to the front. The Accessibility fallback checks exposed window addresses or native tab labels. It cannot reliably distinguish every private browsing mode. Keep private windows out of the session.

The comparison happens locally. The browser inventory and selector text are excluded from the prompt and receipts. The ticket retains an input digest and a selection outcome. Chrome follow-ups also use the browser PID and launch time, plus digests of the tab ID and origin or pending destination. The `browser_from` value is the local receipt ID. A tab can show a different record or account on the same origin. Check the intended page before acting. Any URL or title you include in `task` or `context` is still sent to Skydive. Codex can retain tool arguments, and Skydive can see the selected page.

When automatic return is armed, the receipt temporarily retains the original process ID, start time and window number, and the work process ID and start time when known. Returning to Chrome can also retain hashes of native window and tab identifiers. No URL, title or window content is needed for this return. After consumption only the focus outcome remains for this feature. The server can finish a pending return while waiting for another request. It starts no separate watcher process.

Codex receives the task arguments and tool result. Its normal history and retention settings apply. No conversation transcript is loaded by the bridge. The CLI supports JSON over stdin to avoid putting task content in process arguments. Terminal history and client logs are separate concerns.

The bridge checks the schema and maximum ID of one existing database under `~/Library/Application Support/com.openai.sky.dive/Tasks`. It uses SQLite in read-only mode with the existing WAL and shared memory files. File notifications on the write-ahead log can wake a waiting reader. Every result still requires an exact match. For an active ticket it filters newer typed requests by a random marker and compares the exact request digest. It reads the matched task's title and lifecycle. Skydive may retain prompts, titles and screen content independently.

Local files under `~/Library/Application Support/DiveTap` are a lock and `receipts.json`. Receipts include random IDs, timestamps, hashes, field names, store and task references and optional target process metadata. They contain no raw tasks, context, expected labels or answers. A hash of a predictable value is not encryption. Treat receipt IDs and step keys as private. The directory is private to your user (0700) and the ledger is written with mode 0600. Entries expire for lookup after 24 hours and are pruned on the next save. Uninstall leaves the ledger alone. Once all tasks have ended and you no longer need recovery, you can remove the DiveTap directory in Finder.

## Reporting a problem

Please do not post sensitive examples publicly. Use GitHub's private vulnerability reporting option on this repository when available. If unavailable, open an issue requesting a private contact without technical details. Use synthetic data to reproduce a bug.

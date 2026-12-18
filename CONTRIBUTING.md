# Contributing

Thanks for helping improve DiveTap. The most valuable reports include a reproducible desktop state, an expected outcome and independent evidence. Use disposable examples.

## Local checks

Use macOS 26 or later with an Xcode 26 toolchain. There are no package dependencies.

```sh
swift test
make demo
xcrun swift-format lint --strict -r Sources Tests Package.swift
```

The default suite skips one native window test. It uses temporary stores and simulated inputs for the rest. `make check` also needs Codex CLI to exercise install, upgrade, collision handling, rollback and uninstall with a temporary home. It never submits a Skydive task.

- `make window-check` opens a disposable local AppKit board and uses Accessibility on that child process only. No Skydive call.
- `make focus-check` also switches between the local board and an open Codex Desktop window. Start with Codex in front. This test sends no Skydive tasks.
- `make browser-check` uses a temporary Chrome profile and loopback pages to verify browser reuse. No Skydive call. See [browser checks](docs/verification.md#check-browser-reuse).
- `make codex-check` uses Python 3 and Codex CLI to exercise the real MCP client with an ephemeral thread, the read-only doctor and a synthetic task.
- [Live validation](docs/verification.md) is separate and optional. It uses your screen and allowance. Never put live desktop tasks in CI.
- [Benchmarking](docs/benchmark.md) covers offline receipt latency, read-only startup and optional paired desktop tasks. Keep measurements in `local-results/`. Run `python3 scripts/test_benchmark.py` to check scheduling and scoring without a desktop.

Include a regression test for any behavioral fix. Preserve the rule that reconnecting or cancelling cannot send another Return. A new macOS adapter must validate app identity and existing drafts, and fail closed on unsupported layouts. Check the English and Chinese quick starts after changing user-visible behavior.

## Pull requests

Keep the change focused and describe what you ran, including any checks skipped. Do not commit real receipts, profile identifiers, account details or captures from your desktop. Follow [the security guidance](SECURITY.md) for sensitive issues. Contributions use the project's [MIT license](LICENSE).

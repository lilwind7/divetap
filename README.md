[![DiveTap — Call Skydive. Stay in Codex.](docs/banner.png)](https://lilwind7.github.io/divetap/)

[**Try the interactive demo**](https://lilwind7.github.io/divetap/#demo) · [Quick start](#quick-start) · [简体中文](README.zh-CN.md) · [Docs](docs/usage.md) · [MIT](LICENSE)

**DiveTap** is a local MCP server for OpenAI Skydive on macOS. Ask in Codex, watch the desktop task run, then return automatically to the same chat with the result.

> “Our cart charges ¥8 shipping even when it hits the ¥99 free shipping threshold. Reproduce it, fix it and retest in the same tab.”

[![Cart simulation. Skydive reproduces the shipping bug, Codex fixes it and a retest in the same tab shows ¥99 instead of ¥107.](docs/flow.svg)](https://lilwind7.github.io/divetap/#demo)

[Reuse a Chrome tab](docs/usage.md#reusing-browser-tabs) · [Recover a result](docs/verification.md) · [Window switching](docs/usage.md#following-each-step)

Click **☆ Star** to save DiveTap for your next debugging session.

## Quick start

Use a Mac running **macOS 26+**, [Skydive set up in ChatGPT](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac), the [Codex CLI](https://developers.openai.com/codex/cli/) and Xcode 26 or compatible Command Line Tools.

**Paste into Codex** to install and test offline.

```text
Install DiveTap from GitHub (lilwind7/divetap) for my Codex account.
Review scripts/setup.sh before running make install.
Run only the doctor check and offline demo. Leave system permissions unchanged.
```

<details>
<summary>Manual installation and permissions</summary>

```sh
git clone https://github.com/lilwind7/divetap.git
cd divetap
make install
~/.local/bin/divetap doctor
```

This builds one Swift executable, installs the [skill](skills/divetap/SKILL.md), links the CLI in `~/.local/bin` and registers the [local MCP server](https://developers.openai.com/codex/mcp) using `codex mcp add`. No third-party packages, separate API key, HTTP listener or background daemon. You can move the checkout after installation.

If `accessibility` is false, review **System Settings → Privacy & Security → Accessibility** for the host running the tool. Grant access only to software you trust. The bridge does not need its own Screen Recording permission. Skydive has separate setup requirements.

</details>

**In a new Codex chat**, try this first. It uses no Skydive allowance.

> Run `divetap_doctor`, then `divetap_demo` with `live=false`. Can you recover the simulated result without resending?

Already mid-conversation? Ask Codex to use `~/.local/bin/divetap` from that thread. [CLI examples and troubleshooting](docs/usage.md).

## One real check

Try a typed request manually first. Keep Skydive in English with voice off and no draft.

**If Skydive is closed**, tell Codex it can open it for this step. The optional `launch: true` (`divetap run --launch`) uses the visible English or Simplified Chinese sidebar in the running ChatGPT app. It can briefly switch focus and start voice. The default requires Skydive to be running.

**Live tasks use your real desktop and allowance.** Hide private windows, stay present and leave the mouse and keyboard free. Opening the composer can briefly enable voice. Stop in Skydive or press Esc twice within a second. A timeout in Codex only stops waiting.

> Use `$divetap` to run the live demo once. Only interact with the DiveTap Lab window. Check the result.

The lab randomizes which build check failed. Its code stays hidden until the correct button is clicked. The lab requires one correct click and an exact answer. From a terminal, run `~/.local/bin/divetap demo --live`. To try the recovery logic without Skydive or Codex, run `make demo` in the checkout.

## What stays in the thread

**Carry the right details into the next step.** If you switch from East to West, Codex should name West and the exact order ID in its next request. DiveTap catches common ambiguous follow-ups before dispatch. It asks Skydive to ignore earlier tasks and memory, use only this request and the current screen, and ask before acting if required details are missing or conflict. [How follow-ups work](docs/usage.md#checking-a-follow-up)

| You need | What DiveTap returns |
| --- | --- |
| Read a visible dialog | A short answer, or exactly the string fields you request |
| Try a UI change | Skydive’s report and, optionally, an independent check for a new static label |
| Recover after interruption | Use the receipt ID or your original step key. No second click. |
| Handle a blocker | A question, a reason, or an explicit unconfirmed result |

`reported` means Skydive supplied a matching reply. `verified` covers the specified local check. Codex can separately check files, logs and tests. See the [four tools and examples](docs/usage.md).

## Limits and removal

This independent, experimental project uses macOS Accessibility and the local Skydive task store. It depends on English controls, one supported profile and an undocumented schema. An app update can break it. A task may be retained by Skydive. Observe mode and target app names do not isolate the desktop. Keep secrets, external messages, payments, deletion and permission changes out of live tasks. [Security and stored data](SECURITY.md).

Run `make uninstall` from the checkout to remove DiveTap’s registration, skill and CLI link. The installer refuses conflicting files and preserves edited skills. [Contributing](CONTRIBUTING.md) · [Prior work and credits](THIRD_PARTY_NOTICES.md)

DiveTap is not affiliated with OpenAI.

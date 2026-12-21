# DiveTap

**Use Skydive from the Codex conversation you’re already in.**

[简体中文](README.zh-CN.md) · [Quick start](#quick-start) · [How it works](docs/design.md) · [Test results](docs/verification.md) · [MIT](LICENSE)

![Illustrated replay of the DiveTap test board. A failed check opens in Skydive and its code returns to Codex.](docs/flow.svg)

> **You** “Use Skydive to open the failed check in the local preview. Bring the error code back here, find the cause in this repo and fix it.”

Codex knows what you just built. It sends one short instruction to [OpenAI Skydive](https://openai.com/index/meet-skydive/) on your Mac, gets the result as tool output and continues in the same thread. No copying between chats. DiveTap never opens your Codex history.

**Watch each step, then come back to Codex.** Ask Codex to inspect a preview, fix the layout and check it again. After each inspection DiveTap brings your original Codex Desktop window back into view. You can follow the edits between checks. To keep the preview in front, say “stay on the work page after this step.” [How window switching works](docs/usage.md#following-each-step)

**Reuse the browser tab you already have open.** Ask Codex to check a local preview in Chrome and come back to the same tab after a fix. With existing Automation access, DiveTap can find a background Chrome tab by URL across normal windows. It falls back to accessible window addresses and tab titles without asking for new permissions. [How browser reuse works](docs/usage.md#reusing-browser-tabs)

In [one live Codex test](docs/verification.md), the first call returned a ticket in **534 ms**. The next call got the correct six-digit code in **6.552 s**. The test window recorded one click on the right row. The illustration above uses sample data.

**Carry the right details into the next step.** If you switch from East to West, Codex should name West and the exact order ID in its next request. DiveTap catches common ambiguous follow-ups before dispatch. It asks Skydive to ignore earlier tasks and memory, use only this request and the current screen, and ask before acting if required details are missing or conflict. [How follow-ups work](docs/usage.md#checking-a-follow-up)

## Quick start

Use a Mac running **macOS 26+**, [Skydive set up in ChatGPT](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac), the [Codex CLI](https://developers.openai.com/codex/cli/) and Xcode 26 or compatible Command Line Tools. Try a typed request manually first. Keep Skydive in English with voice off and no draft.

**If Skydive is closed**, tell Codex it can open it for this step. The optional `launch: true` (`divetap run --launch`) uses the visible English or Simplified Chinese sidebar in the running ChatGPT app. It can briefly switch focus and start voice. The default requires Skydive to be running.

**Paste this into Codex**, or install from source below.

```text
Install https://github.com/lilwind7/divetap from source for my Codex account.
Review scripts/setup.sh, run make install, then run ~/.local/bin/divetap doctor.
Do not run a live task or change macOS permissions.
```

```sh
git clone https://github.com/lilwind7/divetap.git
cd divetap
make install
~/.local/bin/divetap doctor
```

This builds one Swift executable, installs the [skill](skills/divetap/SKILL.md), links the CLI in `~/.local/bin` and registers the [local MCP server](https://developers.openai.com/codex/mcp) using `codex mcp add`. No third-party packages, separate API key, HTTP listener or background daemon. You can move the checkout after installation.

If `accessibility` is false, review **System Settings → Privacy & Security → Accessibility** for the host running the tool. Grant access only to software you trust. The bridge does not need its own Screen Recording permission. Skydive has separate setup requirements.

**In a new Codex chat**, try this first. It uses no Skydive allowance.

> Run `divetap_doctor`, then `divetap_demo` with `live=false`. Can you recover the simulated result without resending?

Already mid-conversation? Ask Codex to use `~/.local/bin/divetap` from that thread. [CLI examples and troubleshooting](docs/usage.md).

## One real check

**Live tasks use your real desktop and allowance.** Hide private windows, stay present and leave the mouse and keyboard free. Opening the composer can briefly enable voice. Stop in Skydive or press Esc twice within a second. A timeout in Codex only stops waiting.

> Use `$divetap` to run the live demo once. Only interact with the DiveTap Lab window. Check the result.

The lab randomizes which build check failed. Its code stays hidden until the correct button is clicked. The lab requires one correct click and an exact answer. From a terminal, run `~/.local/bin/divetap demo --live`. To try the recovery logic without Skydive or Codex, run `make demo` in the checkout.

## What stays in the thread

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

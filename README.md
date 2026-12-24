[![DiveTap — Call Skydive. Stay in Codex.](docs/banner.png)](https://lilwind7.github.io/skydive-mcp/)

[**▶ Try the demo**](https://lilwind7.github.io/skydive-mcp/#demo) · [Quick start](#quick-start) · [User guide](docs/usage.md) · [简体中文](README.zh-CN.md)

**DiveTap** runs a local Skydive MCP server on your Mac. Give OpenAI Skydive a desktop task from Codex and get the result in the same chat. DiveTap returns you to the window you were using.

> `$divetap` Our test cart still charges shipping at ¥99. Reproduce it, fix it and retest in the same Chrome tab.

## Quick start

You'll need macOS 26+, [Skydive in ChatGPT](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac), [Codex CLI](https://developers.openai.com/codex/cli/) and Xcode 26 or compatible command line tools.

**Paste into Codex** to install and test offline.

```text
Install DiveTap from GitHub (lilwind7/skydive-mcp) for my Codex account.
Review scripts/setup.sh and scripts/refresh_mcp.py before running make install.
Run only the doctor check and offline demo. Leave permissions unchanged.
```

<details>
<summary>Install from the terminal</summary>

```sh
git clone https://github.com/lilwind7/skydive-mcp.git
cd skydive-mcp
# Review scripts/setup.sh and scripts/refresh_mcp.py before installing.
make install
~/.local/bin/divetap doctor
~/.local/bin/divetap demo
```

Run `make uninstall` from the checkout to remove DiveTap.

</details>

Mention `$divetap` in Codex. [Updates](docs/usage.md#setup-and-troubleshooting) request a refresh for loaded chats. **Live tasks use your desktop and Skydive allowance.** Hide private windows and stay present. [Safety and permissions](SECURITY.md)

---

Independent of OpenAI · [MIT](LICENSE) · [Contribute](CONTRIBUTING.md) · [Credits](THIRD_PARTY_NOTICES.md)

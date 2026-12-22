[![DiveTap — Call Skydive. Stay in Codex.](docs/banner.png)](https://lilwind7.github.io/divetap/)

[**▶ Try the demo**](https://lilwind7.github.io/divetap/#demo) · [Quick start](#quick-start) · [User guide](docs/usage.md) · [简体中文](README.zh-CN.md)

**DiveTap** is a local MCP server for OpenAI Skydive on Mac. Ask in Codex, watch Skydive work, then return to the same chat with the result.

> `$divetap` Our test cart still charges shipping at ¥99. Reproduce it, fix it and retest in the same Chrome tab.

## Quick start

You'll need macOS 26+, [Skydive in ChatGPT](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac), [Codex CLI](https://developers.openai.com/codex/cli/) and Xcode 26 or compatible command line tools.

**Paste into Codex** to install and test offline.

```text
Install lilwind7/divetap from GitHub for my Codex account.
Review scripts/setup.sh before running make install.
Run only the doctor check and offline demo. Leave permissions unchanged.
```

<details>
<summary>Install from the terminal</summary>

```sh
git clone https://github.com/lilwind7/divetap.git
cd divetap
# Review scripts/setup.sh before installing.
make install
~/.local/bin/divetap doctor
~/.local/bin/divetap demo
```

Run `make uninstall` from the checkout to remove DiveTap.

</details>

Open a new Codex chat and mention `$divetap`. **Live tasks use your desktop and Skydive allowance.** Hide private windows and stay present. [Safety and permissions](SECURITY.md)

---

Independent of OpenAI · [MIT](LICENSE) · [Contribute](CONTRIBUTING.md) · [Credits](THIRD_PARTY_NOTICES.md)

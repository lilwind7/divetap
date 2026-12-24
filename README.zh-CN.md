[![DiveTap — 让 Skydive 操作，回 Codex 继续](docs/banner-zh.png)](https://lilwind7.github.io/skydive-mcp/zh/)

[**▶ 体验演示**](https://lilwind7.github.io/skydive-mcp/zh/#demo) · [安装](#安装) · [使用指南](docs/usage.zh-CN.md) · [English](README.md)

**DiveTap** 是运行在 Mac 上的本地 Skydive MCP 服务。在 Codex 里让 OpenAI Skydive 操作桌面，结果回到对话，窗口切回你刚才看的地方。

> `$divetap` 本地预览里，购物车满 99 元还收运费。帮我复现、修好，再回到原来的 Chrome 标签页验一遍。

## 安装

需要 macOS 26+、[已在 ChatGPT 中启用的 Skydive](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac)、[Codex CLI](https://developers.openai.com/codex/cli/) 和 Xcode 26 或兼容的命令行工具。

**复制到 Codex**，安装后先做离线检查。

```text
从 GitHub 的 lilwind7/skydive-mcp 安装 DiveTap 到我的 Codex。
先检查 scripts/setup.sh 和 scripts/refresh_mcp.py，再执行 make install。
只运行 doctor 和离线 demo，不改系统权限。
```

<details>
<summary>在终端手动安装</summary>

```sh
git clone https://github.com/lilwind7/skydive-mcp.git
cd skydive-mcp
# 安装前先检查 scripts/setup.sh 和 scripts/refresh_mcp.py
make install
~/.local/bin/divetap doctor
~/.local/bin/divetap demo
```

卸载时，在源码目录运行 `make uninstall`。

</details>

在 Codex 输入 `$divetap` 并说出任务。更新时会请求本机 Codex 刷新已打开的会话。[更新说明](docs/usage.zh-CN.md#更新和卸载)**真实任务会查看和操作桌面，消耗 Skydive 额度。** 请收起敏感窗口并在场观察。[安全与权限](SECURITY.md)

---

独立开源项目，与 OpenAI 无隶属关系 · [MIT](LICENSE) · [参与开发](CONTRIBUTING.md) · [致谢](THIRD_PARTY_NOTICES.md)

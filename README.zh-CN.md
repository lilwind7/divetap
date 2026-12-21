# DiveTap

**在当前 Codex 会话里调用 Skydive，拿到结果接着干。**

[English](README.md) · [安装](#安装) · [使用手册](docs/usage.md) · [实测记录](docs/verification.md) · [MIT](LICENSE)

![演示流程示意图。Skydive 点开失败的检查项，Codex 取回并核验错误码。](docs/flow.svg)

> “用 Skydive 点开本地预览里失败的那一项，把错误码带回来。结合刚才改过的代码定位问题，修完跑测试。”

Codex 已经知道你刚刚做了什么。它只把这一步需要的指令和背景交给 Mac 上的 [Skydive](https://openai.com/index/meet-skydive/)，结果直接作为工具输出回到原会话。你不用在两个窗口之间复制粘贴。DiveTap 不扫描聊天记录。

**每一步做完，都回到 Codex。** 比如你让 agent 查看预览、修好布局、再检查一次。第一次看完，DiveTap 会自动切回原来的 Codex 窗口，你可以看着 agent 改代码。复查时再切出去，看完再回来。想留下来查看结果，只要说「这一步做完停在工作页面」。[切窗规则](docs/usage.md#following-each-step)

**浏览器任务优先复用现有窗口和标签。** 比如「用 DiveTap 看一下 Chrome 里已经打开的本地预览，改完再回到这个标签检查」。已有自动化授权时，DiveTap 可以在 Chrome 的普通窗口里按完整网址找后台标签。没有授权时会通过辅助功能匹配各窗口当前页的网址或可见的标签标题。它不会主动申请权限，也不会关掉你已有的页面。[浏览器复用规则](docs/usage.md#reusing-browser-tabs)

[一次真实 Codex 验收](docs/verification.md)中，派发后 **534 毫秒**拿到任务编号，接着等待 **6.552 秒**拿到正确的六位数。独立测试窗口确认只点了一次，行也选对了。上图是用示例数据制作的流程示意，这次测量不代表平均速度。

**多轮操作由 Codex 交代最新目标。** 你可以说「刚才看的是东区，现在查西区同号订单」。Codex 应把西区和订单号写进这一步。若只收到「再查一下刚才那笔」这类缺少背景的短句，DiveTap 会在派发前提醒 Codex 补齐。每次派发都会要求 Skydive 忽略历史任务和记忆，只依据本次请求和当前界面操作。必要信息缺失或冲突时，先停下并向 Codex 提问。[派活和验收](docs/usage.md#checking-a-follow-up)

## 安装

需要 macOS 26 以上的 Mac、[已在 ChatGPT 中启用的 Skydive](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac)、[Codex CLI](https://developers.openai.com/codex/cli/) 和 Xcode 26 或兼容的命令行工具。先手动发一次文字任务。Skydive 本身的菜单需要英文，使用时请关闭语音并清空草稿。

**如果 Skydive 已退出**，可以告诉 Codex「这一步允许你打开 Skydive」。工具参数 `launch: true` 或命令行的 `divetap run --launch` 会使用已运行的 ChatGPT 中可见的中文或英文侧栏。启动会切换前台，也可能短暂开启语音。默认只连接运行中的 Skydive。

**直接把这段话粘进 Codex**，也可以用下面的命令手动安装。

```text
帮我从 https://github.com/lilwind7/divetap 源码安装 DiveTap 到当前用户的 Codex。
先检查 scripts/setup.sh，执行 make install，然后运行 ~/.local/bin/divetap doctor。
不要启动真实桌面任务，也不要替我修改系统权限。
```

```sh
git clone https://github.com/lilwind7/divetap.git
cd divetap
make install
~/.local/bin/divetap doctor
```

安装器会编译一个 Swift 程序，安装[配套技能](skills/divetap/SKILL.md)，在 `~/.local/bin` 创建命令链接，并通过 [codex mcp add](https://developers.openai.com/codex/mcp) 注册本地服务。无需另配 API Key、Python、Node 或常驻服务。安装后可以移动源码目录。

若 `accessibility` 为 `false`，请在「系统设置 → 隐私与安全性 → 辅助功能」里检查运行它的宿主。只给你信任的软件授权。DiveTap 本身不需要录屏权限，Skydive 有单独的权限要求。

**新开一个 Codex 会话**，先试这句，不消耗 Skydive 额度。

> 请运行 divetap_doctor，再用 divetap_demo 做一次离线演示。确认中断后能取回模拟结果，并且只派发一次。

已有会话也可以继续用，让 Codex 直接调用 `~/.local/bin/divetap`。更多用法见[命令和排障](docs/usage.md)。

## 第一次真机验证

**真实调用会展示并操作你的桌面，消耗 Skydive 额度。** 先收起敏感窗口，在旁观察并暂时让出键鼠。打开输入框时可能短暂启用语音。需要中止时点击 Skydive 的停止按钮，或在一秒内按两次 Esc。Codex 等待超时后，Skydive 可能还在工作。

> 用 `$divetap` 运行一次真实演示，只操作 DiveTap Lab 测试窗口，核验结果后告诉我。

测试窗口里有三项检查，失败行和六位数每次随机生成。点击正确的行后才能看到数字。只有点中一次且返回值完全匹配才算通过。命令行可以用 `~/.local/bin/divetap demo --live`。没有 Skydive 也能在源码目录运行 `make demo` 验证离线流程。

## 日常使用

| 你的需求 | 处理方式 |
| --- | --- |
| 看一眼报错 | 默认只观察，支持指定返回字段 |
| 验证界面变化 | 允许交互时，可让 DiveTap 独立检查目标应用是否出现新文字 |
| 中间断线了 | 凭编号或原来的任务键取回结果，无需再点一遍 |
| 遇到问题 | 返回待澄清的问题、阻塞原因或未确认状态 |

`reported` 表示收到了匹配的回复。`verified` 仅代表指定的本地检查通过。涉及文件、日志和测试时，让 Codex 继续核验实际产物。

## 限制和卸载

本项目由社区独立开发，与 OpenAI 无隶属关系。它通过 macOS 辅助功能操作官方界面，只读查询本地任务库。当前需要单一兼容账号目录，依赖未公开的存储格式和英文控件，应用更新可能导致失效。Skydive 可能留存指令和回复。观察模式和“仅限某个应用”靠文字约束，无法在系统层面隔离。请勿委托涉及凭据、外发、付款、删除或修改权限的操作。[隐私和安全](SECURITY.md)

在源码目录运行 `make uninstall` 移除注册、技能和命令链接。遇到同名冲突或修改过的技能时会停止。[参与开发](CONTRIBUTING.md) · [致谢](THIRD_PARTY_NOTICES.md)

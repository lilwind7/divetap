# DiveTap 使用指南

[安装](../README.zh-CN.md#安装) · [English](usage.md) · [命令行](usage.md#command-line) · [安全与隐私](../SECURITY.md)

## 一次查完，直接汇总

> 用 DiveTap 在发布平台查支付服务的预发和生产版本，比较健康状态，一起返回。不要发布。

有查找、翻页和对比需求时，用 `mode: "inspect"`（命令行 `--inspect`）。交代目标和边界，Skydive 可以利用相关上下文自己找路，根据眼前页面核对事实。无需预先查标题、传链接或逐页派发。默认等 40 秒，未完成时用原回执继续等。

`observe` 只看当前画面，不点击。`act` 用于获准的修改。必须限定具体标签时才使用下文的标签定位参数，不和 `inspect` 混用。三种模式都是任务指令，无法在系统层面隔离操作。

## 从一次修复开始

> 用 `$divetap` 看看本地预览的购物车。两袋咖啡刚好 99 元，为什么还收运费？帮我修好，再回原标签页复测。只在预览里调整数量，不下单。

[![购物车模拟演示。包邮条件修正后，两袋咖啡的合计从 107 元降到 99 元。](flow-zh.svg)](https://lilwind7.github.io/skydive-mcp/zh/#demo)

[在线演示](https://lilwind7.github.io/skydive-mcp/zh/#demo)使用模拟数据，可以自己调整数量。实际使用时，先打开自己的测试页面。

- **Skydive 负责桌面操作。** 在 Chrome 里按指定步骤复现，带回商品小计、运费和总额。
- **Codex 负责改代码。** 每步结果都回到当前对话。开始时在 Codex，就切回原会话窗口。在其他应用，就回到当时的窗口。
- **复测时沿用原标签页。** 有相应自动化权限时，即使页面在同一来源下跳转，Codex 也可以凭上一步的回执找到原标签页。[标签复用条件](usage.md#reusing-browser-tabs)

有 Chrome 自动化权限时，如果当前仍是刚才的工作标签，DiveTap 还会选回原来的标签。手动切到第三个标签、原窗口已关闭或最小化时会跳过。不会后退或刷新页面。其他应用只恢复窗口。要停留在工作页面，传 `return_to_codex: false`。

## 重启或断线后继续

从 0.9.0 起，Codex 提供会话标识时，在 **原会话** 里重新连接，24 小时内可以继续使用该会话的回执。MCP 重启不会改变归属。新建或分叉的会话无法继承。

- 断线时不知道上一步是否完成，先用 `divetap_result` 传原回执编号或步骤名 `key` 查询，不能重发。出现 `key_unavailable` 时回原会话检查。
- 普通任务省略 `wait_seconds` 即可。派发和 MCP 查询回执都最多等 40 秒，有结果立即返回。收到 `sent: false` 表示这次没有新任务，无需轮询。之前结果不明的任务仍按原回执处理。
- 收到 `unconfirmed` 时看 `next`。任务已失败或记录来源变化时停止轮询，记录迟到时只复查原回执一次，不重复派发。
- 0.8.0 及更早的 MCP 回执没有可验证的会话归属。首次升级后，确认上一步已结束，再用现有页面的准确网址或唯一标题定位一次。之后沿用新回执。
- Chrome 本身重启、标签关闭、页面不符时仍要重新核实。未提供会话标识的客户端只保留当前连接内的接续能力。命令行和 MCP 分开使用回执。

## 从业务页面进入终端

把打开终端和在终端里操作分成两步。第一步只点一次「打开终端」，到达后核对环境和实例。已从可信配置知道终端站点时，可以这样调用。

```json
{
  "mode": "act",
  "browser_url": "https://portal.example.org/instances/7",
  "browser_destination_origin": "https://terminal.example.org",
  "task": "点一次打开终端，停在落地页，只读出环境和实例编号。"
}
```

- 同一标签跨域，或仅新增一个前台标签且原标签仍在时，DiveTap 会核对协议、主机和端口。即使终端地址是动态生成的，下一步也可以用返回的 `browser_from`，首次接续会再核对完整地址。执行操作前，还要确认账号、环境和实例。
- 事先不知道终端地址时，第一步省略 `browser_destination_origin`，点击后保留 `browser_candidate`。从可信的运维配置或用户确认中核对站点。下一步用候选值作为 `browser_from`，同时传 `browser_confirm_origin`，例如 `https://terminal.example.org`。完整地址由本机复核，无需复制会话参数。不能把当前页自称的站点当作独立证据。
- 从已有窗口做站内搜索时，可以要求保留网站自动打开的结果页，同时禁止手动新建或关闭标签。只有新增一个前台标签且其他标签都还在时，才能拿到该新标签的候选回执。继续前仍要独立核实站点。
- 只有必须定位到具体标签、又不知道入口地址时，才用 `mode: "observe"` 和 `browser_title_contains` 传入用空格分隔的项目名和平台名。每个关键词都要出现在标题中，顺序不限。先核实页面上的环境和实例。只有一个匹配标签时才会选中，不能直接用片段执行操作。下一步使用这次返回的 `browser_from`。
- 平台多个页面同名时，第一次只读查找就可以同时提供已知的非敏感环境编号 `browser_resource_id`。编号要与网址路径中的完整一段相同，比如 `483` 能匹配 `/env/483/detail`，不能匹配 `/env/4832` 或 `?id=483`。不知道标题时，可改用已知的资源类型和编号，如 `browser_resource_type: "env"` 和 `browser_resource_id: "483"`。两者必须是路径中相邻的完整两段。仍有多个匹配时会停止。
- 若同时打开多个标签、切到已有的其他页面、仍在登录页或目标不符，先核实已打开的页面。没有接续凭据也可能已经点过，不能重发。

## 无法派发时

`screen_locked` 表示 Mac 已锁屏，`desktop_unavailable` 表示当前登录桌面不可用。恢复桌面后再发起新任务。已有回执仍可查询。`editor_unavailable` 表示无法读取输入框，`existing_draft` 才表示检测到未发送的文字。DiveTap 不清空已有输入。

## 找不到标签页时

浏览器报错里的 `sent: false` 表示本次尚未派给 Skydive，无需查新回执。浏览器可能已经切换标签。DiveTap 会短暂等待 Chrome 切换完成。每次定位允许一次超时重读和一次对象失效后的重新查找，不会重复切页或派发任务。用回执跟随时，即使在发送前发生同源跳转也能继续。指定网址或标题时仍要求精确匹配。

- `browser_read_timeout` 或 `browser_read_failed` 表示未读到可靠信息。先检查 Chrome 是否响应及自动化权限。
- `browser_selection_failed` 表示无法确认选中了目标窗口或标签。`browser_changed` 表示辅助功能无法复核选中的目标。
- `browser_object_unavailable` 表示 Chrome 对象失效，重新查找后仍无法确认。
- `browser_window_changed` 或 `browser_tab_changed` 表示目标窗口或活动标签不再匹配。相同网址的其他标签也会被拦截。
- `browser_window_unverified` 表示 Chrome 的窗口序号与首窗标识矛盾，系统也无法唯一确认目标窗口。请保持目标窗口可见，避免多个窗口完全重叠。
- `browser_reference_unavailable` 表示当前会话没有可用的这条回执。请检查是否回到原会话、是否已过期，或是否来自 0.9.0 之前的 MCP。
- `browser_tab_unavailable` 表示回执无法确认可用的原标签。请核实 Chrome 是否重启、标签是否关闭及自动化权限。
- `browser_origin_changed` 表示原标签的协议、主机或端口不再匹配。
- `browser_target_changed` 表示网址或标题已经不符合要求。
- `browser_tab_not_found` 表示可访问的标签里没有精确匹配项。继续同一个流程时，优先用上次成功返回的 `browser_from`。要找另一个已打开的页面，请核对它当前的网址或标题。仅知道入口地址时，不能假设页面已经打开。

## 安装后检查

安装器会注册本地 MCP 服务，安装 [Codex 技能](../skills/divetap/SKILL.md)，并在 `~/.local/bin` 创建 Swift 命令行工具的链接。无需另配 API 密钥。新开一个 Codex 会话，先试这句，不消耗 Skydive 额度。

> 请运行 `divetap_doctor`，再用 `divetap_demo` 做离线演示，确认中断后可以取回结果。

已有会话也可以直接调用 `~/.local/bin/divetap`。若 `accessibility` 为 `false`，在「系统设置 → 隐私与安全性 → 辅助功能」里检查运行它的宿主。只给可信软件授权。Skydive 另有权限要求。

## 第一次真机验证

在 ChatGPT 中打开 Skydive，手动完成一次文字任务。使用英文控件，关闭语音，保持输入框为空。若 Skydive 已退出，可明确允许 Codex 在本步[打开它](usage.md#opening-a-stopped-skydive)。启动或打开输入框时可能短暂启用语音。

**Skydive 可以看到并操作桌面，会消耗额度，也可能保留任务。** 请收起敏感窗口，在场观察，暂时让出键鼠。观察模式无法隔离桌面。不要交给它凭据、付款、外发消息、删除或修改权限等任务。

> 用 `$divetap` 做一次真机验证，只操作 DiveTap Lab 测试窗口，核对结果后告诉我。

也可以运行 `~/.local/bin/divetap demo --live`。本地测试板要求只点一次随机失败项并准确返回隐藏数字。这项自检与官网的购物车演示彼此独立。

## 多轮任务和中断

Codex 只交代当前步骤需要的信息。DiveTap 不读取整段对话，每步都要求 Skydive 根据当前请求和界面操作。切换目标时请说清楚，例如「现在查西区的 A-102 订单」。[多轮任务](usage.md#checking-a-follow-up)

派发后，DiveTap 为首条 Skydive 记录保留 45 秒等待期。等待超时后，Skydive 可能还在操作。要中止，请点 Skydive 的停止按钮或在一秒内按两次 Esc。让 Codex 用原回执调用 `divetap_result` 查询进度，避免重复操作。

`reported` 表示收到了回复，`verified` 只表示指定的本地检查通过。代码、文件和测试结果仍需 Codex 核对。[结果说明](usage.md#reading-the-outcome)

## 更新和卸载

更新源码并检查后运行 `make install`。可执行文件有变化时，安装程序只更新 DiveTap 注册项中的 `DIVETAP_INSTALL_SHA256` 标记，再请本机 Codex 刷新已加载的会话。Codex 同时可能应用其他待生效的 MCP 配置。运行 `DIVETAP_SKIP_REFRESH=1 make install` 可跳过刷新。

已在执行的调用可能由旧版完成。保留原回执，到下一轮用 `divetap_doctor` 查看版本。当前轮的参数列表和技能说明可能仍是旧的。若仍显示旧版，可在项目目录运行 `make reload`，无需重装。独立连接需要先加载一次 0.11.1 或更高版本。还在运行旧版的连接需要重连一次。之后的兼容版本可在两次请求之间接管原连接。参数列表是否即时刷新取决于客户端。没有提供会话标识的客户端在切换版本后无法继承旧回执。不要重发任务来验证更新。

卸载时在源码目录运行 `make uninstall`，移除服务注册、技能和命令链接。

DiveTap 依赖 macOS 辅助功能、Skydive 英文控件和单个兼容账号的本地任务库。应用更新可能影响兼容性。[排障](usage.md#setup-and-troubleshooting) · [安全与隐私](../SECURITY.md)

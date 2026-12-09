# AI 总管升级方案（grilling 结论）

> 状态：三轮拷问收敛，2026-12-06 确认。本文是设计与验收的唯一依据；每个里程碑完成后在对应小节补结果与实测数字。

## 0. 一句话

把「主动汇报」从三行纯文本升级为有人格的简报卡；把 bot 的执行层从硬编码 pi 升级为 pi / omp 家族；补上 Needs you 决策队列与总管主页。新代码尽量用成熟开源件，不重写能跑的现有层。

## 1. 验收标准

### 1.1 性能：先测基线，再看五个数

| 指标 | 现状（基线） | 目标 |
|---|---|---|
| 信号产生 → 汇报卡可见 | 定时轮询：首 tick 90s，之后每 900s；日报 600s 轮询（`CotProactiveDispatchService.swift:217-232`、`ButlerDailyReportService.swift:86-97`） | ≤ 5s（事件驱动） |
| IM 列表滚动 / 卡片动效 | 未测（需运行 App） | 120fps 不掉帧 |
| 群聊 N 个 bot 的墙钟时间 | 严格串行（`ButlerMeetingRoomManager+Execution.swift:307-325`） | ≈ 最慢单个 bot（并行） |
| WebUI bundle | 424,818 B / gzip 120,620 B | gzip 增量 ≤ 60 KB |
| harness daemon | 每通道常驻，最多 2 个（`PiRPCSession.swift:198-217`）；一轮结束且空闲满 300s 由一次性计时器回收 | 空闲 5 分钟回收（已实现，M2 第二刀） |

帧率基线必须运行 App 才能测，M0 记为「无法测量」，M1 起在真机测。测不到的数字写「无法测量」，不编造。

### 1.2 审美：样张 + 清单

- M0 交付可交互静态样张（卡片 4 态 + 总管主页），由你打分，迭代到通过。
- 设计清单（不违反 `AGENTS.md`）：禁 emoji；禁 `sparkles` / `brain` 一类陈词滥调图标与 ≥22pt 装饰图标；禁小字解释；hover 只用表面着色（底色变化），禁描边、蓝色与位移缩放；动态数字用等宽数字；字号 ≥ 9.5pt。
- 图标不用手绘 SVG：卡片不画图标，用排版字符（`✓` `○` `▾`）；需要真实图标时由 AppKit 渲染 SF Symbols 后注入 WebView（走现有 `CotMediaSchemeHandler` 通道）。
- 页面按真实工作流密度填充：侧栏、对话、主页都要有真实条目，不留大片空白，也不放明显是占位的内容。
- 全页不用 `border-left`：不做左侧色条或强调边（建议块、时间线连接线都算），强调靠底色、字重和间距。
- 一张卡只留一个盒子：卡片内不再套来源行、建议块、涨跌色块等次级容器；次级信息用行内链接或正文段落表达；只有主动作上底色，其余用文字按钮。
- 少用小字解释：不用「建议」「紧急度高」「文档 ›」这类小标签；建议并进正文段落，来源只留名字，工具调用收成一行可展开文字，统计数字改写成一句衬线摘要。
- 头像用仓库里 bot 的真实立绘（`AIBot.swift` 的 `AIGijinkaCharacter`，裁切锚点 top），不画占位瓦片；离线时回退到单字。样张直接引用远程 URL，不把第三方图复制进仓库。
- 视觉语言参考 Claude：羊皮纸底 `#f5f4ed`、白色卡片 + 柔和阴影（不画描边）、暖黑文字 `#141413` / `#3d3d3a`、所有灰带黄褐底、唯一强调色赤陶 `#c96442`、次按钮用暖沙 `#e8e6dc`；总管正文与卡片标题用衬线，界面用无衬线。
- 衬线字体限制：Claude 的 Copernicus / Tiempos 是 Anthropic 授权字体，不能用。M1 用系统衬线（Songti SC + Iowan Old Style）或开源衬线（思源宋体 / Noto Serif SC）。

### 1.3 设计约束（来自 7 张规范图，已形式化）

规则落在 `Scripts/design-verify.py`：静态规则扫文件，运行时规则把探针注入页面、用 headless Chrome 回读 JSON。M0 样张通过时 0 error / 0 warning。

| 类别 | 规则 |
|---|---|
| TOKENS | 组件 CSS 禁裸颜色（hex / rgb / hsl）；间距与尺寸走 4px 栅格（8pt），<8px 只给发丝线和圆点；字号走梯度且 >= 12px；数字读数用 tabular-nums |
| DENSITY | 单屏主动作 <= 1；卡片独立字段 <= 4；视口与卡片留白 >= 35%；容器外间距 > 内填充 x 1.5；同一视口只有一个高对比焦点 |
| STREAMING | 流式容器预设 min-height；结构化块 200ms 延迟淡入；上滑即解除自动跟随并浮现「回到底部」 |
| STATES | 加载 / 空 / 异常 / 常规四态闭环 |
| TEXT_A11Y | 动态标题两行截断 + 全文预览；长单词换行；每个交互元素都有 hover 与 active 反馈；触控热区 >= 44px |
| CRAFT | 零内联 SVG；零 border-left；零 emoji；图标按钮用圆角方形高亮；图标视觉尺寸与线宽统一；顶栏与列表行控件按列对齐；弹层圆角与窗口协调且不跨侧栏 |

运行：`python3 Scripts/design-verify.py <某个 HTML 页面>`（`--no-runtime` 只跑静态，`--self-test` 跑夹具）。规则按 M0 样张的类名与 `data-state` 结构写的，指向真实 bundle 会误报；M1 落地后已改为对卡片做定向运行时探针审计。
抑制语法：`<!-- design-verify: allow(<RULE_ID>): <原因> -->`。

## 2. 已定决策

| # | 议题 | 结论 |
|---|---|---|
| Q1 | 汇报要变成什么 | 简报卡 = 结构 + 动作 + 人格 |
| Q2 | 汇报落在哪里 | IM 里渲染成卡 + 可回看历史的「总管日报」入口 |
| Q3 | harness 内核 | 抽 `AgentHarnessSession` protocol，pi / omp 作为同一家族的两种方言 |
| Q4 | orca 能力取舍 | Needs you + harness 覆盖面先做；SOUL.md / MEMORY.md 紧随；worktree / diff / 触发器最后 |
| Q5 | 「不手搓」边界 | 只约束新代码；现有裸 SQLite3、手写 `MarkdownProse`、pi 进程管理不动 |
| Q6 | harness 路线 | 原生 RPC 方言层；工具保留 `cot-tools.ts`；ACP 留作 omp 的可选增强 |
| Q7 | 汇报文案 | 确定性模板生成结构，LLM 只改写标题/口吻，3s 超时回退模板 |
| Q8 | 总管日报与 Needs you | 合成一个「总管主页」：Needs you → 进行中 → 历史汇报 → 自动化 |
| Q9 | 性能怎么量 | 先测基线，再对 1.1 的五个指标设硬目标 |
| Q10 | 审美怎么验收 | 先出可交互样张 + 设计清单 |
| Q11 | 交付节奏 | M0 先行（样张 + 基线，不动仓库代码），之后里程碑串行 |
| Q12 | 破坏性边界 | 全部允许，每里程碑一个可回滚 commit |

## 3. 架构

### 3.1 汇报卡（数据流）

生成端补结构化 metadata，WebUI 渲染卡片。现状是生成端把结构丢干净：

- `ProactiveTipItem` 的 category / headline / body / dedupKey / createdAt 只送 `entryText`（`ProactiveDailyJournalService.swift:29-39` vs `CotProactiveDispatchService.swift:469`）。
- `DocumentActionPrediction` 的 urgency / reason / sourceDocumentID 被丢，只拼 action + title（`ProactiveDailyJournalService.swift:205-209`）。
- 行情 symbol / price / changePercent 降级为文本行（`:221-249`）。
- 投递路径不传 metadata（`CotProactiveDispatchService.swift:349-353`），而 `ButlerMessageMetadata` 本身已支持 receipts / thinking / steps / toolChips / followUps / attachedDocuments / sticker / workReport（`CotButlerManager.swift:39-55`）。
- 卡片曾经存在：11/25 的 `211215742` 删掉了 App.tsx 的 proactiveCards 渲染块，`ButlerCommandHubView.swift:1199` 现在传 `proactiveCards: nil`，`CotButlerProactiveEngine.swift:129-210` 的生成逻辑成了死代码。

改造：新增 `briefing` 字段（向后兼容，旧消息仍走纯文本）；卡片动作复用已有 followUps / attachedDocuments 通道；贴纸复用 `stickerURL`；LLM 润色异步、失败回退。

### 3.2 harness 家族

- `AgentHarnessSession` protocol：事件流 + runTurn / abort / reset / setModel / setThinkingLevel。
- `HarnessDialect` 描述符参数化差异（来自实测与文档）：

| 差异项 | pi | omp |
|---|---|---|
| 启动握手 | 无 ready 帧 | `ready` + `negotiate_protocol` + `rpc_chunk` |
| 命令目录 | `get_commands` | `get_available_commands` + 推送 |
| 静默信号 | `agent_settled` | `session_settled` + `prompt_result` |
| 事件负载 | `agent_end.willRetry`、`provider`+`modelId`、`usage` | `isTerminal`/`yielded`/`awaitingAsyncWork`、`model`、`model_usage` |
| 启动开关 | `--no-approve` `--no-mcp` | 无；有 `--only-mcp` `--no-tools` `--approval-mode` |
| 扩展 import | `@earendil-works/pi-coding-agent` | `@oh-my-pi/pi-coding-agent` |
| 会话 | `new_session`/`switch_session`/`fork`/`clone` | 另有 `open_session`/`resume`/`branch`/`navigate_tree` |
| 子 agent | RPC 无帧 | 订阅 + 4 命令 + 3 帧 |
| 审批 | 无（扩展 `tool_call` 返回 block） | `--approval-mode`；`--no-ui` 下 fail closed |

- 只解码 `id`/`parentId` + message 子集，避免全量映射两套负载。
- argv 按家族过滤；omp 读 `ready` 后才发命令。
- 工具继续用 `cot-tools.ts`（pi 与 omp 都支持 `pi.registerTool`）。

#### 3.2.1 已实现的方言事实（2026-12-07 实测，omp 19.4.7）

第一刀把差异收进纯类型 `PiHarnessDialect`（`PiRPCSession.swift`，`nonisolated enum`）；pi 的 argv / env / 握手 / 事件解码一行未改，omp 在 stdout 读循环的**调用点**分流。

| 项 | pi（保持不变） | omp（旁路实测） |
|---|---|---|
| argv | `--mode rpc --offline --no-extensions -e … --no-mcp --no-skills --no-prompt-templates --no-themes --no-context-files --no-approve --provider … --model … --session-dir … --system-prompt …`（+ `--no-builtin-tools` / `--thinking`） | 去掉 `--no-mcp` / `--no-approve` / `--no-prompt-templates` / `--no-themes` / `--no-builtin-tools` / `--provider`，加 `--no-ui` |
| 握手 | 无 ready 帧 | 首帧 `ready`（`protocolVersion` 1、`maxFrameBytes` 1 MiB），随后主动推 `available_commands_update`；读到 `ready` 才发第一条命令 |
| 命令 | `get_commands` | `get_available_commands`（`get_commands` 回 `Unknown command`）；`new_session` / `set_model` / `set_thinking_level` / `abort` / `get_state` 与 pi 同名同信封 |
| 静默 | `agent_settled` | `prompt_result{id,agentInvoked,status,sessionSettled}` → `session_settled`；`agent_end` 用 `isTerminal` / `yielded`，没有 `willRetry` |
| 复用帧 | — | `message_start` / `message_update`（`thinking_*` / `text_*` / `toolcall_*`）/ `message_end` / `tool_execution_start` / `tool_execution_end` 与 pi 同形，直接进既有解码 |
| 忽略帧 | — | `available_commands_update` / `thinking_level_changed` / `rpc_chunk`（第一刀不重组） |
| 扩展 | `cot-tools.ts` | 同一份 `cot-tools.ts` 可加载（`get_state` 响应里已出现 cot 工具名） |
| 系统提示 | `--system-prompt <file>` | 同样按文件路径读取（实测模型复述了文件内容） |
| provider | 传 App 合成的 `cot-gw-*` | 未知 provider 会让 omp 立刻退出并写 stderr `Unknown provider "…"`，所以 omp 只传 `--model` |

### 3.3 Needs you

- 在 `cot-tools.ts` 注册 `ask_user` 工具，通过 `extension_ui_request`（pi 与 omp 的 RPC 模式都有）向宿主提问并阻塞。
- 宿主把请求写入队列 → IM 里渲染成 Needs you 卡 → 你点建议回复或自由输入 → 宿主回 `extension_ui_response`。
- 只有你能答；群里 @ 你的 bot 提问也进同一个队列。
- omp 的 `--approval-mode` / `tool_approval_*` 留给后续做原生审批。

#### 3.3.1 pi 1.6.0 实测（2026-12-06，临时扩展 + 驱动脚本，探针已删）

- 帧形状：`select` = `{type,id,method,title,options[]}`；`input` = `{…,title,placeholder}`；`confirm` = `{…,title,message}`；`editor` = `{…,title,prefill}`。
- 回包：`{type:"extension_ui_response",id,value}` / `{…,confirmed}` / `{…,cancelled:true}`。
- `select` 可以回不在选项里的自由文本（实测 `toolResult: 用户答复：我自己写的答案…`）→ 卡片一次往返同时支持选项与自由输入。
- 带 `timeout` 时 agent 侧自动兜底（1500ms 实测 1.50s 后返回 `undefined`）→ Needs-you 必须不传 timeout。
- 挂起期间 daemon 仍响应 `get_state`；扩展命令可并发再开一个对话框 → 队列按 request id 存多条。
- `abort` 不解除阻塞（工具形态实测：abort 后 10s 无任何帧），必须显式回 `cancelled`，之后才 `agent_settled{aborted:true}`。
- 工具形态阻塞期间：普通 prompt 被拒（`success=false`），`streamingBehavior:"steer"` 可排队，答复后按序送达。
- `tool_execution_start` 带 `toolName` → 宿主据此只把 `ask_user` 的对话框升级为提问，其余保持无头自动取消。
- 工具 `execute(id, params, signal, onUpdate, ctx)` 第 5 参是 `ExtensionToolContext`，`ctx.ui` 可用。

### 3.4 总管主页

放在 WebUI 内（IM 侧栏新 tab），菜单栏 tip 点击跳到这里。结构照 orca 的 bot Home：Needs you → 进行中 → 历史汇报 → 自动化（自动化栏先留位，触发器排在最后）。

### 3.5 SOUL.md / MEMORY.md（照 orca 的 bot 文件夹）

参考 orca（`github.com/stablyai/orca`，MIT；`orca.dev/docs/bots`）：一个 bot 活在一台电脑的一个文件夹里，soul、memory、abilities 都是文件夹里的纯文件；聊天记录留在 App 自己的存储里。

| 项 | orca | 本仓落地 |
|---|---|---|
| 位置 | bot 自己的文件夹 | `<agentDir>/agents/<botID>/SOUL.md`、`MEMORY.md`（M5 先只做总管） |
| SOUL.md | `# 名字` + 首段即 bot 描述；初始是一行 starter | 同；`BotSoul.starter` / `BotSoul.description`，starter 未被替换时描述为空 |
| MEMORY.md | 一行一条事实，可带 `YYYY-MM-DD`；其余内容逐字节保留 | 同；标题 / 表格行 / HTML 注释 / 分隔线 / 代码围栏内的行都不算事实 |
| 事实身份 | 按词（忽略日期、来源标记与空白） | `BotMemoryLines.factKey`；同一事实改写后仍算同一条 |
| 来源 | App（不是 bot）在 ` · from: ` 之后写 | `BotMemoryLines.tag`：新事实盖 `label`，已有事实保留旧标记 |
| 会话注入 | 只加载前 200 行，其余留在磁盘 | `BotMemoryLines.loadedLines` + 提示「N more lines stay in MEMORY.md」 |
| 写入 | 每 bot 串行 + 比对后替换（3 次重试），缺失时独占创建 | `CotMemoryStore.mutate`：读 → 改 → 复核 → 原子写，3 次重试 |
| record 与补回 | App 记录上次内容；一轮结束把写丢的事实补回 | `recordedMemory` + `putBackLostFacts`；**不自动调用**（见下） |
| 历史与撤销 | 存在 bot 文件夹之外，bot 自己的工具改不到 | 新表 `bot_memory_history`（App 库）+ `undoLastMemoryChange` |
| 更长的笔记 | `memory/<topic>.md` | 种子说明里写明，文件由 bot / 用户自己维护 |

与 orca 的两处有意偏离：

- **不自动补回**。orca 在一轮结束时把 bot 写丢的事实补回；CotEditor 本身是编辑器，用户在编辑器里删掉一行不该被 App 复活，所以补回只在显式调用时发生。
- **SQLite 仍保留派生索引**（`user_kyc_memories`）。文件是真相，索引按事实文本匹配，既有 factKey / 置信度 / 来源 / 维度都不丢，随记、汇报、记忆 agent 等消费者不用改。

## 4. 里程碑

| 里程碑 | 内容 | 产出 / 验收 |
|---|---|---|
| M0 | 静态样张 + 性能基线（不动仓库代码） | 样张（M1 后已删）、基线数字、你给样张打分 |
| M1 | 汇报卡落地：生成端补结构化 metadata、WebUI 卡片、动作按钮、贴纸、LLM 润色、事件驱动触发 | 四个指标达标；旧消息仍正常显示 |
| M2 | harness 家族化：抽 protocol、omp 方言、argv 过滤、ready 握手、omp 冒烟 | pi 行为逐字节不变；omp 能跑通一轮 |
| M3 | Needs you + 总管主页 | 队列可答、主页四栏可用 |
| M4 | harness 覆盖面：群聊 / 会议 / 自定义 bot 也能用 harness，多 bot 并行 | 群聊墙钟 ≈ 最慢单个 bot |
| M5 | SOUL.md / MEMORY.md 外置 | 人设与记忆可读可改（2026-12-07 完成，见 §4.6） |
| 之后 | worktree 隔离、diff 行内批注回注、定时 / 事件触发器 | — |

### 4.1 M0 结果（2026-12-06）

基线（实测）：

| 项 | 数字 |
|---|---|
| WebUI bundle | 424,818 B / gzip 120,620 B |
| 汇报时效 | 首 tick 90s，之后每 900s；日报 600s 轮询 |
| 群聊 | 严格串行 |
| harness daemon | 每通道常驻，最多 2 个 |
| 帧率 | 无法测量（需运行 App） |
| harness 握手 | pi 0.46s 到首个 response；omp 0.90s 到 `ready` |

本机冒烟确认的协议事实（pi 1.6.0 / omp 19.4.5）：

- pi `--mode rpc --no-session`：无 ready 帧、无命令目录推送；`--mode` 只有 text / json / rpc。
- omp `--mode rpc --no-ui --no-session`：首帧 `ready`（`protocolVersion` 1，`supportedProtocolVersions` [1,2]），随后**主动**推 `available_commands_update`；`--mode` 有 text / json / rpc / acp / rpc-ui。
- 两端 `get_state` 的响应信封一致（`{id, type:"response", command, success, data}`，`data.model` 形状相同），差异集中在帧集合与事件名。

样张与截图已在 M1 落地后删除（真实卡片取代了样张）：`m0-mock.html` 迭代到 v12（卡片 4 态 + 四态 + 总管主页，浅/深色），你打分通过后才开始 M1。

设计约束验证器：`Scripts/design-verify.py`（25 条规则，静态 + 运行时）。对 v6 样张报 38 error / 5 warning，据此重做 v7，之后迭代到 v12；v12 现在 0 error / 0 warning。整仓门禁 `./Scripts/verify.sh --quick` 通过（formal-verify 自测 27/27）。

### 4.2 M1 结果（2026-12-06）

| 项 | 结果 |
|---|---|
| 汇报卡 | 生成端按 `dedupKey` 前缀组装 `ButlerBriefingPayload`（播客 / 待办 / 行情 / 资讯 / 写作 / 记忆 / 随记 + 日报），经 `ButlerMessageMetadata.briefing` 投递；无 briefing 的旧消息仍走纯文本 |
| 动作 | `open` / `report` / `note` / `board` / `follow` / `later` / `done`；triage（done / later / followed）持久化在 `proactive.tipTriageJSON`，14 天内不再提议 |
| 事件驱动 | 文档保存 / 行情刷新 / harness settled → 1.2s 去抖 → `tick`；DND 与频控语义未放宽 |
| 信号 → 卡片可见 | 实测约 1.4s（含 1.2s 去抖），目标 ≤ 5s |
| bundle | 433,953 B / gzip 123,234 B，增量 +2,614 B gzip（上限 60 KB） |
| 帧率 | 无法测量（需运行 App） |
| 群聊并行 / daemon 回收 | 不在 M1 范围（M4 / M2） |
| 贴纸 | 仅「总管随记」卡走现有 `stickerURL` 通道，命中本地贴纸库才带 |
| LLM 润色 | 只改写卡片标题，3s 硬超时，超时回退模板 |
| 配色 | 暖色 token 只作用域在卡片内（`.bui-briefing`），宿主主题与 Swift 的 `--page` / `--canvas` 覆盖未动 |

门禁：`./Scripts/verify.sh --tests ProactiveDispatchTests` 通过（形式验证自测 27/27、WebUI typecheck、16 个测试）。卡片在 M1 期间用注入宿主状态的 harness 做过浅色与深色实拍，harness 与截图已随样张一起删除。

M1 期间修掉的两个实现缺陷：

- `encodeMetadata` 的「全空则只编码 receipts」短路漏了 `briefing`，只带卡片的 metadata 被编码成 `[]`。
- 卡片「打开来源文档」原本会新开一份副本，改为优先打开原文档、失败才回退。

### 4.3 M3 结果（2026-12-06）

| 项 | 结果 |
|---|---|
| ask_user 工具 | 生成器第 12 个工具；`ctx.ui.select` / `ctx.ui.input`，不传 timeout |
| 宿主队列 | 只在 butler 通道把 ask_user 对话框升级为提问，其余通道与其它对话框保持自动取消 |
| 答复 | `needsYouAnswer` 桥接 → `PiRPCRuntime.respondToExtensionUI`；投递失败即标记 expired，卡片不再挂死 |
| 清理 | abort / daemon 回收 / EOF 时自动 cancel 挂起项并回报 `needsYouClosed` |
| 卡片 | `NeedsYouCard`：选项 + 我自己写 + 跳过；已答复 / 已跳过 / 已失效三态 |
| 主页 | 侧栏新增「主页」tab：需要你（复用同一张卡）、进行中（`botActivities` 里 working 的）、历史汇报（今日 tips）；自动化栏无数据先不渲染 |
| 未做 | 菜单栏 tip 仍跳今日随记，没有改成跳主页（2026-12-07 已补，见 §4.5） |
| bundle | 440,252 B / gzip 124,575 B |

### 4.4 帧率与清理（2026-12-07）

- 死代码：删掉 `Scripts/design-verify.py`（样张已删、门禁未引用）与主页历史项里没人渲染的 `body` 字段。
- 配色：**不迁暖色**。暖色 token 仍只作用域在 `.bui-briefing`，宿主主题与 Swift 的 `--page` / `--canvas` 覆盖不动。
- 帧率（静态优化；headless 虚拟时间下 rAF 不触发，测不到 fps）：
  - `PromptBar`（1104 行）加 `memo`；它的 5 个内联箭头回调改成 `useCallback`；三处 `?? []` 兜底换成模块级常量（每帧新数组会击穿 memo）。
  - `ToolChips` 加 `memo`。
  - 空状态入场去掉逐帧 `filter: blur()`，只留 opacity + transform。
  - `ThinkingState` 的 memo 已撤回：它本身 283 行超过形式验证 260 行上限，不为次要优化去改既有长函数。
- 门禁：20 个测试通过，形式验证 0 error。

### 4.5 菜单栏 tip 跳主页（2026-12-07，M3 收尾）

| 项 | 结果 |
|---|---|
| WebUI 通路 | 新增 `window.CotAgentBridge.selectTab(tab)`；只接受 `messages / contacts / board / home` 四个值，其余忽略 |
| 宿主侧 | `BeautifulAgentWebController.selectTab` 在桥未 ready 时排队，`markReady` 时冲刷；静态弱引用表记录已出现的 Butler 面板（悬浮面板与停靠看板都注册），请求时对所有存活面板下发；面板尚未出现时存成 5s TTL 的待办请求，由第一个出现的面板消费 |
| 动作 | 气泡主按钮由「查看今日随记」改为「打开主页」：dismiss → `ToolbarButlerBotButtonView.openFloatingHome()`（无锚点时回退 `openBoard(.butler)`）→ 请求 home tab；随记降为幽灵次按钮，入口不丢 |
| 测试 | 新增 4 个：请求先于面板到达、过期请求被丢弃、多个存活面板同时收到、bundle 含 `selectTab` |
| 门禁 | 形式验证 24 文件 0 error / 0 warning；48 个测试（3 个 suite）通过 |
| bundle | 440,552 B |
| 未验证 | 真机点击气泡 → 主页的端到端手感（需运行 App） |

### 4.6 M5 结果（2026-12-07）

| 项 | 结果 |
|---|---|
| 文件 | `<agentDir>/agents/butler/SOUL.md`、`MEMORY.md`；首次运行从现有人设与 SQLite 记忆播种（按 `updated_at` 倒序、带日期与 ` · from: `） |
| 写入 | `upsert_memory` / `delete_memory` / 记忆抽取 agent / 人设 bot 全部经文件落盘；App 侧人设写入（设置面板、动作队列 `update_global_persona`、`applyGlobalPersonaToAllBots`）写进 SOUL.md |
| 注入 | 总管提示与每 bot 的 `SYSTEM.md` 用 SOUL.md + MEMORY.md 前 200 行；自选股 / 信源 / 博主 / 播客仍来自 SQLite |
| 历史与撤销 | 新表 `bot_memory_history`（App 库，bot 文件夹之外）；工具栏菜单「撤销上次记忆改动」 |
| 入口 | 工具栏右键菜单：打开 SOUL.md / 打开 MEMORY.md / 撤销上次记忆改动 |
| 测试 | 新增 10 个（行引擎 5、SOUL 1、存储 4）；既有记忆测试全绿 |
| 门禁 | 形式验证 9 文件 0 error / 0 warning；45 个测试（4 个 suite）通过 |
| 未做 | 其它 bot 的 SOUL/MEMORY（先只做总管）；`memory/<topic>.md` 的读写工具；orca 的夜间记忆整理与记忆历史浏览界面 |
| 未验证 | 真机里改 SOUL.md / MEMORY.md 后下一轮对话的端到端效果（需运行 App） |

### 4.7 M4 结果（2026-12-07，群聊 / 会议并行 fan-out）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotEditor/Sources/AI/Features/ButlerMeetingRoomManager+Execution.swift`（无新增源文件；新类型都在该文件内） |
| 并行结构 | 四个串行循环（自定义 bot 被 @、全员例会、直接点名、总管统筹）统一走 `runFanOutBotTurns`：`withTaskGroup` + `addTask { @MainActor in … }`，贵的部分是 `AIService.shared.chat` 的网络 await，main actor 在 await 期间空闲，所以一轮的墙钟从「各 bot 求和」变成「最慢单个 bot」量级；总管收口仍在全部下属结束后串行执行 |
| 发言名单 | `MeetingTurnFanOut.allHandsSpeakers` 预先决定谁发言：保留 `maxSubordinateSpeakers`（显式全员 = 全部，否则 3）、离线非进度 = 2、`guaranteedActiveCount`（前两位 `mustReply`）语义；不再依赖 `reports.count` 动态 `break` |
| 互相可见性 | 并发的 bot 之间**不再互相看见**：`subordinateReports` 传空，`recentGroupChatContext` 改读 fan-out 前拍的 `historySnapshot`；总管收口仍读实时消息并看到全部 reports |
| 贴纸预算 | `StickerTurnState` 值类型取代两个 `inout Int`：`stickerStates(speakerCount:base:)` 按发言顺序给第 i 位预留 i 个槽位，只有前 `2 - 已用` 位能花贴纸，每轮总数 ≤ 2 不变；任务结束按发言顺序 `mergedStickerState` 合并增量，`stickerOnlyCount` 语义不变（纯贴纸回复仍最多 2 次） |
| 顺序 | reports 按发言顺序（`orderedOutcomes` 按 index 排序，不是完成顺序）；本轮 bot 消息在 `messages` 里用 `reorderedMessages` 还原成发言顺序后再持久化，总管收口消息仍排最后 |
| 取消 | fan-out 前 + 每个子任务开头 + 总管收口前都保留 `activeGeneration == generation` / `Task.isCancelled` 判定；generation 已变时不做消息重排 |
| 测试 | `MeetingRoomQualityTests` 追加 3 个纯函数测试：发言名单与上限、贴纸预算分配与合并、reports / 消息按发言顺序还原 |
| 门禁 | `./Scripts/verify.sh --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests ProactiveDispatchTests` 通过 |

已知后续项（本次**未做**）：

- **进度模式下可能重复**。原来靠「后面 bot 能看到前面 bot 说过什么 + 严禁重复原话，否则只回复 [PASS]」来抑制复读；并行后这条链断了，按要求**没有加自动事后去重**。后续如果实测复读明显，再考虑在总管收口后做一次去重 / 合并，或给并发 bot 传入「本轮候选名单 + 各自角度分工」。
- **预先决定名单的代价**。原串行循环按「实际回复数」封顶，某个 bot `[PASS]` 时会顺延到下一位候选；现在按候选前缀封顶，某位 PASS 后本轮回复数可能少一位。
- 墙钟只有量级结论，没有实机实测（需要运行 App + 配置可用模型）。

### 4.8 M2 第一刀结果（2026-12-07，pi + omp 两个方言）

| 项 | 结果 |
|---|---|
| 改动文件 | `PiRPCSession.swift`（方言描述符 + 旁路）、`PiKernelManager.swift`（家族配置 + omp 二进制发现 + 方言感知 `runRPCTurn`）、`Round35AIBackendAndDashboardHeroTests.swift`（追加 4 个测试）；无新增源文件 |
| 方言 | `nonisolated enum PiHarnessDialect { pi, omp }`：`launchArguments(...)` / `requiresReadyHandshake` / `readyEventName` / `promptResultEventName` / `settledEventNames` / `commandsCatalogCommand` / `executableName` 全是纯函数，可单测 |
| pi 不变 | argv 由描述符产出但列表逐项相同（测试钉成字面量）；env、握手、事件解码、`handleIncomingJSON` 一行未改；`PiRPCTurnRequest.dialect` 默认 `.pi`，不改配置即等价于今天 |
| 分流点 | stdout 读循环调用点先过 `handleDialectFrame`（只对 omp daemon 生效，pi 立即返回 false），其余帧照旧进 `handleIncomingJSON` |
| 握手 | `sendCommand` 与 prompt 发送前对需要握手的家族等 `ready`（20ms 轮询 / 20s 超时回收 daemon；daemon 提前退出直接报错） |
| 收口 | `prompt_result`（`status == "error"` → 失败；`agentInvoked == false` → 允许空文本）与 `session_settled`；`agent_end.isTerminal` 起 1.5s 兜底 |
| 配置 | `ai.harness.dialect`（默认 `pi`）、`ai.omp.binaryPath`；`discoverOmpBinary` 照 `discoverPiBinary` 的候选顺序与 mise 扫描 |
| 测试 | pi argv 字面量 + 信号名；omp argv 过滤 + 信号名；omp mock 端到端一轮（ready 前不得收到命令、`prompt_result` 收口）；omp 错误 `prompt_result` 失败 |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests` 退出 0；另跑 `--tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` |
| omp 实测 | 真实 `omp 19.4.7` 走通一轮：`ready` → prompt ack → thinking / text 增量 → `read` 工具帧 → `prompt_result{status:"completed"}` → `session_settled`；首轮模型响应 `message_end.duration` ≈ 1.57s |

第一刀**未做**（后续项）：

- `AgentHarnessSession` protocol 抽象（现在仍是 `PiRPCRuntime` + 调用点分流）。
- omp 的 `--no-builtin-tools` 等价物（`--no-tools` 会连扩展一起关掉，NEWS 通道暂时仍暴露 omp 内置工具）；`--no-mcp` 等价物（`--only-mcp` 需要服务器名）也未接。
- omp 审批（`--approval-mode` / `--auto-approve`）、子 agent、会话命令（`open_session` / `resume` / `branch` / `navigate_tree`）。
- omp 的提问（`ask_user` / `extension_ui_request`）往返。
- `rpc_chunk` 重组（`ready` 报 `maxFrameBytes` 1 MiB，超大帧暂不重组）。
- `discoverPiBinary` / `discoverOmpBinary` 现在是两份同形状实现，第一刀不合并以保证 pi 路径不动。
- omp 侧 provider / model 映射：App 合成的 `cot-gw-*` provider id 会让 omp 直接退出，omp 只传 `--model`，模型需在 omp 自己的配置里存在。

### 4.9 M2 第二刀结果（2026-12-07，daemon 空闲回收）

| 项 | 结果 |
|---|---|
| 改动文件 | `PiRPCSession.swift`（纯判定 + 一次性计时器 + 挂点）、`Round35AIBackendAndDashboardHeroTests.swift`（追加 2 个测试）、`plan.md`；无新增源文件 |
| 纯判定 | `nonisolated enum PiDaemonIdleReclaim`：`defaultIdleThresholdSeconds = 300`、`minimumRecheckSeconds = 0.5`、`Snapshot`（空闲时长 / daemon 是否在跑 / 是否有在飞 turn / 是否有挂起提问 / 是否有待处理响应）与 `shouldReclaim(_:idleThresholdSeconds:)`，无定时器、无进程、无 actor 状态 |
| 不回收条件 | daemon 已退出；有在飞 turn（`activeTurns` 有条目或 `daemon.isRunningTurn`）；有挂起的 `extension_ui_request`（提问会阻塞 agent）；有待处理的命令响应；空闲未达阈值 |
| 调度 | 每通道一个一次性 `Task` + `Task.sleep`，无常驻轮询：新一轮 `runTurn` 入口 / 每次 `sendCommand` 标忙并取消旧计时器；`runTurn` 离开、turn 收口（`completeTurnNormally` / `finishTurn` / `cancelActiveTurn`）、`sendCommand` 返回时标闲并重新武装；回收走既有 `terminateDaemon`（pending 响应、挂起提问、stdout/stderr 任务一并收尾）；计时器到点时若通道安静但未达阈值，只补等剩余窗口 |
| 阈值 | `TimeoutPolicy.idleReclaimSeconds`，默认取 `PiDaemonIdleReclaim.defaultIdleThresholdSeconds`（300s），不在别处写魔法数 |
| pi 不变 | argv、握手、事件解码、`handleIncomingJSON`、同通道取消上一轮的语义一行未改；daemon 被回收后下一轮 `ensureDaemon` 照旧自动拉起 |
| 测试 | 纯判定 5 类（空闲达标回收 / 在飞 turn / 挂起提问 / 待处理响应 / daemon 已退出不重复回收）+ 阈值边界；端到端：0.4s 阈值下一轮结束后 daemon 被回收，下一轮自动重新拉起并跑通 |
| 门禁 | 形式验证自测 27/27、`mode=diff files=3 errors=0 warnings=0 (clean)`；99 个测试（7 个 suite）通过，`** TEST SUCCEEDED **`，exit 0 |
| 未验证 | 真实 App 里 300s 默认阈值的实际回收时刻未跑（只跑过 0.4s 阈值的端到端）；`pi` / `omp` 真实二进制未回归 |
| 已知警告 | `PiRPCSession.swift` 涨到约 2109 行，触发 SwiftLint `file_length` warning（阈值 2000），不卡门禁；「不新增源文件」约束下 M2 还会继续往这个文件加内容，留到 protocol 抽象时一起处理（不动 `.swiftlint.yml` 阈值） |

### 4.10 M4(b) 前置结果（2026-12-07，同通道多 bot 并发）

**实测结论：B —— 单 daemon 真并发不可行，改为「通道 + 会话槽位」多开 daemon。**

| 项 | 结果 |
|---|---|
| 改动文件 | `PiRPCSession.swift`、`Round35AIBackendAndDashboardHeroTests.swift`（追加 5 个测试）、`plan.md`；无新增源文件 |
| pi 实测 | 临时探针（`PI_CODING_AGENT_DIR` + 自定义 provider 指向本地慢速流式假模型，跑完即删）：第一个 prompt 流式期间发第二个 → `{"success":false,"error":"Agent is already processing. Specify streamingBehavior ('steer' or 'followUp') to queue the message."}`；带 `streamingBehavior` → `success:true, data.disposition:"queued"`，但模型请求严格串行（#2 在 #1 结束后才发出，#3 在 #2 结束后），整轮只有 1 个 `agent_start` / `agent_end` / `agent_settled` |
| pi 源码 | `agent-session.js` `_preparePrompt`：`isStreaming` 且无 `streamingBehavior` 直接 throw；`rpc-mode.js` `case "prompt"` 全程只有一个 `session` 对象，`abort` 是 `session.abort()`（会话级，无法只停一个 turn） |
| 帧关联 | pi 全部帧键集合只有 `aborted / assistantMessageEvent / command / data / error / followUp / id / message / messages / steering / success / toolResults / type / usage / willRetry`——`id` 只出现在 `response`（命令 ack）上，`turn_start` / `turn_end` 只有 `type`，**流事件没有任何 turn / prompt id** |
| omp 实测 | 同样拒绝：`"Agent is already processing. Use steer() or followUp() to queue messages, or wait for completion."`，并额外发一条 `prompt_result{status:"error", agentInvoked:false}`；`prompt_result` 带 command id，但 `message_update` / `tool_*` 只有 `messageId`，仍无法把流事件归到具体 turn |
| 多 daemon 实测 | 两个 pi 进程各自 session dir 同时跑一轮：2 个模型请求同时在飞（maxConcurrent=2），各自 `agent_settled`，互不影响（共用 session dir 也能跑通，但为隔离历史仍按槽位分目录） |
| 方案 | daemon 键 = `PiDaemonKey(channel, slot)`；slot `0` 是通道主 daemon（默认路径），slot `>= 1` 是显式 opt-in 的额外 daemon |
| opt-in | `PiRPCTurnRequest.concurrentSlot: Int?`（默认 `nil` = 今天语义；`<= 0` 直接报错）；`TimeoutPolicy.maxConcurrentSlotDaemons`（默认 4，超限报 503）。既有调用点一个字没改 |
| 隔离 | slot 的 session 目录 `sessions/rpc-<channel>-s<slot>`、系统提示文件 `runtime/<channel>-s<slot>-system.md`（并发轮不会互相覆盖动态提示）；`COT_CHANNEL` 仍是 channel rawValue |
| 复用解码 | `handleIncomingJSON` 拆成 dispatcher + `decodeTurnEvent` + 每帧一个聚焦小函数（`handleMessageStartFrame` / `handleMessageUpdateFrame` / `handleThinking*` / `handleText*` / `handleToolStart|Update|EndFrame` / `handleMessageEndFrame` / `handleAgentEndFrame` / `handleResponseFrame`），全部按 daemon key 生效；主 daemon 走 `handleIncomingJSON(channel:daemonID:json:)`，slot 走 `handleSlotFrame(key:daemonID:json:)`，**两条路径共用同一批解码函数**，写回点与原实现逐条对齐 |
| 状态 | `daemons` / `activeTurns` 主字典保留（`handleIncomingJSON` 入口与 `pendingExtensionUI` 语义不变），新增 `slotDaemons` / `slotTurns`；`pendingResponses` / `promptCommands` 条目带 key，响应按 id + key 双重匹配 |
| 回收 | `lastDaemonActivityUptime` / `idleReclaimTasks` 改成按 key：每个 daemon 各自计时；快照里的在飞 turn / 挂起提问 / 待处理响应都按 key 判定，纯判定 `PiDaemonIdleReclaim` 未改 |
| abort / reset / shutdown | `abort(channel:)` 只动主 daemon（语义不变）；新增 `abort(channel:slot:)` / `resetSession(channel:slot:)` 只动目标槽位；`shutdownAll()` 收掉主 daemon + 全部 slot daemon；slot 回收 / EOF **不会**取消主 daemon 的提问 |
| 测试 | 追加 5 个：两个并发 slot 互不取消且响应不串线（各自文本 / 工具事件 / 结果只进自己的 turn，两个 daemon 都没收到 `abort`，外来 id 的诱饵响应不结算任何人）；并发下只回收安静的 slot、在飞 slot 存活并正常收口；默认路径仍取消上一轮且发出 `abort`；槽位预算超限报错；`concurrentSlot` 默认 `nil` |
| 门禁 | 形式验证自测 27/27、`mode=diff files=2 errors=0 warnings=0 (clean)`；104 个测试（7 个 suite）通过，`** TEST SUCCEEDED **`，exit 0 |
| 未验证 | 真实 `pi` / `omp` 二进制未跑并发回归（并发测试用 mock daemon）；omp 槽位的 `prompt_result` 收口只走了代码路径未实测；300s 默认回收阈值未实测 |
| 已知后续项 | ① slot daemon 上的提问（`extension_ui_request` / Needs-you）本刀**不做**，直接 headless cancel，后续要把 `pendingExtensionUI` 也 key 化；② 子 agent / 审批（omp `--approval-mode`）在 slot 上未接；③ slot 目前是调用方给的稳定整数，M4(b) 接入时由会议 / 群聊按 bot 分配；④ `AgentHarnessSession` protocol 抽象仍未做（现在仍是 `PiRPCRuntime` + 调用点分流）；⑤ `PiRPCSession.swift` 继续变长，SwiftLint `file_length` warning 仍在（不卡门禁） |

### 4.11 M4(b) 第二刀结果（2026-12-07，槽位 daemon 的提问进同一个 Needs-you 队列）

| 项 | 结果 |
|---|---|
| 改动文件 | `PiRPCSession.swift`、`Round35AIBackendAndDashboardHeroTests.swift`（追加 5 个测试 + 1 个提问 mock）、`ProactiveDispatchTests.swift`（追加 1 个测试）、`plan.md`；无新增源文件；`CotButlerManager` / WebUI / M4 并行 / M5 一行未动 |
| 状态 key 化 | `pendingExtensionUI` 从 `[String: (channel, daemonID)]` 改成 `[String: PendingExtensionUIEntry]`（`key` / `daemonID` / `daemonRequestID` / `onEvent`）：每条挂起提问归属唯一 daemon key，字典键是宿主侧 request id |
| 升级规则 | `handleExtensionUIDialog(key:daemon:requestID:method:json:)` 主 daemon 与槽位 daemon 共用同一套：仍是 `.butler` 通道 + 有在飞 `ask_user`（`turn.inFlightAskUser`）才升级成宿主提问；其余（无在飞 `ask_user` / 非 butler / daemon id 不匹配）照旧无头 cancel。`handleSlotFrame` 不再自己 cancel，改走同一个 handler |
| 宿主 id | `PiDaemonKey.needsYouRequestID(_:)`：slot 0 原样返回 Pi 的 raw id（主路径字节不变），slot ≥ 1 返回 `<raw>#slot<slot>`。两个 daemon 分配同一个 raw id 也不会在同一个队列里撞车 |
| 答复路由 | `respondToExtensionUI(requestID:)` 按宿主 id 取条目 → `daemon(for: entry.key)` + `daemon.id == entry.daemonID` + 进程在跑 → 用 `entry.daemonRequestID` 写回 `extension_ui_response`；条目不存在 / daemon 已换 / 已退出 → 返回 `false`，宿主把卡片标 expired |
| 取消路径 | `abort(key:)` / `resetSession(key:)` / `terminateDaemon(key:)` / `handleDaemonEOF(key:)` 一律 `cancelPendingExtensionUI(for: key)`：只释放本 key 的提问（写回本 daemon 的 cancel + 发 `.needsYouClosed`），兄弟槽位与主 daemon 的提问不受影响；`shutdownAll()` 按 key 遍历，同样只关各自的 |
| 空闲回收 | 快照 `hasPendingExtensionUI` 改成按 key 判定（去掉 `key.isMain &&`）：有挂起提问的 key 不会被回收；回收一个 key 只释放它自己的提问。`PiDaemonIdleReclaim` 纯判定未改 |
| 队列侧 | `CotButlerManager` 无需改动：`needsYouStates` / `recordNeedsYouRequest` / `answerNeedsYou` 本来就按 request id，槽位限定 id 天然跨槽位唯一，答复把 id 交给 runtime 后按「键 + request id」回到对应 daemon；投递失败仍标 expired |
| 行为差异（需确认） | ① `resetSession(key:)` 现在会释放本 key 的挂起提问（原来 reset 不释放提问，主 daemon 复位后卡片可能一直挂着）；② 取消时的 `.needsYouClosed` 改用条目里保存的 `onEvent`，turn 已不在也能通知（原来 turn 不在就不发）。两者都朝「卡片不挂死」方向，主 daemon 提问的升级规则 / id / 答复路由不变 |
| 测试 | 追加 6 个：宿主 id 映射（主 daemon 原样 / 两个槽位互不相同）；槽位 `ask_user` 升级进队列且答复回到自己的 daemon（主 daemon 未被拉起）；两个槽位同时挂起、同一 raw id、答复不串线（各自 daemon 的命令日志只含自己的答案）；一个槽位 abort 只关自己的提问（兄弟槽位与主 daemon 的提问仍在、仍可答复、其 daemon 未收到 cancel）；回收安静的槽位不影响另一槽位的挂起提问；默认路径 id 仍为 raw id，且无在飞 `ask_user` 的对话框在主 daemon 与槽位上都仍是无头 cancel。队列侧：槽位限定 id 与主 daemon 提问同进一个队列、互不覆盖、投递失败 expired |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证自测 27/27、`mode=diff files=3 errors=0 warnings=0 (clean)`、全文 0 处 `[ERROR]`；111 个测试（7 个 suite）通过，`** TEST SUCCEEDED **` |
| 未验证 | 真实 `pi` / `omp` 二进制未跑（提问测试用 mock daemon）；`concurrentSlot` 目前仍只有测试在设置，生产侧（群聊 / 会议）尚未接线，因此「群聊 / 会议里的 bot 提问」还没有真实链路；300s 默认回收阈值未实测 |
| 后续项 | ① 会议 / 群聊按 bot 分配槽位并接线（`ButlerMeetingRoomManager+Execution` 本刀未动）；② 卡片上区分「哪个 bot / 槽位在问」需要 `ButlerNeedsYouPayload` + WebUI 改动，本刀不做（宿主 id 已足够路由）；③ omp 的 `ask_user` 往返仍未接；④ `AgentHarnessSession` protocol 抽象仍未做；⑤ `PiRPCSession.swift` 继续变长，SwiftLint `file_length` warning 仍在（不卡门禁） |

### 4.12 M4(b) 第三刀结果（2026-12-07，会议 / 群聊 bot 走 harness）

| 项 | 结果 |
|---|---|
| 改动文件 | `ButlerMeetingRoomManager+Execution.swift`、`ButlerMeetingRoomManager.swift`、`PiKernelManager.swift`、`CotButlerManager.swift`、`CotLocalDatabase.swift`、`MeetingRoomQualityTests.swift`（追加 4 个测试 + 1 个 mock daemon）、`plan.md`；无新增源文件；WebUI / `BeautifulAgentUI.html` / M5 / 频控 / DND / 层级语义 / `handleIncomingJSON` / `PiHarnessDialect` / ready 门 / 空闲回收 / 槽位提问语义一行未动 |
| 接线 | `generateUnifiedBotReply` 先问 harness，再走原来的 `AIService.shared.chat`；`PiKernelManager.runRPCTurn` 新增 `concurrentSlot: Int? = nil`（默认 nil，既有 3 个调用点字节不变），会议侧统一走 `channel: .butler` + 槽位 daemon；会话键 `meeting:<activeSessionID>:bot:<botID>`（同一 bot 复用自己那条 warm daemon） |
| 走 harness / 兜底判定 | 纯函数 `MeetingHarnessRouting.shouldUseHarness(isEnabled:isAvailable:hasEndpointProfile:slot:)`：开关关 / 没有可用 harness 二进制（`PiKernelManager.canRunRPC`）/ 没有 endpoint profile / 没有槽位（超预算）→ 一律不尝试，直接回落 AIService；harness 本轮抛错、`aborted`、空文本、必须回答却仍 `[PASS]` → 也回落 AIService；AIService 再失败才走既有离线兜底。**任何情况下这一轮都不会失败** |
| 槽位分配 | `runFanOutBotTurns` 按发言顺序一次性算 `MeetingHarnessRouting.slots(speakerCount:)`（1 起，预算 = `TimeoutPolicy.default.maxConcurrentSlotDaemons` = 4），一轮内固定不变；超预算的 speaker 拿 `nil` → AIService。总管收口这种独立轮拿 `standaloneSlot()`（= 1） |
| 流式与指令 | harness 的 `.textDelta` / `.textEnd`（runtime 已按 block 累积）与 AIService 的 partial 共用同一个 `pushStreamingPreview`（`stripDirectivesForLiveDisplay` + 0.08s 节流 + 占位消息写入 + `speaking` 状态）；harness 返回的原始文本原样交给 `finalizeBotReplyMessage`，`[PASS]` / 贴纸 / 情绪解析、贴纸预算、receipts、`historySnapshot`、`activeGeneration` 取消语义、M4 消息顺序全部未改；必须回答却 `[PASS]` 时在 harness 上重试一次（沿用同一句纠正提示） |
| 提问进队列 | harness 的 `.needsYou` 走 `CotButlerManager.recordNeedsYouRequest`（进同一个 Needs-you 队列，槽位限定 id 天然唯一），`.needsYouClosed` 走新抽出的 `expireNeedsYou(requestID:)`（原来内联在 `handlePiStreamEvent` 里的同一段逻辑，语义不变） |
| 开关 | `butler.meetingBotsUseHarness`（默认 true）+ `ButlerMeetingRoomManager.usesHarnessForBotTurns`；关掉即强制 AIService。**目前只有持久化开关，没有设置面板入口** |
| 测试 | 追加 4 个：① 槽位按发言顺序稳定且不超预算 + 四种回落原因逐条判定；② mock `pi --mode rpc` daemon 跑通一整轮（daemon 日志里确有会议上下文 prompt、slot=1、收到 `textDelta`、预览被清洗、原始指令保留且 `BotReplyDirectiveParser.parse` 仍解析出贴纸）；③ 不可用 / 本轮报错 / 超预算 / 强制 AIService 四种情况都回落且本轮有回复；④ harness 回复的 `[PASS]` 保留、必须回答时只重试一次且带上纠正提示、槽位提问进队列并在 daemon 关闭后 expired |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证自测 27/27、`mode=diff files=6 errors=0 warnings=0 (clean)`、全文 0 处 `[ERROR]`；115 个测试（7 个 suite）通过，`** TEST SUCCEEDED **` |
| 未验证 | 真实 `pi` / `omp` 二进制没跑（harness 测试用 mock daemon）；真实会议里的工具调用（读记忆 / 搜文档 / `editor_action`）与提问往返没有端到端实测；harness 轮目前**不写 `AnalyticsManager` 用量**（AIService 路径会写）；`cot-tools.ts` 的工具事件在群聊里没有任何呈现 |
| 后续项 | ① 提问卡片上区分「哪个 bot / 哪个槽位在问」（需 `ButlerNeedsYouPayload` + WebUI 改动）；② 工具 / 思考事件在群聊消息上的呈现（现在只吃文本增量）；③ 设置面板里给 `usesHarnessForBotTurns` 一个开关；④ harness 轮补 `recordAIUsage`（feature `meeting_<botID>`）；⑤ 会议 bot 目前共用 `.butler` 通道的槽位预算，与总管私聊主 daemon 互不取消，但预算被会议占满时其它 slot 调用方会拿 503；⑥ `AgentHarnessSession` protocol 抽象仍未做；⑦ `PiRPCSession.swift` / `ButlerMeetingRoomManager+Execution.swift` 继续变长，SwiftLint `file_length` warning 仍在（不卡门禁） |

### 4.13 M4(b) 收尾结果（2026-12-07，设置开关 + harness 用量 + 提问者）

| 项 | 结果 |
|---|---|
| 改动文件 | `AIBotsSettingsView.swift`、`ButlerMeetingRoomManager.swift`、`ButlerMeetingRoomManager+Execution.swift`、`CotButlerManager.swift`、`WebUI/beautiful-agent/src/{types.ts,primitives/NeedsYouCard.tsx,styles.css}`、`CotEditor/Resources/BeautifulAgentUI.html`（重建）、`ProactiveDispatchTests.swift`（追加 3 个）、`MeetingRoomQualityTests.swift`（追加 2 个）、`plan.md`；无新增源文件；M5 / 频控 / DND / 层级语义 / `handleIncomingJSON` / 方言 / ready 门 / 空闲回收 / 槽位预算语义一行未动 |
| 设置开关 | `AIModelsSettingsView`（模型 / 网关面板）「Pi 内核底座」下新增一行「会议 / 群聊 Bot 走 Pi 内核」+ 小开关：状态读 `ButlerMeetingRoomManager.shared.usesHarnessForBotTurns`，`onChange` 写回同一属性（DB 键 `butler.meetingBotsUseHarness`，默认 true）；profile 切换时 `reload()` 重新读回。13pt 文本、无图标、无小字解释、无 hover 动效 |
| harness 用量 | `runHarnessBotReply` 在**每一次** harness 调用返回后补记一条：`feature = meeting_<botID>`（与 AIService 路径同一个 key）、`model = configuration.model`（daemon 实际跑的模型）、`provider = "Pi RPC · <endpoint label>"`、`latencyMs` 实测、`success = !(aborted \|\| 空文本)`。**harness 结果里没有 token 数据**（`PiAgentRunResult` 只有 text / thinking / steps / toolNames / aborted），因此 in / out token 用 `AINextTokenPredictor.estimateTokens` 从 `system + user prompt` 与 `reply + thinking` 估算——与总管自己 Pi RPC 路径的记账方式一致，不破坏统计口径。AIService 路径一行未改；harness 抛错（没有结果）不记账。记账走新的 `harnessUsageRecorder` seam（生产写 `AnalyticsManager`，测试注入捕获） |
| 提问者 | `ButlerNeedsYouPayload` 新增三个**可选**字段 `askerBotID` / `askerName` / `askerSlot`（默认 nil，合成 Codable 对缺键用 `decodeIfPresent`，旧 payload 与旧 `[AppliedActionReceipt]` 数组 JSON 仍可解码）；`recordNeedsYouRequest` 新增三个默认 nil 入参，总管自己的调用点字节不变；会议侧 `recordHarnessNeedsYou(question, bot:, slot:)` 传入 bot id / 显示名 / 槽位。WebUI `NeedsYouCard` 在标题行渲染 `bf-ask-by`（如「周报搭档 · 槽位 2」），字段缺失时**不渲染任何标签** |
| 测试 | 追加 5 个：① 带提问者的 payload 往返 + 旧 payload（无新字段）仍可解码且 asker 全 nil + `[]` 仍 nil；② 提问者进 `pendingNeedsYouPayloads()` 并落库，总管自己的提问不带 asker；③ bundle 含 `bf-ask-by` / `askerName` / `askerSlot`，且 `dismissProactiveCard`、「已连接 Pi 内核」、火花 SVG、四个 emoji 仍为 0，`requestAnimationFrame` / `backgroundWorkers` / `showEffort:!1` 仍在；④ harness 轮补记用量（成功 1 条、`[PASS]` 重试 2 条、aborted 记 1 条 `success=false` 且本轮仍回落有回复）；⑤ 开关持久化（同一 DB 新 manager 读回）+ 关闭后 `shouldUseHarness` 为 false + 设置面板源码确实双向绑定该属性 |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证自测 27/27、`mode=diff files=11 errors=0 warnings=0 (clean)`、全文 0 处 `[ERROR]`；WebUI typecheck 通过；120 个测试（7 个 suite）通过，`** TEST SUCCEEDED **` |
| 未验证 | 真实 `pi` / `omp` 二进制没跑（用量测试用注入的 recorder + mock runner）；设置面板的 SwiftUI 开关本身没有 UI 交互测试（验证的是属性读写 / 持久化 / 路由判定 + 源码绑定断言）；harness 抛错那一轮不产生用量记录（没有结果可记）；token 是估算值，不是上游真实计费；提问卡片只做了 bundle 标记断言，没有真实浏览器渲染截图 |
| 后续项 | ① 工具 / 思考事件在群聊消息上的呈现（现在只吃文本增量）；② omp 的 `ask_user` 往返仍未接；③ 会议 bot 与总管私聊共用 `.butler` 通道的槽位预算，预算被会议占满时其它 slot 调用方会拿 503；④ 上游若给 harness 回真实 token 用量，可把估算换成实测；⑤ `AgentHarnessSession` protocol 抽象仍未做；⑥ `PiRPCSession.swift` / `ButlerMeetingRoomManager+Execution.swift` 继续变长，SwiftLint `file_length` warning 仍在（不卡门禁） |

### 4.14 M2 核心结果（2026-12-07，`AgentHarnessSession` protocol 抽出）

| 项 | 结果 |
|---|---|
| 改动文件 | `PiKernelManager.swift`（protocol 声明 + `runRPCTurn` 新增 `harness:` 入参）、`PiRPCSession.swift`（conformance extension，+4 行）、`ButlerMeetingRoomManager.swift`（注入句柄 + 面向 protocol 的 runner 工厂）、`MeetingRoomQualityTests.swift`（追加 1 个测试 + 1 个 stub session）、`Round35AIBackendAndDashboardHeroTests.swift`（追加 1 个测试）、`plan.md`；无新增源文件；M5 / 方言 / ready 门 / 空闲回收 / 槽位预算 / 槽位提问 / 并行 fan-out / WebUI / bundle 一行未动 |
| protocol | `AgentHarnessSession`（`Sendable`）声明在 `PiKernelManager.swift`，方法集按运行时**现状**收敛，全部 `async`、全部用既有类型：`runTurn(_:onEvent:)`、`abort(channel:)`、`abort(channel:slot:)`、`resetSession(channel:forceAbort:)`、`resetSession(channel:slot:forceAbort:)`、`shutdownAll()`、`hasWarmDaemon(channel:)`、`hasWarmDaemon(channel:slot:)`、`respondToExtensionUI(requestID:value:confirmed:cancelled:)` |
| 与 §3.2 原定签名的差异 | §3.2 写的是「事件流 + runTurn / abort / reset / setModel / setThinkingLevel」。**没有 `setModel` / `setThinkingLevel`**：运行时今天不存在这两个方法，模型与思考级别是每轮 `PiRPCTurnRequest` 的字段（`modelID` / `thinkingLevel`），daemon 侧的热切由 `prepareTurn` 内部发 `set_model` / `set_thinking_level` 完成。要凑这两个签名就得给运行时加新行为，违反「本刀纯结构改造、行为零变化」，所以按现状收敛 |
| conformance | `extension PiRPCRuntime: AgentHarnessSession {}` 写在 `PiRPCSession.swift`（actor 结束后 4 行，含一行注释）；actor 的隔离同步方法直接满足协议里的 `async` 要求，`PiRPCSession.swift` 2544 → 2548 行 |
| 消费方 | ① `PiKernelManager.runRPCTurn` 新增 `harness: (any AgentHarnessSession)? = nil`（默认 nil → `PiRPCRuntime.shared`），既有 3 个调用点（`CotButlerManager` ×2、`AIHotNewsService`）字节不变；② `ButlerMeetingRoomManager` 新增可注入句柄 `harnessSession: any AgentHarnessSession`（默认 `PiRPCRuntime.shared`，`didSet` 让默认 runner 跟随句柄）+ `makeHarnessTurnRunner(session:kernel:)`（`kernel` 默认 `.shared`），`liveHarnessTurnRunner` 现在由该工厂产出 |
| 测试 | 追加 2 个：① 会议侧注入一个**非 `PiRPCRuntime`** 的 `StubHarnessSession`（file-scope actor，不 spawn 任何进程），走真实的 `PiKernelManager.runRPCTurn` 请求组装 + runner 工厂跑完一整轮，断言回复、清洗后的流式预览、原始指令保留、用量记账，以及句柄确实不是 `PiRPCRuntime`；② `PiRPCRuntime` 以 `any AgentHarnessSession` 存在跑通 mock `pi --mode rpc` daemon 一轮（`text` / `toolNames` / `settled`），并逐个走 abort / reset / respondToExtensionUI / shutdown / hasWarmDaemon |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证自测 27/27、`mode=diff files=5 errors=0 warnings=0 (clean)`、全文 0 处 `[ERROR]`；WebUI 未改动（typecheck 跳过）；122 个测试（7 个 suite）通过，`** TEST SUCCEEDED **`。补完本节 plan.md 后再跑 `--quick`：`mode=diff files=6 errors=0 warnings=0 (clean)` |
| 未验证 | 真实 `pi` / `omp` 二进制没跑（stub session + mock daemon）；stub session 只覆盖一整轮文本流，不覆盖工具事件 / 提问往返 / 槽位预算；`harnessSession` 只在测试里被替换过，生产路径从未替换句柄；`harness:` 入参的默认值路径（nil → `PiRPCRuntime.shared`）靠既有测试全绿间接覆盖，没有单独断言 |
| 后续项 | ① `CotButlerManager` 的 `respondToExtensionUI` 与终止时的 `shutdownAll` 仍直连 `PiRPCRuntime.shared`，没进句柄；② 若上游真要会话级 `setModel` / `setThinkingLevel`，需先给运行时加行为再进 protocol；③ 会议 / 群聊按 bot 分配槽位仍未接线；④ `PiRPCSession.swift` 的 SwiftLint `file_length` warning 仍在（不卡门禁） |

### 4.15 M2 剩余 A 结果（2026-12-07，omp 成为真正可用的第二个家族）

| 项 | 结果 |
|---|---|
| omp 提问往返实测（`omp` 19.4.7，临时探针跑完即删） | ① **帧形状与 pi 同形**：`extension_ui_request` = `{type, id(字符串), method, title, options, placeholder}`，答复 `extension_ui_response` = `{type, id, value｜confirmed｜cancelled}`；答复未知 id 被 omp 静默忽略（晚到的答复无害）。② **现行 argv 的 `--no-ui` 让 `ctx.hasUI === false`，`ask_user` 一帧都不发**（探针 stderr：`hasUI=false hasUiObj=true` → 直接返回）；去掉 `--no-ui` 后 `hasUI=true` 并正常发 `select` / `input`。③ omp 的 `tool_execution_start` **带 `toolCallId` / `toolName` / `args`**（与 pi 相同；早期「tool_* 只有 messageId」的结论不成立，`messageId` 只是 message_* 帧的附加字段）。④ **但 omp 的扩展工具不是一等工具**：`get_state.dumpTools` 只有 11 个内置工具（`read bash edit eval glob grep task wait todo web_search write`），模型通过内置 `eval` 桥调用（`await tool.ask_user({...})`），外层 `toolName` 是 `eval` → 宿主按 `toolName == "ask_user"` 归属会**全部落空**。⑤ omp 还会发非对话框的 `extension_ui_request`（`setWidget` / `notify` / `setStatus` / `set_editor_text` / `setTitle`）以及**对话框被中止 / 超时时的 `method:"cancel"` + `targetId` 通知**（宿主不处理就会卡片挂死）。⑥ 挂起期间：第二个 prompt 会被接受并再弹一个 id 不同的对话框（可并存）；`abort` 对**命令处理器**里弹出的对话框无效，对**工具**对话框由 omp 自己 resolve 并发 `cancel` 通知 |
| 提问实现（同一套 key 化队列） | ① `PiHarnessDialect.launchArguments` 新增 `allowsHostDialogs:`（`spawnDaemon` 传 `key.channel == .butler`）：omp butler 不再传 `--no-ui`，NEWS 仍无头；② `PiHarnessDialect.isAskUserToolCall(toolName:args:)`：pi 仍只看 `toolName == "ask_user"`，omp 额外认「外层工具参数里出现 `ask_user`」（eval 桥），`handleToolStartFrame` 改走它 → `inFlightAskUser` 在 omp 上也有内容；③ 升级规则 / `pendingExtensionUI` key 化 / 宿主 id（主 daemon raw、槽位 `<raw>#slot<slot>`）/ `respondToExtensionUI` 答复路由**一行未改**，omp 直接复用；④ `handleDialectFrame` 新增 omp 专属 `extension_ui_request` + `method == "cancel"` 分支 → `handleDialectDialogCancel` 只关卡片（发 `.needsYouClosed`）、**不写回包**；其它 method 原样落到共享对话框处理。pi 路径行为不变 |
| 模型 / provider 映射 | omp argv **不再传 `--model`**：实测未知 `--model` 会让 omp **启动即退出**（stderr `Model "X" not found`），已知 id 则是**模糊匹配**（可能静默跑别的模型）；`--provider` 在 19.4.7 上被忽略、不退出（与早期结论不同）。改为 ready 之后 `get_available_models` → `PiHarnessDialect.resolveModel(providerID:modelID:in:)`（精确 `provider/id` 优先 → 精确 `id` → 同 id 多 provider 时优先请求的 provider）→ `set_model {provider, modelId}`；解析不到或 `set_model` 失败 → **明确抛 400**（「omp 未配置模型「X」…」），不再 respawn 重试、不再静默跑默认模型。实测 `set_model` 未知 provider/model 返回 `success:false` 且**进程存活**。pi 的 `--provider` + `--model` 传法与 `prepareTurn` 的热切 / 回收逻辑一行未动 |
| NEWS 内置工具收窄 | **找到等价做法**：`omp --tools <名字列表>`（不能加 `--no-tools`：与 `-e` 冲突直接报 `Error: --no-tools cannot be combined with --extension, -e, --hook, or --trusted-extension`）。实测 `--tools <12 个 Cot 工具名>` → `get_state.dumpTools` 恰好是这 12 个 + omp 恒定保留的 `report_issue`，内置 `bash` / `read` / `edit` / `eval` / `task` 全部消失。因此 NEWS 在 omp 上传 `--tools PiCotToolsExtension.toolNames.joined(",")`（新增 `PiCotToolsExtension.toolNames`，12 个名字，测试断言与 TS 源码里的 `name: "x"` 一致）。**缺口 / 风险**：omp 对 `--tools` 里的未知名字**启动即退出**（实测旧版 `cot-tools.ts` 没有 `ask_user` 时报 `Unknown tool in --tools: ask_user`）；App 侧每轮先 `syncWorkspace()` 重写扩展，正常不触发；万一同步失败，表现为 ready 握手前的显式退出（502），不会静默挂住 |
| 句柄化（两处直连） | ① `CotButlerManager` 新增可注入 `harnessSession: any AgentHarnessSession`（默认 `PiRPCRuntime.shared`），`answerNeedsYou` 改走 `self.harnessSession.respondToExtensionUI(requestID:value:confirmed:cancelled:)`（语义不变：投递失败仍标 expired）；② `PiKernelManager` 新增同默认值的 `harnessSession` + `shutdownHarnessForTermination()`，终止 observer 由 `Task.detached { await PiRPCRuntime.shared.shutdownAll() }` 改为 `Task { @MainActor in await self?.shutdownHarnessForTermination() }`。`abortRPCTurn` / `resetRPCSession` / `shutdownRPCDaemons` 按范围未动 |
| 改动文件 | `PiRPCSession.swift`（方言描述符 + 运行时）、`PiCotToolsExtension.swift`（`toolNames`）、`PiKernelManager.swift`（句柄 + 终止路径）、`CotButlerManager.swift`（句柄）、`Round35AIBackendAndDashboardHeroTests.swift`（更新 1 个 + 追加 7 个 + 1 个 mock omp daemon）、`ProactiveDispatchTests.swift`（追加 1 个 + 1 个 stub session）、`plan.md`；无新增源文件；M5 / 会议并行 / 槽位预算 / 空闲回收 / `handleIncomingJSON` / WebUI / bundle 一行未动 |
| 测试 | 追加 8 个：① 纯函数——模型解析（`provider/id` 优先 / 裸 id / 同 id 多 provider / 未知 / 空）与 `isAskUserToolCall`（pi 只认工具名、omp 认 eval 桥）；② NEWS 收窄列表与 TS 源码注册名一致且不含 `bash` / `read`；③ mock omp daemon 走完整往返：eval 桥的 `ask_user` 升级进队列（宿主 id = raw id）、答复按 daemon 自己的 id 写回、命令日志里有 `get_available_models` + `set_model`、argv 里既无 `--model` 也无 `--no-ui`；④ omp 自己丢对话框（`cancel` + `targetId`）时卡片被关且**宿主不写回包**、之后答复返回 `false`；⑤ 无在飞 `ask_user` 的对话框在 omp 上仍是无头 cancel；⑥ omp 目录里没有该模型时本轮**明确抛错**且**没有提交 prompt / set_model**；⑦ `PiKernelManager.shutdownHarnessForTermination()` 走注入句柄；⑧ `answerNeedsYou` 走注入句柄（投递成功 answered / 投递失败 expired / 空答复按取消投递）。既有 `ompDialectFiltersPiOnlySwitchesAndDeclaresItsHandshakeSignals` 按新 argv 更新（omp 去掉 `--model`；butler 无 `--no-ui`；NEWS 带 `--tools`），既有 mock omp daemon 补上 `get_available_models` 响应 |
| 门禁 | `./Scripts/verify.sh --quick`：自测 27/27、`mode=diff files=6 errors=0 warnings=0 (clean)`。完整门禁**在既有测试 `MeetingRoomQualityTests.meetingHarnessSwitchPersistsAndGatesRouting()` 上挂住**（详见下一行），把该测试单独 `-skip-testing` 后同一组 suite 全绿：`xcodebuild test … -only-testing:Tests/{FormalVerification,ProactiveDispatch,Round36…,MeetingRoomQuality,Round43…,Round35…,Round34…} -skip-testing:Tests/MeetingRoomQualityTests/meetingHarnessSwitchPersistsAndGatesRouting()` → **129 个测试（7 个 suite）通过，`** TEST SUCCEEDED **`，exit 0**，全文 0 处 `[ERROR]` |
| 门禁挂住的原因（环境，非本刀） | 该既有测试在 `MeetingRoomQualityTests.swift:1017` 用 `#filePath` 读仓库里的 `AIBotsSettingsView.swift`（路径在 `~/Desktop` 下），主线程卡在 `open()` 系统调用里不返回。系统日志显示 `tccd` 对 `local.cmy.Cot` 请求 `kTCCServiceSystemPolicyDesktopFolder`，并报 `Failed to match existing code requirement … cdhash H"8860…" vs H"757f…"`——**新构建的二进制 cdhash 变了，旧的「桌面文件夹」授权不再匹配，macOS 要弹授权框，弹不出来就永久阻塞**。**把本刀改动 `git stash` 掉在干净树上跑同一个 suite，同样卡在这个测试**（证据：`/tmp/clean_mr.log`）。本刀没有新增任何读仓库文件的测试（原本打算加的源码断言已改成行为断言），所以不增加这个风险面 |
| 未验证 | 真实 `omp` 的完整提问往返只在**探针**里跑过（真实二进制 + 真实模型 + 真实 `ctx.ui.select` / `input` + 真实答复），生产 Swift 运行时这条链路只有 mock omp daemon 的单测；真实 `pi` 二进制未跑；omp 的 `method:"cancel"` 通知在真实工具对话框上的触发只读了 omp 打包源码（`signal.aborted` / `timeout` 分支），没有实测；omp 的 `--tools` 收窄只在真实二进制上验过 `get_state.dumpTools`，没有跑一整轮 NEWS；模型解析在真实 omp 上只用 `get_available_models`（165 个模型）+ 未知 `set_model` 验过，没有跑「解析成功 → set_model → 一整轮」的真实链路 |
| 后续项 | ① omp butler 通道的扩展工具仍只能通过 `eval` 桥调用（不是一等工具），若要模型直接调 Cot 工具需评估 `--tools <内置 + Cot 工具>`；② omp 的 `ask`（多问题）/ `form` 对话框本刀不接（落到共享路径后被忽略，会一直阻塞到工具超时）；③ omp 的审批门（`--approval-mode` / `--auto-approve`）仍未对齐 pi 的 `--no-approve`；④ 每次重新构建都会让 TCC 桌面授权失效，`MeetingRoomQualityTests` 那个读仓库文件的测试需要一个不依赖 `~/Desktop` 授权的写法（例如把断言的源码片段改成 bundle / 资源内常量）；⑤ `PiRPCSession.swift` 的 SwiftLint `file_length` warning 仍在（不卡门禁） |

### 4.16 M2 剩余 B 结果（2026-12-07，omp 剩余事件面 + `rpc_chunk` 重组 + discover 合并）

| 项 | 结果 |
|---|---|
| 实测方法 | 临时 Python 探针驱动真实 `omp 19.4.7 --mode rpc`（跑完即删，未进仓库）；帧 / 命令名的第二证据来自 omp 自带打包源码（`packages/coding-agent/src/modes/rpc/{rpc-frame,rpc-input,wire/commands,wire/frames}.ts`），两处互相印证 |
| `rpc_chunk` 实测 | ① `ready` = `{type, protocolVersion:1, supportedProtocolVersions:[1,2], maxFrameBytes:1048576, maxReassembledFrameBytes:67108864, supportsBashExcludeFromContext:true}`。② **协议 v1 下永不出现 `rpc_chunk`**：超大 `response` 直接变成 `{success:false, error:"RPC response exceeded the transport limit"}`，其余帧被逐级截断或变成 `rpc_frame_error`——「超过 1 MiB 走分片」只在 v2 成立。③ `negotiate_protocol {protocolVersion:2}` → `{success:true, data:{protocolVersion:2}}`；之后 2 MiB 的 `get_available_commands` 响应变成 9 片 `{type:"rpc_chunk", chunkId:"rpc-1", index:0…8, count:9, byteLength:2113736, data:<base64>}`，index 连续从 0，base64 解码拼接后字节数 == `byteLength`，UTF-8 解出完整 JSON 帧 |
| 重组实现 | 纯类型 `PiRPCChunkReassembler`（`PiKernelManager.swift`）：一次只允许一条在飞序列，必须从 index 0 严格按序且 `chunkId` / `count` / `byteLength` 一致；累计字节超过声明长度、收尾长度不符、非 base64、单片 > 256 KiB、元数据缺失（旧 `id`/`total` 形状）一律 `.invalid` 并清空在飞序列，**绝不拼出半个帧**；完成后把帧对象交回读循环，再进 `handleDialectFrame` / `handleIncomingJSON` / `handleSlotFrame`（三者一行未改）。重组器状态挂在每个 `ChannelDaemon` 上，回收进程不会继承半条序列。新增 `rpc_frame_error` → 在飞 turn 显式 502 失败，不再静默丢帧 |
| 协商 | `PiRPCTransport.negotiatedVersion(...)`：只有 `ready` 同时给出 `supportedProtocolVersions` 含 2、`maxFrameBytes > 0`、`maxReassembledFrameBytes >= maxFrameBytes` 才发 `negotiate_protocol`，每个 daemon 只发一次，失败保持 v1（今天的行为）。≤ 1 MiB 的帧 v1 / v2 走同一段编码（`encodeFrames` 的 else 分支），协商不改变既有帧的形状 |
| 子 agent 实测 | ① 命令：`set_subagent_subscription {level:"progress"}` → `{success:true, data:{level:"progress"}}`；`get_subagents` → `{subagents:[]}`；`cancel_subagent {subagentId}` → `{cancelled:false}`；`get_subagent_messages` / `steer_subagent` 对未知 id 回 `success:false`（4 命令齐）。② 帧（订阅 `events` 跑了一次真实 `task` 子 agent）：`subagent_lifecycle {payload:{id, agent, agentSource, status:"started"｜"completed", parentToolCallId, detached, sessionFile, index}}`、`subagent_progress {payload:{index, agent, agentSource, task, assignment, parentToolCallId, detached, progress:{id, status, recentTools, recentOutput, toolCount, requests, …}}}`、`subagent_event {payload:{id, event:{…}}}`。③ 做法：宿主只订阅 `progress`（不订阅 `events`，避免把每个子 agent 的原始会话事件灌进解码器），`subagent_lifecycle` / `subagent_progress` 经纯函数 `PiSubagentFrame.streamEvent` 映射到既有 `.toolStart` / `.toolUpdate` / `.toolEnd`（步骤 id = `subagent:<id>`），`subagent_event` 消费掉不上报；没有在飞 turn 的帧直接丢弃。**子 agent 控制（`cancel_subagent` / `steer_subagent` / `get_subagent_messages`）本刀不接** |
| 审批实测 | ① 默认（不传 `--approval-mode`，走 omp 自己的 `tools.approvalMode`）：`bash` **直接执行、零审批帧**，宿主拦不住，行为由 omp 配置决定。② `--approval-mode always-ask` + 有 UI：走**同一个 `extension_ui_request` 通道**——`{method:"select", title:"Allow tool: bash\nCommand: …", options:["Approve","Approve bash for this session","Deny"]}`，不答复工具就挂住。③ `--approval-mode always-ask` + `--no-ui`：**fail closed**，`tool_execution_end` 带 `isError:true` 与「requires approval but no interactive UI available」，turn 正常收口。④ 做法（argv 冻结，不加 `--approval-mode`）：新增纯判定 `PiHarnessDialect.isToolApprovalDialog(title:options:)`（omp 认 `Allow tool:` 前缀 + Approve/Deny 选项，pi 恒 false），`handleExtensionUIDialog` 命中即**显式写回 `cancelled` 拒绝**，不再因为「有在飞 `ask_user`」而把审批当提问升级——这是本刀唯一的行为收紧，只影响「审批对话框与在飞 `ask_user` 并存」这一原先会误升级的情况；其余情况原本就是无头 cancel（= 拒绝），保持不变 |
| 会话命令 | 实测 `open_session`（缺 `sessionDir`/`sessionId` 报错）、`branch`（`Invalid entry ID for branching`）、`navigate_tree`（`Entry … not found` + `code:"entry_not_found"`）、`resume`（`Nothing to resume`）都存在；但宿主唯一需要的逻辑会话切换已由 `new_session` 覆盖（omp 与 pi 同名同信封，实测 success），其余四个都是 entry 树操作、宿主没有对应需求 → **不接**，不为对称而接 |
| discover 合并 | `discoverPiBinary` / `discoverOmpBinary` 现在都是 `discoverHarnessBinary(executableName:miseInstallDirectoryName:miseDirectoryFilter:customOverride:)` 的三行封装；共享实现把 `home` / `pathEnvironment` / `isExecutable` 做成带生产默认值的入参（仅测试注入）。测试把 pi 的探测序列钉成字面量（与合并前逐项、逐序相同），并断言 override 优先、不可执行 override 回退、omp 只探 `omp` 路径 |
| 改动文件 | `PiKernelManager.swift`（`PiRPCTransport` / `PiRPCChunkReassembler` / `PiSubagentFrame` 三个纯类型 + 方言扩展 + discover 合并）、`PiRPCSession.swift`（daemon 传输字段、读循环重组、`ready` 记录、子 agent / `rpc_frame_error` 分支、`bootstrapDialect`、审批拒绝）、`Round35AIBackendAndDashboardHeroTests.swift`（既有 mock omp daemon 补 `negotiate_protocol` / `set_subagent_subscription` 应答 + 追加 6 个测试 + 1 个 mock daemon）、`plan.md`；无新增源文件；M5 / 会议并行 / 槽位预算 / 空闲回收 / omp argv / 模型解析 / `--tools` / 提问路由 / `handleIncomingJSON` / WebUI / bundle 一行未动 |
| 测试 | 追加 6 个：① 重组（两片 → 帧、中间态 `incomplete`、非分片直通；旧 `id`/`total` 形状 / 乱序 / 外来 `chunkId` / 声明长度不符 / 非 base64 全部 `invalid`）；② 协商判定（v2 可协商 / 仅 v1 / 缺传输字段 / 非 `ready` 帧 / pi 无协商与订阅）；③ 子 agent 帧映射（started → `toolStart`、progress → `toolUpdate`、completed → `toolEnd` 非错误、failed → `toolEnd` 错误、原始事件与无 id 负载 → nil）；④ 审批对话框判定（omp 认、`ask_user` 不认、pi 恒不认）；⑤ discover（pi 探测序列字面量、首个可执行者胜出、override 优先 / 不可执行回退、omp 只探 `omp`、两个公开入口等价）；⑥ mock omp daemon 端到端：命令日志含 `negotiate_protocol{protocolVersion:2}` 与 `set_subagent_subscription{level:"progress"}`、审批对话框被写回 `cancelled` 且没有任何 `.needsYou`、子 agent 三个事件都出现、最终文本与 `prompt_result` 只以分片送达仍收口成 `CHUNKED_OK` |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证自测 27/27、`mode=diff files=4 errors=0 warnings=0 (clean)`、全文 0 处 `[ERROR]`；136 个测试（7 个 suite）通过，`** TEST SUCCEEDED **` |
| 未验证 | 真实 `omp` 上没有出现 > 1 MiB 的**业务**帧（分片是用 2 MiB 的 `available_commands` 响应触发的）；「协商 + 订阅 + 生产 Swift 运行时」这条链路只有 mock daemon 单测，探针只验证了 omp 侧；`subagent_event` 在生产里不该出现（只订 `progress`），其忽略路径没有真实流量；`rpc_frame_error` 的显式失败没有被真实触发过；三种审批实测都没有进生产 argv；真实 `pi` 二进制未跑；`discoverHarnessBinary` 的 mise 版本目录扫描只走真实文件系统路径，没有单测 |
| 后续项 | ① 子 agent 控制（`cancel_subagent` / `steer_subagent` / `get_subagent_messages`）与卡片呈现未做；② 审批若要真接，需要给宿主一条可答复通道（Needs-you 卡片 + `extension_ui_response{value:"Approve"}`）并决定 argv 是否加 `--approval-mode always-ask`；③ `subagent_progress` 的原始 `progress` 记录目前只取 `status` + `recentOutput` 末条；④ `PiRPCSession.swift` 的 SwiftLint `file_length` warning 仍在（不卡门禁）；⑤ 每次重建都会让 TCC 桌面授权失效，测试仍不得读仓库里的文件 |

### 4.17 M4 剩余结果（2026-12-07，进度模式事后去重 + 并行墙钟实测）

| 项 | 结果 |
|---|---|
| 改动文件 | `ButlerMeetingRoomManager+Execution.swift`（新纯类型 `MeetingReplyDeduplication` + fan-out 收尾接线 + `runFanOutBotTurns` 由 `private` 改 internal 以便实测）、`MeetingRoomQualityTests.swift`（追加 4 个测试 + 1 个 fan-out 夹具）、`plan.md`；无新增源文件；M5 / WebUI / bundle / 并行结构 / 槽位预算 / 贴纸预算 / 提问路由 / 频控 / DND / 层级语义一行未动 |
| 去重判定（纯函数） | `MeetingReplyDeduplication`：先规范化（小写 + 去掉全部空白 / 标点 / 符号），再算**字符二元组 Jaccard**；阈值是常量 `similarityThreshold = 0.6`（≥ 0.6 判重复）。规范化后完全相同的非空文本恒为 1（单字也能判）；空 / 空白文本相似度恒为 0，永不判重复；按发言顺序，先发言者保留，后面的回复只与**已保留**的回复比较（被丢弃的不会成为下一个的参照）。无 LLM、无随机、无时钟 |
| 生效范围 | 只在**本轮所有 turn 都是 `isProgressCheck`** 且 `activeGeneration` 未变时生效；非进度模式、过期 generation 一律原样返回 |
| 丢弃后的收尾 | 该回复从 `reports` 消失；对应消息（文本 / 贴纸 / receipts）从 `self.messages` 移除并 `persistActiveMessages()`（同一 DB 新建 manager 读不到）；`botStatuses[botID] = "idle"`；该回复的贴纸增量不进 `mergedStickerState`（本轮预算只算留下的回复）；该 bot 仍 pending 的 Needs-you 卡片走 `expireNeedsYou`；`revision &+= 1`；`applyTurnMessageOrder` 只用留下的 messageID |
| 墙钟实测（桩，不触网） | 注入 `harnessTurnRunner`，每个 bot 固定 `Task.sleep(400ms)`（不 spawn 任何进程）；4 个 bot（槽位 1–4），先跑一轮 1ms 热身再计时。断言 `elapsed >= 400ms`（每个 bot 真等满）、`elapsed < 1000ms`（串行会要 1600ms）、`maxInFlight >= 2`。**实测 3 次：426.3 / 424.1 / 430.5 ms，`maxInFlight = 4`，`slots = [1,2,3,4]`** → 一轮 ≈ 最慢单个 bot（400ms + 约 25–30ms 收尾），不是求和 |
| 测试 | 追加 4 个：① 纯函数——完全相同 / 只差空格大小写标点 / 高度相似 / 不相似 / 空文本 / 阈值边界（3÷5 = 0.6 判重复、3÷6 = 0.5 保留）/ 发言顺序与「只与已保留者比较」；② 进度模式集成——重复回复从 reports、`messages`、重载后的持久化会话里都消失，被丢弃的 bot 回 idle，贴纸状态不变，提问卡片 expired；③ 非进度模式不去重（两条相同回复都保留）；④ 墙钟（4×400ms 桩） |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证自测 27/27、`mode=diff files=2 errors=0 warnings=0 (clean)`、全文 0 处 `[ERROR]`；**140 个测试（7 个 suite）通过，`** TEST SUCCEEDED **`** |
| 未验证 | 真实会议里的复读率：阈值 0.6 只在构造样本上验证过，两条**角度不同但二元组重合度 ≥ 0.6** 的真实回复会被丢掉一条（丢的是后发言者）；被丢弃回复已发生的 `botStore.updateEmotion` 情绪更新不回滚；贴纸库 `recordUse` 计数不回滚（房间里的贴纸卡已随消息删除）；Needs-you 过期只在共享 butler 有 active session 时才生效（测试里是条件断言）；墙钟是桩不是真实网络——真实一轮仍取决于最慢那个 bot，且超过槽位预算（4）的 speaker 会回落 `AIService`；真实 App 未跑 |
| 后续项 | ① 阈值需要真实会议语料校准（可能按长度 / 语种分别定）；② 从源头减少复读：给并发 bot 传「本轮候选名单 + 各自角度分工」；③ 超过槽位预算的 speaker 仍走 `AIService`，墙钟上限取决于最慢者（未实测）；④ 读仓库文件的既有测试（`MeetingRoomQualityTests` 里用 `#filePath` 读 `AIBotsSettingsView.swift`）仍需改成不依赖 `~/Desktop` 授权的写法 |

### 4.18 M5 剩余 A 结果（2026-12-07，SOUL / MEMORY 从「只有总管」扩到「每个 bot」）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotMemoryStore.swift`（新纯类型 `BotTopicNotes` + `ensureBotWorkspace` / `topicNotesDirectoryURL` / `topicNoteURL` / `applyGlobalPersonaToBots` + 非 butler 播种 + `botStore` 注入）、`CotButlerManager.swift`（`applyGlobalPersonaToAllBots` 加 `botStore` 入参并写穿；委派 bot 提示改用自己 soul + 自己记忆）、`AIService.swift`（`run` / `testBot` 用自己 soul + 自己记忆）、`PiKernelManager.swift`（每 bot `SYSTEM.md` 用自己 soul + `ensureBotWorkspace`；`runRPCTurn` 加 `botID` 并写回合 bot 标记）、`PiRPCSession.swift`（`PiDaemonKey.fileStem` 共享命名 + fast 工具名单）、`PiCotToolsExtension.swift`（`read_topic_note` / `write_topic_note` + `toolNames`）、`CotAgentCoordinator.swift`（`update_bot` / `update_global_persona` 写穿）、`AIHotNewsService.swift` / `ButlerMeetingRoomManager.swift`（turn 传 `botID`）、`AIBotsSettingsView.swift`（保存写穿）、`Round36ButlerWorkspaceAndMemoryTests.swift`（追加 6 个测试）、`plan.md`；无新增源文件；M4 并行 / 槽位 / 提问 / 去重、harness 方言与 argv、频控 / DND / 层级语义、WebUI 与 bundle 一行未动 |
| 每 bot 文档 | `agents/<botID>/SOUL.md` 首次从该 bot 当前有效人设播种（`customPersona` 优先，否则全局人设）；`MEMORY.md` 一律用 orca 种子文档（`# Memory` + `One line per fact, newest first. Longer notes go in memory/<topic>.md.`）；`ensureBotWorkspace` 同时建 `agents/<botID>/memory/`。**只有 butler 的 `MEMORY.md` 从 SQLite 播种**，其它 bot 不复制别人的事实 |
| 取舍：其它 bot 的记忆不进 SQLite 索引 | `user_kyc_memories` / `bot_memory_history` 的事实维度没有 bot 列（`applyFacts` 至今只对 `.butler` 建索引）。把别的 bot 的 `MEMORY.md` 也灌进去会互相覆盖、且历史 / 撤销语义会被污染 → **文件即真相**：其它 bot 的记忆只存在于自己的 `MEMORY.md`，提示直接注入文件前 200 行，不进索引、不进历史。代价：随记 / 汇报 / 记忆抽取 agent 等既有消费者看不到其它 bot 的记忆（它们本来就是 butler 维度），需要跨 bot 检索时得读文件 |
| 提示注入按 bot 走 | `PiKernelManager.syncWorkspace` 每 bot `SYSTEM.md`、`CotButlerManager.buildDelegatedBotSystemPrompt`、`AIService.run` / `testBot` 都改成「自己的 `SOUL.md` + 自己 `MEMORY.md` 前 200 行」，DB 全局人设 / 共享记忆索引只在没有文件夹时兜底；`buildButlerSystemPrompt` 一行未改（总管行为不变）。quick lane 仍不注入记忆（只换 persona） |
| App 侧人设写穿 | 设置面板 `commitChanges`、动作队列 `update_bot` / `update_global_persona`、`applyGlobalPersonaToAllBots` 都写 `SOUL.md`。**全局人设变更只覆盖「没有自定义人设」的 bot**（`applyGlobalPersonaToBots(_:botsWithOwnPersona:)`），有自定义人设的 bot 保留自己的 soul；清空 per-bot 覆盖也不抹文件。butler 的 `SOUL.md` 仍只走它原有的全局人设路径（`update_bot` 对 butler 不写 soul），避免改变总管语义 |
| 主题笔记工具 | `cot-tools.ts` 新增 `read_topic_note(topic)` / `write_topic_note(topic, content)`（同步进 `toolNames`，omp `--tools` 收窄名单与 fast 工具超时名单）。路径限定在**该 bot 自己的** `agents/<botID>/memory/`：拒绝绝对路径 / `~` / `..` / 空段 / 反斜杠，解析后再做前缀复核，单文件 256 KB 上限，越界一律返回明确「已拒绝」文本。bot 身份来自 App 每回合写在动态提示文件旁的 `runtime/<stem>-bot.txt`（`PiDaemonKey.fileStem` 共享命名，槽位 daemon 各有一份），bot 不可解析（自定义会议 bot）或标记为空 / 非法时一律拒绝。规则在 App 侧由 `BotTopicNotes.fileURL` 镜像一份并被单测钉住 |
| 测试 | 追加 6 个：① 每 bot 播种（自定义人设优先 / 否则全局；非 butler 的 `MEMORY.md` 是纯种子文档、不含 butler 的 SQLite 事实；`memory/` 目录存在）；② 每 bot 提示注入用自己的文件（`compiledKYCContext(botID:)` 与委派提示都只含自己的 soul / 记忆、不含别的 bot 与全局人设）；③ 全局人设变更只覆盖无自定义人设的 bot（有自定义人设者 soul 不变、清空覆盖也不抹文件、butler 不被这条路径改写）；④ 主题笔记路径限定（接受 `投资框架` / `projects/alpha.md`；拒绝 `../escape.md`、`a/../../escape.md`、`/etc/passwd`、`~/notes.md`、`..`、`./x.md`、`a\b.md`、`a//b.md`、空；store 级 `topicNoteURL` 同样拒绝越界且两 bot 目录互不相通）；⑤ 只有 butler 的记忆进 SQLite（其它 bot 的 `addFact` / 手写文件都不进索引，butler 的索引 / 撤销照旧）；⑥ 生成器暴露两个工具、含 256 KB 常量与「已拒绝」文案，且 `toolNames` 与实际 `registerTool` 数量一致 |
| 实测（node，非单测） | 把生成的 `cot-tools.ts` 原样抽出，用 Node 24 类型剥离 + 桩 `typebox` / `pi` 真实执行两个工具：14 个工具注册；写入 `agents/translate/memory/投资框架.md` 后能读回；`../escape.md`、`/etc/passwd`、`a/../../x.md`、`~/x.md`、`..`、空 topic 全部被拒且目录外无文件产生；标记为空 / 非法（`../../etc`）→ 拒绝；> 256 KB 写入被拒；`projects/alpha.md` 子目录可写；换成 butler 标记读不到 translate 的笔记。第一次实测暴露标记文件名推导漏了 `-system` 后缀（App 写 `<stem>-bot.txt`、TS 推成 `<stem>-system-bot.txt`），已改成先剥 `-system.md` 再拼 |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证自测 27/27、`mode=diff files=11 errors=0 warnings=0 (clean)`、全文 0 处 `[ERROR]`；**146 个测试（7 个 suite）通过，`** TEST SUCCEEDED **`** |
| 未验证 | 真实 `pi` / `omp` daemon 没跑过这两个工具（只有 node 桩实测 + 单测钉规则）；`AIService.run` / `testBot`、设置面板 `commitChanges`、动作队列 `update_bot` / `update_global_persona` 走的是 `CotMemoryStore.shared`（单测里 `agentsDirectoryURL` 为 nil），这三条写穿路径没有单测，只由 store / butler manager 的注入点覆盖；同一 daemon key 上被取消的上一回合若在标记改写后才落到工具调用，会读到新回合的 bot 标记（M4 语义下同 key 回合本来互相取消，未新增并行）；自定义会议 bot 没有自己的 `agents/` 目录，主题笔记工具对它们一律拒绝（未做「自定义 bot 也给文件夹」）；真实 App 未跑 |
| 后续项 | ① 若要让其它 bot 的记忆可被随记 / 汇报 / 记忆 agent 检索，需要给 `user_kyc_memories` / `bot_memory_history` 加 bot 维度（迁移 + 索引按 bot 隔离），目前刻意不做；② 「没有自定义人设但手写了 SOUL.md」的 bot 会在全局人设变更时被覆盖（当前判据只有 `customPersona`），若要保护手写 soul 需要记录「App 写入 vs 手写」来源；③ 会议室 / 自定义 bot 的 per-bot 文件夹与提示注入未接；④ 主题笔记没有历史 / 撤销（只有 `MEMORY.md` 有 `bot_memory_history`）；⑤ 每次重建都会让 TCC 桌面授权失效，测试仍不得读仓库里的文件 |

### 4.19 M5 剩余 B1 结果（2026-12-07，记忆历史浏览 + SOUL 手写保护）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotLocalDatabase+StructuredMemory.swift`（新增 `botMemoryHistory(botID:limit:)`）、`CotMemoryStore.swift`（新纯类型 `BotMemoryHistory` + `memoryHistoryRows(for:limit:)` + `hasHandwrittenSoul(_:)` + soul 快照记录 + `applyGlobalPersonaToBots` / `soul(_:)` / `writeSoul(_:for:)` 接线）、`CotLocalDatabase.swift`（`ConfigKey.botSoulSnapshotPrefix`）、`ButlerCommandHubView.swift`（工具栏菜单项「记忆历史…」+ 独立窗口 `BotMemoryHistoryView` / `BotMemoryHistoryRowView`）、`Round36ButlerWorkspaceAndMemoryTests.swift`（追加 4 个测试）、`plan.md`；无新增源文件；M4 并行 / 槽位 / 提问 / 去重、harness 方言与 argv、频控 / DND / 层级语义、主题笔记路径限定、WebUI 与 bundle 一行未动 |
| 界面放在哪 + 理由 | **原生独立窗口，入口是工具栏胶囊右键菜单里新增的「记忆历史…」**（与既有「打开 SOUL.md」「打开 MEMORY.md」「撤销上次记忆改动」并列），`ButlerCommandHubView.swift` 内追加两个 `private` SwiftUI 视图，**没有新增设置面板文件**。理由：① 数据源就是 `bot_memory_history`（SQLite），原生视图直接读，不需要为它新开一条 WebUI 桥消息 + 重建 bundle；② 入口与撤销动作本来就住在这个菜单里，历史是同一件事的「列表版」，放设置面板会把「撤销」和「看撤销了什么」拆到两处；③ 原生视图的规则可由纯函数单测钉住，WebUI 只能靠 bundle 字符串断言 |
| 历史列表 | DB 新查询 `botMemoryHistory(botID:limit:)`：`WHERE bot_id = ? ORDER BY id DESC LIMIT ?`（与撤销用的 `latestBotMemoryHistory` 同一排序，append 顺序即时间顺序）。纯类型 `BotMemoryHistory.rows(_:currentText:)` 负责展示映射：任意输入顺序 → **按 id 倒序（最新在前）**；`canUndo` 只给「最新的、尚未撤销的、且 `afterText` 仍等于磁盘上 `MEMORY.md` 当前内容」的那一行——与 `undoLastMemoryChange` 的真实语义一致，界面不会给出点了会失败的按钮；已撤销的行保留并标「已撤销」。**没有记录就没有行**（`rows([]) == []`，store 对无历史的 bot 返回空数组），界面在空时只显示一行状态文字，不画占位行 |
| 手写保护判定 | App 每次自己写 `SOUL.md`（`soul(_:)` 播种、`writeSoul(_:for:)`）都把**写出的文本（`BotSoul.normalized`）**记进 SQLite 配置键 `ai.botSoulSnapshot.<botID>`。`hasHandwrittenSoul(_:)`：文件不存在 → 不是手写（App 可写）；文件存在且等于快照 → 不是手写（**App 自己刚写的仍可被后续 App 写入覆盖**）；文件存在但 ≠ 快照 → 手写；**文件存在但 App 从没记过快照（老版本留下的 soul）→ 也算手写**。`applyGlobalPersonaToBots` 在原有 `botsWithOwnPersona` 之外再跳过 `hasHandwrittenSoul` 的 bot，手写 soul 因此视为「已有自己的 soul」 |
| 兼容性 | 快照记在**每个 store 自己的 `database`**（单测里是 custom DB），不碰 `CotLocalDatabase.shared` 的额外状态；butler 的 soul 路径一行未改（`applyGlobalPersonaToBots` 仍不写 butler，`applyGlobalPersonaToAllBots` / `update_global_persona` 对 butler 的写穿照旧）；有自定义人设的 bot 仍按原判据保留；清空 per-bot 覆盖仍不抹文件 |
| 测试 | 追加 4 个：① 历史列表查询与排序（单 bot 过滤、limit 取最新、跨 bot 不串；纯映射把乱序输入排成最新在前；`canUndo` 只落在「最新未撤销且结果仍在盘上」的行；文件不匹配 / 无当前文本时全 false；空历史 → 空数组；撤销标记后下一条更老的未撤销行接管 `canUndo`）；② store 级历史 + 撤销边界（无历史时 butler / translate 都是空；两次 `addFact` → 两行、作者顺序与 `canUndo`；撤销后被撤销行保留并带 `undoneAt`、undo 自身成为最新可撤销行；再次撤销把 undo 翻回去并同样标记——已撤销行不会被撤销第二次；文件被手写覆盖后撤销返回 false 且该行保持未标记）；③ 手写 soul 不被全局人设覆盖（无 `customPersona`、手改 `SOUL.md` → `applyGlobalPersonaToAllBots` 后仍是手写内容）；④ App 连续写入仍可覆盖（两次 `writeSoul` + 两次全局变更都覆盖）+ App 从未记录过快照的文件被当作 bot 自己的 soul 保留 |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证自测 27/27、`mode=diff files=6 errors=0 warnings=0 (clean)`、全文 0 处 `[ERROR]`；**150 个测试（7 个 suite）通过，`** TEST SUCCEEDED **`** |
| 未验证 | 真实 App 未跑：历史窗口的排版 / 视觉只按规范写（无 emoji、无廉价 SF Symbol、≥ 9.5pt、时间与条数等宽数字、无 hover 描边或位移），没有截图核对；窗口每次打开都新建（不复用），未验证连续快速开关的观感；`AIService.run` / 设置面板 `commitChanges` / 动作队列 `update_bot` / `update_global_persona` 走 `CotMemoryStore.shared`（单测里 `agentsDirectoryURL` 为 nil），这三条写穿路径仍无单测；「老版本留下的 soul 视为手写」意味着升级后这些 bot 的 soul 不再跟随全局人设，直到用户在该 bot 上保存一次人设（会重新记录快照）——这条行为变更没有真实用户数据验证；手写判定按 `BotSoul.normalized` 比较，只改尾部空白的编辑不算手写 |
| 后续项 | ① 历史界面只给「最新一条可撤销」的按钮，更早的改动要撤销得先撤销更新的（与 `undoLastMemoryChange` 语义一致），若要任意行回滚需要新的「按行恢复」语义 + 文件冲突处理；② 其它 bot 的记忆仍只存在于自己的 `MEMORY.md`（历史 / 索引仍只覆盖 butler 维度），跨 bot 历史需要给 `bot_memory_history` 加 bot 维度（已记录但未做索引隔离）；③ 若想让老版本留下的 soul 重新跟随全局人设，需要一条「认领为 App 写入」的显式动作（目前只有该 bot 的人设保存会重新记录快照）；④ 主题笔记仍无历史 / 撤销；⑤ 每次重建都会让 TCC 桌面授权失效，测试仍不得读仓库里的文件 |

### 4.20 M5 剩余 B2 结果（2026-12-07，夜间保守整理 MEMORY.md）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotMemoryStore.swift`（新纯类型 `BotMemoryTidy` / `BotMemoryTidyPlanner` + 新 `@MainActor` 服务 `BotMemoryTidyService` + `tidyBotMemory(for:)` + `mutate` 加 `recordsUnchangedFacts`）、`CotLocalDatabase.swift`（`ConfigKey.memoryTidyUpEnabled` / `memoryTidyUpLastDayKey`）、`AIBotsSettingsView.swift`（「夜间整理记忆」开关行，与「会议 / 群聊 Bot 走 Pi 内核」同区）、`AppDelegate.swift`（启动调度）、`Round36ButlerWorkspaceAndMemoryTests.swift`（追加 4 个测试）、`plan.md`；无新增源文件；M4 并行 / 槽位 / 提问 / 去重、harness 方言与 argv、频控 / DND / 层级语义、主题笔记路径限定、WebUI 与 bundle 一行未动 |
| 保守策略（不丢事实怎么保证） | `BotMemoryTidy.tidied(_:)` **只删行、从不改写任何一行**。判定「同一事实」用 `similarKey`：在 `BotMemoryLines.factKey`（空白折叠）之上再**去掉大小写与一个行尾句号 / 分号**——只覆盖可证明等价的差异，不做语义判断、不做相似度阈值。同一组里：① 若各行携带的 ` · from: ` 来源**不一致**（多于一种非空来源）→ **整组原样保留**；② 否则保留**日期最新**的一行（无日期输给有日期；日期相同保留最靠前的一行），且保留行必须已经带着该组的来源。**任何拿不准的输入一律不动**：无重复 / 空文件 / 只有一条事实 / 只有标点或词序不同的两行 → 返回 `nil`（不写盘）。标题、表格行、分隔线、种子说明行、以及**代码围栏内的所有行**都不算事实，逐字节保留（围栏里出现与外面同文的行也不会被当作重复）。不做「长行拆成标题：细节」、不做措辞压缩、不合并空白——这些都无法证明等价 |
| 调度怎么触发 / 跳过 | `BotMemoryTidyPlanner.shouldRun(now:signals:calendar:)` 纯函数，四个条件全过才跑：① 开关开着；② **有新的对话归档**（`ai_conversation_logs` 里存在不早于「上次整理那天 00:00」的记录；从未跑过则取今天 00:00）；③ **不忙**（`CotButlerManager.isStreaming` 为假，且 `needsYouStates` 里没有 `pending` 提问）；④ 本地时间 **≥ 3 点**，且今天还没跑过（`memoryTidyUpLastDayKey` ≠ 今天）；⑤ 每个 bot 单独再过一次：`MEMORY.md` **不存在就跳过**，且文件 mtime 距今不足 15 分钟（`quietInterval`）也跳过，避免和正在写入的一轮撞车。`BotMemoryTidyService` 每 900s 轮询一次（照 `CotProactiveDispatchService` / `ButlerDailyReportService` 的形状），单测环境下不启调度器；`runIfDue` 返回实际被整理的 bot 列表，只有真的改了才写当天的 day key |
| 撤销链路怎么保证 | 整理**走既有的 `mutate`**（读 → 改 → 复核 → 原子写 → `record` → 追加 `bot_memory_history` → `applyFacts`），author 为 `tidy-up`。关键点：去重**不新增也不移除任何事实词**，`BotMemoryLines.change` 算出来是空的，原来的 `mutate` 会因此**不落历史行**——所以给 `mutate` 加了 `recordsUnchangedFacts`，这种情况照样落一行（`addedCount` / `removedCount` 都如实是 0），「记忆历史…」里的撤销因此能把带重复的原文整段恢复。整理后 `recordedMemory` 同步为整理后的文本，`putBackLostFacts` 不会把去掉的重复行当「写丢的事实」补回来（单测钉住） |
| 默认开 + 可关 | 配置键 `ai.memoryTidyUp.enabled`（缺省 `"true"`，只有显式 `false` / `0` 才算关），设置面板「夜间整理记忆」一行：13pt、无图标、无小字解释、无 hover 动效，与「会议 / 群聊 Bot 走 Pi 内核」同一区、同一套卡片样式 |
| 测试 | 追加 4 个：① 纯整理函数——无重复 / 空文件 / 空白 / 种子文档 → `nil`；完全重复行只留一份且位置不变；大小写 + 空白 + 行尾句号不同算同一条、保留最新日期；混有标题 / 表格 / 围栏时只动围栏外的事实行、围栏里的同文行与重复标题 / 表格行逐字节保留；来源冲突、只差词序或只差内部空格 → 整文件 `nil`；② 调度纯函数——时间窗（02:30 不跑、03:30 跑）、开关关闭、无新对话、忙、今晚已跑、mtime 太新、以及全过时通过；③ store 级——整理后文件只剩最新日期那条、第二次整理返回 false、历史里只有一行 `tidy-up` 且 `canUndo`、`putBackLostFacts` 返回 false、撤销后文件逐字节回到带重复的原文；④ 服务级——默认开、关掉后跨实例持久化、关着 / 忙时文件不动、空闲夜里只整理 butler（没有 `MEMORY.md` 的 bot 被跳过）、写入当天 day key、同晚再跑返回空 |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0（详见交付报告） |
| 未验证 | 真实 App 未跑：夜里 3 点窗口与真实对话节奏的匹配度没实测（真实用户可能整晚不关机、也可能 3 点前就睡了）；「有新对话」用 `ai_conversation_logs` 近似，只取最近 200 条，更早的归档不会被算作新对话；mtime 15 分钟静默期是拍的，没有真实写入节奏数据；整理只删重复行，没有做任何措辞压缩 / 跨行合并（刻意不做）；`similarKey` 的等价性只在构造样本上验证过；自定义会议 bot 没有 `agents/` 目录，因此不会被整理；`BotMemoryTidyService.shared` 在设置面板里被读一次（`@State` 初值），没有单测覆盖面板路径 |
| 后续项 | ① 「高度相似」目前只到「大小写 / 空白 / 行尾句号」这一级，若要更狠需要能证明等价的判据（例如带阈值的相似度 + 人工确认），现在刻意不做；② 只在真改了之后才写 day key，意味着「当晚没有可整理内容」时每个轮询都会重读各 bot 的 `MEMORY.md`（每 900s 一次，代价很小）；③ 若以后要做措辞压缩，需要给 `bot_memory_history` 加「整理前 / 整理后」的可视 diff；④ 其它 bot 的历史仍只覆盖 butler 维度（`applyFacts` 只索引 butler），跨 bot 历史需要给 `bot_memory_history` 加 bot 维度；⑤ 主题笔记（`memory/<topic>.md`）仍无历史 / 撤销，整理也不碰它 |

### 4.21 里程碑之后①结果（2026-12-07，定时 / 事件触发器 + 主页「自动化」栏）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotProactiveDispatchService.swift`（新纯类型 `BotAutomationTriggerKind` / `BotAutomationScheduleKind` / `BotAutomationBlockReason` / `BotAutomationCronSpec` / `BotAutomationPlanner` + 新 `@MainActor` 服务 `BotAutomationService`；`ProactiveDispatchPlanner` 抽出 `settings(enabledRaw:…)` / `decodeLedger` / `encodeLedger` 三个纯函数，原 `loadSettings` / `loadLedger` / `saveLedger` 改为复用，行为不变）、`CotLocalDatabase+StructuredMemory.swift`（新表 `bot_automations` + `BotAutomationRecord` + `upsertBotAutomation` / `fetchBotAutomations(botID:)` / `deleteBotAutomation(id:)`）、`BeautifulAgentWebView.swift`（`BeautifulAgentHomeAutomationPayload` + 宿主 payload 新字段 `homeAutomations`）、`ButlerCommandHubView.swift`（读 `BotAutomationService.shared.automations` + `revision`，空则传 `nil`）、`CotAgentCoordinator.swift`（`CotAgentAction` 加 `schedule` / `hour` / `minute` / `weekday` / `cron` / `event`；新动作 `create_automation` / `pause_automation` / `resume_automation` / `delete_automation`）、`PiCotToolsExtension.swift`（`editor_action` 的描述与参数加上这四个动作类型 + 周期 / cron / 事件参数，**没有新增工具**，因此 `PiCotToolsExtension.toolNames` 与 `PiRPCRuntime.fastCotToolNames` 都不需要改）、`AppDelegate.swift`（启动调度）、`WebUI/beautiful-agent/src/{types.ts,App.tsx,primitives/ButlerHomeView.tsx}` + 重建后的 `CotEditor/Resources/BeautifulAgentUI.html`、`ProactiveDispatchTests.swift`（追加 13 个测试）、`plan.md`；**无新增 Swift 源文件**；M4 并行 / 槽位 / 提问 / 去重、harness 方言与 argv、M5 记忆层语义一行未动 |
| 自动化模型（字段 / 存哪 / 谁创建） | `BotAutomationRecord`：`id`、`botID`、`title`、`prompt`（这一轮要做什么）、`triggerKind`（`schedule` / `event`）、`scheduleKind`（`hourly` / `daily` / `weekdays` / `weekly` / `cron`）、`hour` / `minute` / `weekday`（1=周日…7=周六）/ `cron`、`eventKind`（`ProactiveSignalKind.rawValue`）、`isPaused`、`lastRunKey`（上一次跑完的槽位键）、`lastRunAt`、`runCount`、`createdAt` / `updatedAt`。存 App 自己的 SQLite 新表 `bot_automations`（不在 bot 文件夹里，bot 的工具改不到）。创建者：bot 自己通过 `editor_action(type:"create_automation")` 下发到 `agent_command_queue`，由 `CotAgentCoordinator` 落到 `BotAutomationService.create`；暂停 / 恢复 / 删除同样走 `pause_automation` / `resume_automation` / `delete_automation`。本刀**没有**做设置面板入口，也没有 UI 新建表单 |
| 触发判定（纯函数 + 单测） | `BotAutomationPlanner.slotKey(for:now:calendar:)` 给出「此刻落在哪个槽位」，`isScheduleDue` = 槽位存在且 `lastRunKey` 不等于它，因此**一个槽位只跑一次**：hourly 键 `日T时`（且分钟 ≥ 设定分钟）、daily / weekdays / weekly 键 `日`（且已到点；weekdays 限周一至周五、weekly 限设定星期）、cron 键 `日T时:分`（当前分钟或上一分钟命中即算，容忍轮询漂移）。`BotAutomationCronSpec.parse` 只认 `分 时 * * *`，支持 `*` / 数字 / 逗号列表 / `a-b` / `*/n`；日 / 月 / 星期字段不是 `*` 一律返回 `nil`（宁可拒绝也不在没排的日子乱跑）。事件侧：`matchesEvent(record:kind:)` + `isEventCooledDown`（同一自动化两次事件轮至少隔 600s）。`makeRecord` 做校验与字段钳制（空 bot / 空标题 / 空任务 / 缺事件 / 坏 cron 一律拒绝，越界时分星期钳到合法区间） |
| 调度怎么做的 | `BotAutomationService` 照 `BotMemoryTidyService` 的形状：`startBackgroundScheduler()` 先 `guard !CotLocalDatabase.isRunningUnitTests`，再装事件观察者（复用 `Document.DidUpdateChangeMessage`、`CotMarketService.watchlistQuotesDidRefreshNotification`、`CotButlerManager.turnDidSettleNotification` 三个既有信号）并起一个 60s 轮询任务；事件侧自带 1.2s 去抖（与 dispatcher 各自独立，互不影响）。`runDue(now:)` / `runEvent(_:now:)` 返回**真正跑完**的自动化 id。跑一轮走可注入的 `turnRunner`（`BotAutomationTurnRunner`），生产默认实现走 `PiKernelManager.runRPCTurn(channel:.butler, concurrentSlot: 5, botID:)`——独立槽位 daemon，**不会取消用户正在跑的主回合**；单测注入 stub，任何测试都不会拉起 `pi` / `omp` |
| 层级与频控怎么保证 | 一轮投递前先过 `BotAutomationPlanner.blockReason(...)`：暂停 → 挡；`proactive.messagingEnabled` 关 → 挡；DND 区间内 → 挡（**不设例外**）；bot 被停用 → 挡；忙（`butler.isStreaming` 或还有 pending 的 Needs-you）→ 挡；**会私聊的 bot**（只有 `butler` 与 `weeklyReport`，判据 `canMessageUserDirectly`）还要过 `ProactiveDispatchPlanner.canSend` 并把这次投递写回**同一份** `proactive.cooldownStateJSON` 账本——自动化不新增预算，只是花掉既有预算。下属 bot 的自动化结果**只写 `autonomous_agent_tasks` 看板**，不开 DM session、不进用户收件箱（测试钉住）。DND / 全局开关 / 暂停 / 忙 / 频控 / 层级都有单测 |
| 主页第四栏怎么渲染 | 宿主 payload 新增可选 `homeAutomations: [BeautifulAgentHomeAutomationPayload]?`（`id` / `botID` / `botName` / `title` / `when` / `isPaused` / `runCount` / `lastRunAtMs`），`when` 由 `BotAutomationPlanner.triggerLabel` 在 Swift 侧算好（`每天 09:00`、`工作日 09:00`、`每周一 09:00`、`每小时 :15`、`cron */15 * * * *`、`文档保存时`…），WebUI 不做文案逻辑。`ButlerCommandHubView` 只在有真实数据时传数组，**没有自动化就传 `nil`**；`ButlerHomeView` 只在 `automations.length > 0` 时渲染「自动化」一栏，沿用既有 `bf-card is-list` / `bf-item` 样式（一卡一盒、无图标、无 emoji、无 hover 动效、无小字解释） |
| 测试 | 追加 13 个：① 时间表槽位（hourly / daily / weekdays / weekly 的到点、跨天、周末不跑、同槽只跑一次、事件型不占槽位）；② cron 方言（`*/15`、`0 9`、`9-18`、`9,18` 可解析；日 / 月 / 星期字段、字段数不对、越界、`*/0`、空串一律 `nil`；上一分钟命中也算到点）；③ 事件匹配 + 冷却 + 创建校验（缺事件 / 坏 cron / 空字段拒绝、越界钳制）；④ 闸门纯函数（暂停 / 全局关 / DND 23:30 与 03:00 / bot 停用 / 忙 / 频控各自的挡法；层级判据；下属 bot 不受 DM 预算影响）；⑤ CRUD 与持久化（跨实例可见、暂停 / 恢复落库、删除、未知 id 返回 false）；⑥ butler 自动化投递进自己的会话 + 花掉共享预算后第二次被挡；⑦ 下属 bot 自动化只写看板、不开 DM、不投递任何消息；⑧ DND / 暂停 / 全局开关三道挡板，最后打开才跑；⑨ 事件轮在一个冷却窗口内只跑一次、别的信号不触发；⑩ 主页 payload 往返 + 无自动化时字段缺席；⑪ metadata 向后兼容（旧 `[AppliedActionReceipt]` 数组与 `[]` 仍可解码）；⑫ bundle 含 `homeAutomations` / `自动化` / `Automations` 且禁用项仍在；⑬ 扩展源码暴露四个自动化动作且 `editor_action` 仍在 `toolNames` |
| 门禁 | `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` 退出 0：形式验证 `mode=diff files=12 errors=0 warnings=0 (clean)`；`✔ Test run with 167 tests in 7 suites passed`；`** TEST SUCCEEDED **` |
| 未验证 | 真实 App 未跑：生产 turn runner（harness 槽位 5 + 无人值守 prompt）**没有端到端验证**，只在单测里用注入 stub 覆盖了调度 / 闸门 / 投递 / 落库；自动化轮可能触发的 `ask_user` 只做了「进同一个 Needs-you 队列、标上 bot 与槽位」的兜底，没有实跑；槽位预算（每通道 4 个 slot daemon）被会议占满时自动化会拿不到槽位而跳过，这个分支没有单测；60s 轮询与 600s 事件冷却是拍的，没有真实使用节奏数据；`when` 文案只在中文 / 英文两种语言下算过，没有 UI 截图核对；bundle 是在**仓库外的中转目录**构建的（见下一行），产物与就地构建应当一致但没有逐字节对比 |
| 环境坑（会影响后续任何 WebUI 重建） | 本机 `~/Desktop` 下的仓库里，**原生 `esbuild` 二进制读文件会被 macOS TCC 永久挂住**（`npx vite build` 零输出、CPU 0%、`esbuild src/types.ts` 同样挂住；`tsc --noEmit` 正常）。本次改为把 `WebUI/beautiful-agent`（含 `node_modules`）复制到 `/tmp` 中转目录构建，再把 `dist/index.html` 拷回 `CotEditor/Resources/BeautifulAgentUI.html`。后续若要就地重建，需要先给 `node_modules/@esbuild/darwin-arm64/bin/esbuild` 授权访问桌面文件夹 |
| 后续项 | ① 设置面板 / 主页还没有「新建自动化」入口，目前只能由 bot 通过 `editor_action` 创建；② 自动化结果目前是纯文本消息，没有结构化卡片（workReport / briefing）；③ cron 只支持 `分 时 * * *`，日 / 月 / 星期字段有意不做；④ 事件触发器只复用了现有三个信号，若要更多信号需扩 `ProactiveSignalKind`；⑤ 没有「自动化总开关」，目前复用 `proactive.messagingEnabled` + 单条暂停；⑥ 下属 bot 的自动化结果只进看板，尚未进总管的汇报汇总；⑦ 若要做「错过时段补跑」需要给槽位键加宽限窗口，现在只在同一槽位内有效 |


### 4.22 整仓形式验证审计转绿（2026-12-07，`--all` error 清零）

| 项 | 结果 |
|---|---|
| 背景 | `./Scripts/verify.sh --all` 一直是红的：默认 `--diff` 只审改动行，整仓审计从未被当成门禁跑过。修复前 `mode=all files=512 errors=26 warnings=56`；修复后 `mode=all files=512 errors=0 warnings=64`（exit 0）。**只动结构与字号，行为不变；`Scripts/formal-verify.py` 与任何阈值一行未改** |
| 修复前 error 按规则 | `ARCH_FUNCTION_LENGTH` 10（> 260 行）、`TYPOGRAPHY_MIN_READABLE_SIZE` 8（< 9.5pt）、`PERF_NO_FORMATTER_IN_BODY` 5、`NO_TWITCHY_HOVER_MOTION` 2、`PERF_NO_SYNC_IO_IN_BODY` 1 |
| 修复前 error 按文件 | `UserAvatarToolbarView.swift` 5、`ButlerCommandHubView.swift` 2、`AIBotsSettingsView.swift` 2、`SyntaxHighlightEditView.swift` 2，其余 15 个文件各 1（`CotAgentCoordinator` / `PiRPCSession` / `AgentUIComponents` / `BeautifulAgentWebView` / `GlassFolderCardView` / `AIHotNewsService` / `CotMarketDataClient` / `MinimalCloseConfirmSheet` / `NavigationBar` / `DocumentWindowController` / `VimEngine` / `AboutView` / `AIEndpointEditorView` / `MemoryStarMapSettingsView` / `SyntaxOutlineEditView`） |
| 超长函数怎么拆（10 处，全部拆成同类型里的兄弟方法 / 计算属性，调用位置不变 → 求值顺序与状态订阅不变） | ① `CotAgentCoordinator.executeSingle` 286→231：`convert_tab` / `open_board` / `open_document` / `insert_to_editor` 四个 case 原样搬进新 `executeDocumentAction(_:)`，父 switch 一行转发；② `ButlerCommandHubView.buildHostState` 306→247：消息 + 流式草稿搬进 `buildMessagePayloads() -> (messages:isActiveSessionStreaming:)`；③ `ButlerCommandHubView.buildCallbacks` 341→202：共享发送闭包搬进 `makeSendHandler()`，会议 / 贴纸两组回调搬进 `installMeetingRoomCallbacks(into:)` 与 `installStickerAndBotCallbacks(into:)`（`inout` 传同一个 `cb`，`cb.onSend` 仍不捕获 `cb`）；④ `BeautifulAgentWebView.userContentController` 344→248：14 个 workspace / session 消息 case 搬进 `handleWorkspaceAndSessionMessage(type:dict:)`；⑤ `DocumentWindowController.toolbar(_:itemForItemIdentifier:willBeInsertedIntoToolbar:)` 452→245：`workspaceCenterToolbarItem(for:)`（9 个 case）+ `textFormatGroupToolbarItem(for:)`（4 个 case）；⑥ `VimEngine.handle(character:)` 360→216：pending 段拆成 `resolvePendingOperation(character:textView:)` 与 `resolvePendingPrefix(character:)`，都返回 `Bool?`（`nil` = 未消费），顺序保持「replace → mark → 数字 → find → text object → operator → g/z/Z/></<」；⑦ `AIBotsSettingsView.expandedFormBody` 316→75：`apiKeyRow` / `modelRow` / `endpointRow`；⑧ `AIEndpointEditorView.body` 321→200：`protocolRow` / `modelRow`（仍是 `Grid` 的直接 `GridRow` 子节点，没有把 `GridRow` 藏进 `some View`）；⑨ `UserAvatarToolbarView.body` 402→225：`identityFooter(active:studioTokens:)` / `commandDock(recent5:studioTokens:)` |
| 字号怎么抬（8 处，全部 ≥ 9.5pt） | `AgentUIComponents` 8.5→9.5、`GlassFolderCardView` 8→9.5、`MinimalCloseConfirmSheet` 8.5→9.5、`NavigationBar` 8.5→9.5、`AIBotsSettingsView` 9→9.5、`MemoryStarMapSettingsView` 9→9.5、`UserAvatarToolbarView` 两处 9→9.5 |
| Formatter / 同步 IO（6 处） | `PiRPCSession`：`CotSwiftToolFallback.stockCandidateRegexes`（`nonisolated(unsafe) static let`，编译一次，顺序与「编译失败就跳过」的语义不变）；`CotMarketDataClient`：`usTencentSuffixRegex` static let；`SyntaxHighlightEditView` / `SyntaxOutlineEditView`：新增 `private static func isInvalidRegularExpression(_:)`（校验移出 `body`，判断式完全等价）；`AboutView`：`Data(contentsOf:)` 移进 `private func loadCredits()`，`.task { self.loadCredits() }` |
| hover 动效（2 处） | `UserAvatarToolbarBadgeLabel` 删掉两处 `.scaleEffect(self.isHovered ? …)`（规则要求 hover 时表面不跳）；保留光环透明度 hover 反馈与既有 `.animation(…, value: isHovered)` |
| allow 注释（1 条，非 UI 误报） | `AIHotNewsService.swift` `triggerCoverLoadIfNeeded` 上方：`allow(ARCH_FUNCTION_LENGTH)`。**真实函数只有 59 行（2867–2925）**；扫描器把 `preloadFeedResources` 里 Accept 头字面量 `"image/webp,image/jpeg,image/png,image/*;q=0.8"`（第 2386 行）中的 `/*` 当成块注释开头，之后的 `*/` 远在文件末尾，括号深度一路不回收，于是这个 span 被量到 3677 行（811 行）。改源码去绕开扫描器的字符串解析会动到无关的 HTTP 头与提示词，故只在此处加带具体原因的 allow |
| 剩余 warning（64 条，只报告不修） | `ARCH_FUNCTION_LENGTH` 48（全是 141–260 行的函数，含本轮从 error 降级下来的 8 个：`executeSingle` 231 / `userContentController` 248 / `buildHostState` 247 / `buildCallbacks` 202 / `toolbar` 245 / `handle` 216 / `AIEndpointEditorView.body` 200 / `UserAvatarToolbarView.body` 225；新抽出的 helper 全部 ≤ 140 行，没有新增 warning）、`TYPOGRAPHY_TABULAR_DIGITS` 10、`PERF_NO_ANYVIEW_ERASE` 4、`NO_DECORATIVE_EMPTY_ICON` 2。按文件：`DashboardNewsCenterView` 4、`EditorTextView` 3、`AnalyticsDashboardView` 3、`VimEngine` 3、`AISettingsView` 4（3 tabular + 1 length），其余见审计输出 |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0（`mode=all files=512 errors=0 warnings=64`）；② `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` → exit 0：`mode=diff files=19 errors=0 warnings=0 (clean)`、`✔ Test run with 167 tests in 7 suites passed`、`** TEST SUCCEEDED **`（无 skip） |
| 未验证 | 真实 App 未跑：字号 8/8.5/9→9.5pt 与删掉 hover `.scaleEffect` 的观感没有截图核对；`identityFooter` / `commandDock` / `protocolRow` 等抽出后的 SwiftUI 布局没有实跑核对（只保证结构等价 + 编译 + 现有 167 个测试通过）；`CotSwiftToolFallback` / `CotMarketDataClient` 的 regex 改为 static let 后没有新增单测（语义等价，靠编译与既有测试兜底）；`AIHotNewsService` 那条 allow 依赖扫描器当前的字符串解析行为，若日后扫描器修好 `/*`-in-string，这个 allow 就变成冗余（不影响正确性） |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；未新增测试（本轮是纯结构拆分 + 字号，行为不变）；未读仓库文件做测试；WebUI 与 bundle 一行未动；M4 并行 / 槽位 / 提问 / 去重、M5 记忆语义、harness 方言与 argv、自动化调度一行未动 |


### 4.23 里程碑之后②a结果（2026-12-07，总管 → worker 委派闭环）

| 项 | 结果 |
|---|---|
| 闭环怎么走 | 总管在动作队列里发 `delegate_bot_task`（`CotAgentCoordinator` 不变）→ `CotAutonomousAgentEngine.runDelegatedTask` 建一条 `delegation:<botID>:<uuid>` 任务并**立刻落一行 `queued` 看板行**→ 状态机 `begin` 进 `running`（同时 `CotButlerProactiveEngine.startWorker`，主页「进行中」与看板时间线可见）→ worker 通过可注入的 `workerTurnRunner` 在**自己的 bot workspace** 里跑一轮无人值守 harness 回合（生产：`PiKernelManager.runRPCTurn(workingDirectory: <bot workspace>, concurrentSlot: 6, botID:)`；单测注入 stub）→ 结果写进 `<bot workspace>/delegation/<task>.md` 并落一份「AI交付件」内部文档 → 状态机 `complete` / `fail` → **一次且仅一次**回注总管会话（`receiveProactiveMessage(fromBotID: butler, countsAsUnread: false)`） |
| 状态机（纯函数 + 单测） | `DelegatedTaskPhase`（queued / running / completed / failed）+ `DelegatedTaskFailureKind`（workerUnavailable / botUnavailable / emptyResult / workspaceViolation / cancelled / unknown）+ `DelegatedTaskStateMachine`（`canTransition` / `begin` / `complete` / `fail` / `requeue` / `shouldAutoRetry` / `canRetry` / `markReported` / `reportMarker` / `boardStatus` / `rowDetail` / `classify` / `record(from:)`）。合法转移只有 queued→running、running→completed、running→failed、failed→queued；**总尝试上限 `maxAttempts = 3`**（自动重试 + 手动重试共用同一个预算）；只有 `workerUnavailable` / `emptyResult` / `unknown` 会自动重试，`botUnavailable` / `workspaceViolation` / `cancelled` 第一次就停（但仍可手动重试）；非法转移一律返回 `nil` 而不是改状态 |
| 结果回注幂等 | 每条回注带 `ButlerMessageMetadata.delegationTaskID = "<taskID>#<attempt>"`（metadata 新增可选字段，旧 `[AppliedActionReceipt]` 数组 JSON 仍可解码，`encodeMetadata` 的「全空才退回 receipts」判定同步加了一项）。回注前先看总管会话里有没有同 marker（`hasReported`），落库后写 `reported_at`；同一 attempt 绝不汇报两次，重试后的新 attempt 用新 marker。中间失败尝试**只在看板留痕，不回注**（不刷屏）；只有终态（完成 / 预算耗尽）回注一次 |
| 失败重试与留痕 | 自动重试在同一次 `runDelegatedTask` 内循环；`retryDelegatedTask(id:)` 提供手动重试（仅 `failed` 且 `attempt < maxAttempts`）。痕迹：`autonomous_agent_tasks` 新增 `goal` / `attempt` / `failure_kind` / `failure_detail` / `workspace_path` / `reported_at` 六列（`ensureAutonomousTaskColumnsExist()` 走既有 `tableColumns` + `ALTER TABLE` 迁移模式），`requeue` 保留失败原因只释放 `reported_at`，失败消息与完成消息在总管会话里各留一条 |
| 层级与 workspace 边界 | worker 全程**不开 DM session、不联系用户**：回注永远以 `fromBotID: butler` 落进总管会话，`countsAsUnread: false`（不发通知、不动频控 ledger、不动 DND）；即使委派给 `weeklyReport` 这类「本来能私聊」的 bot 也一样（单测钉住）。文件写入只走 `BotWorkspaceSandbox`（`resolve` / `isInside` / `write`，两端都 `standardizedFileURL + resolvingSymlinksInPath` 后再比前缀）：`..` 逃逸、绝对路径、`~`、空路径一律拒绝且**不产生任何外部文件**；写入失败按 `workspaceViolation` 判失败（不自动重试） |
| 与 ②b 的边界 | 本刀**不做** git worktree 隔离（worker 仍在 `BotWorkspaces/<botID>` 里跑，不是独立 worktree）、**不做** diff 行内批注、**不做**多 worker 并行调度与取消按钮。排队 / 进行中 / 完成 / 失败四个状态目前映射到看板时间线既有的三种 payload 状态（queued / running → `running`，completed → `done`，failed → `error`），WebUI 一行未动；「排队中 / 执行中」靠 `detail` 文案区分 |
| 测试（追加到 `ProactiveDispatchTests.swift`，共 6 个） | ① 状态机纯函数：合法 / 非法转移、attempt 上限、非可重试分类、`markReported` 二次拒绝、marker 按 attempt 唯一、`boardStatus` / `rowDetail` / `classify`；② `BotWorkspaceSandbox`：接受工作区内相对路径，拒绝 `../x`、`a/../../x`、`/etc/passwd`、`~/x`、空串，被拒写入外部零文件，工作区内可写可读；③ 引擎 happy path：worker 拿到自己的 workspace、产物落在工作区内、行 `completed` / `attempt == 1` / `reported_at` 已写、下属 bot **无 DM session**、总管会话恰好一条带 marker 的消息、ledger 前后一致、未读数 0、已完成任务 `retryDelegatedTask` 返回 nil 且消息数不变；④ 委派给 `weeklyReport` 仍不产生它的 DM；⑤ 全程失败：自动重试到 3 次、行 `failed` / `attempt == 3` / 失败原因落库、只回注一条终态失败、预算耗尽后手动重试被拒且不再回注；⑥ 不可重试失败第 1 次就停（`attempt == 1`），修好原因后手动重试第 2 次成功，总管会话按顺序留下 `#1` 失败与 `#2` 成功两条 |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0；② `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` → exit 0：`mode=diff files=5 errors=0 warnings=0 (clean)`、`✔ Test run with 173 tests in 7 suites passed`、`** TEST SUCCEEDED **`（无 skip；基线为 167 tests） |
| 未验证 | 真实 App 未跑：生产 `liveWorkerTurnRunner`（槽位 6 + 无人值守 worker prompt）**没有端到端验证**，只在单测里用注入 stub 覆盖了状态机 / 落库 / 回注 / 重试；槽位预算被会议（1–4）与自动化（5）占满时 worker 拿不到槽位会落到 `workerUnavailable` 并自动重试，这个分支没有单测；worker 回合里的 `ask_user` 事件被刻意忽略（prompt 也禁止提问），若模型仍然提问，回合会挂到超时——没有实跑验证；「排队」在 WebUI 上与「进行中」同为 `running`，没有独立视觉；`autonomous_agent_tasks` 的 `Codable` 新字段没有做旧 JSON 解码兼容（该结构体目前只走 SQLite，没有任何 JSON 编解码调用点）；崩溃 / 强退后停在 `queued` / `running` 的行不会自动恢复，只有 `failed` 能重试 |
| 后续项 | ① ②b：git worktree 隔离 + diff 行内批注 + 多 worker 并行 / 取消；② 给委派任务加 UI 入口（目前只能由总管通过 `delegate_bot_task` 发起）与失败卡片上的「重试」按钮；③ 崩溃恢复：启动时把停在 `queued` / `running` 的行按超时重排或标失败；④ 委派结果目前是纯文本 + workReport 卡片，产物文件只在 bot workspace 里，看板没有「打开工作区文件」入口；⑤ `attempt` 预算目前写死 3，没有按失败类型区分；⑥ 若要让「排队」在 UI 上独立可见，需要改 `BoardTimelineEvent.status` 契约并重建 bundle（本刀刻意不动 WebUI） |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；测试只追加到既有 `ProactiveDispatchTests.swift`；测试只用 `FileManager.default.temporaryDirectory`，不读仓库文件；WebUI 与 `BeautifulAgentUI.html` 一行未动（无需 /tmp 中转构建）；M4 并行 / 槽位 / 提问 / 去重、M5 记忆语义、自动化调度、harness 方言与 argv、频控 / DND 一行未动（委派用新槽位 6 消费既有槽位机制，未改任何槽位语义） |


### 4.24 文档窗口主工具栏 UI 优化（2026-12-07）

| 项 | 结果 |
|---|---|
| 背景 | 用户截图：主工具栏三个玻璃胶囊——左 5 个图标、中「Plain Text」语法弹出、右「字号滑块 + 终端 + 设置」。四个问题：① 滑块饱和绿填充 + 偏大白色圆钮，与整排单色线性图标不是一个语言；② 滑块与终端 / 设置挤在同一胶囊（字号属于文本格式，终端与设置属于工作区）；③ 左胶囊里看板实心、其它描边，线宽与视觉重量不一致；④ 语法弹出按钮字重与尺寸偏大 |
| 滑块 | 同文件新增 `TextScaleSlider`（`NSSlider` 子类，无新文件），只覆盖 `draw(_:)`：2pt 中性轨道（`labelColor` 0.18 未填充 / 0.5 已填充 / 按下 0.62）、11pt 圆钮（`controlBackgroundColor` 填充 + 1pt 发丝描边）、禁用时整体 0.45 降调；圆钮 x 直接取 `NSSliderCell.knobRect(flipped:)`，画出来的钮与 cell 追踪的钮不会漂移。行为不变：`isContinuous = true`、范围 0.6–3.0、`changeTextScale(_:)`、nil target 走响应链、`controlSize = .small`、宽 96；新增高度 18 约束，与图标 18pt 画布对齐 |
| 分组 | 进程内探针实测 macOS 26 规则：`.space` **不**分胶囊；`NSPopUpButton` 项永远独占一个胶囊并把两侧切开；`NSToolbarItemGroup` 项自己成胶囊；`isNavigational = false` 的项会被甩到尾部区域。所以「语法 + 滑块同胶囊」在不改弹出按钮的前提下做不到（用 group 同时包两个 subitem 也仍各占一个胶囊）。采用：把 `.textScale` 包成**单 subitem 的 `NSToolbarItemGroup`**（identifier 不变、动作不变），默认顺序不动（`.syntax` 与 `.textScale` 本来相邻），结果 4 个胶囊：5 图标 ｜ 语法 ｜ 字号 ｜ 终端+设置 |
| 图标 | `WorkspaceCenterIcons` 统一到单一 `symbolPointSize = 14.5` / `symbolWeight = .medium`（原先 14.0–14.5 混用，active 态还额外跳到 `.semibold`）；active 态不再换实心变体（`lock.fill`→`lock`、`moon.fill`→`moon`、`doc.on.doc.fill`→`doc.on.doc`），只保留 accent 着色。`Round17FeatureTests.customToolbarVectorIconsRenderCrispImages` 的断言（18×18、rest `isTemplate == true`、active `isTemplate == false`）仍全部成立 |
| 语法弹出 | `controlSize = .small` + `font = NSFont.systemFont(ofSize: 13)`（regular），控件高度与相邻 18pt 图标行对齐 |
| 结构 | `.syntax` / `.textScale` 两个 case 从 `toolbar(_:itemForItemIdentifier:willBeInsertedIntoToolbar:)` 抽到新兄弟方法 `textFormatControlsToolbarItem(for:willBeInsertedIntoToolbar:)`（`flag` 原样传下去，自定义工具栏面板的副本路径不变）；`toolbar` 245→262 行触发 `ARCH_FUNCTION_LENGTH` error（> 260），抽完回到约 207 行 |
| 截图核对（屏幕截图没截到） | `screencapture -x` / `screencapture -R` / `osascript do shell script` / `CGDisplayCreateImage` 全部失败：`could not create image from display`；`log show` 显示 TCC 把请求归到宿主进程 `com.stablyai.orca`，`kTCCServiceScreenCapture` 的 `AUTHREQ_RESULT authValue=2`（拒绝）。改用**进程内**核对：把真实源码里的 `TextScaleSlider` 与 `WorkspaceCenterIcons`（HEAD 版 / 工作区版各一份）抽出来编译成独立 AppKit 进程，`cacheDisplay` 抓 theme frame 顶部 64pt 条带（不受 TCC 限制），同时 dump `NSToolbarPlatterView` / `NSToolbarItemViewer` 的 frame |
| 探针结论 | HEAD 默认顺序 = 3 胶囊：`x=94 w=174.5`（5 图标）、`x=281 w=87`（语法）、`x=378 w=164`（滑块 + 终端 + 设置）——与用户截图一致；改动后 = 4 胶囊：5 图标 ｜ 语法 ｜ `NSToolbarItemGroupView`（滑块，w=96）｜ 终端+设置（w=63.5）。离屏条带渲染也确认：滑块由「粗灰轨道 + 大白钮」变成「细中性轨道 + 小圆钮」，语法按钮变小变轻 |
| 拖动行为 | 探针里直接驱动 `NSSliderCell.startTracking / continueTracking / stopTracking`：before（`NSSlider`）与 after（`TextScaleSlider`，位于 group 内）都是 `1.0 → 3.0`；`isContinuous` / `isEnabled` / 范围 `0.6–3.0` 完全一致 |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0：`mode=all files=512 errors=0 warnings=64`（与 §4.22 基线一致；中途曾因 `toolbar` 262 行报 1 个 error，抽方法后清零）；② `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` → exit 0：`mode=diff files=8 errors=0 warnings=0 (clean)`、`✔ Test run with 173 tests in 7 suites passed`、`** TEST SUCCEEDED **`、`==> Formal verification & test gate succeeded.`（无 skip） |
| 未验证 | 真实 App 没跑起来截图（见上）；胶囊布局是在**复刻同一套 item 配置**的独立窗口里验证的，没有在真实 `DocumentWindowController` 里 dump 过 platter；`NSToolbarItemGroup` 包住 view 型 subitem 后在自定义工具栏面板里的显示样式没有实跑核对；用户若已有自定义工具栏配置（`autosavesConfiguration = true`，identifier `Document.personal.14`）不会被重排——`.textScale` identifier 没变，老配置仍能解析成新的 group，但顺序仍是用户自己排的（本次截图的排布与默认顺序一致） |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；未新增 / 未修改任何测试；测试与探针都没有读仓库文件；WebUI 与 bundle 一行未动；AI / harness / 记忆 / 自动化 / 会议并行代码一行未动（工作区里另外 5 个文件的未提交改动不属于本刀，未触碰）；未 commit、未 push |


### 4.25 里程碑之后③结果（2026-12-08，自动化独立总开关 + 新建自动化表单）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotLocalDatabase.swift`（`ConfigKey.botAutomationsEnabled`）、`CotProactiveDispatchService.swift`（`BotAutomationBlockReason.automationsDisabled` / `blockReason` 加 `isAutomationEnabled` / 新纯类型 `BotAutomationDraft` / `BotAutomationService.isEnabled` + `create(draft:)`）、`AIBotsSettingsView.swift`（「自动化」开关行）、`ButlerCommandHubView.swift`（工具栏菜单项「新建自动化…」+ 独立窗口 `BotAutomationFormView`）、`ProactiveDispatchTests.swift`（追加 3 个测试）、`plan.md`；无新增源文件；harness 方言与 argv、M4 并行 / 槽位 / 提问 / 去重、M5 记忆语义、委派闭环、WebUI 与 bundle 一行未动 |
| 总开关语义（独立于「主动消息」） | 新配置键 `ai.botAutomations.enabled`（缺省 `true`，只有显式 `false` / `0` 才算关），`BotAutomationService.isEnabled` 读写它；`blockReason` 新增入参 `isAutomationEnabled`（默认 `true`，旧调用点与旧测试一行未改），**最先判定**：`automationsDisabled` 优先于 `paused` / DND / 频控。**「主动消息」开关现在只挡会真正私聊用户的回合**（`canMessageUserDirectly` 为真的 butler / weeklyReport）：下属 bot 的看板回合既不花也不受主动预算，关掉主动消息不再连带停掉它们。DND / 频控 / 层级语义**未放宽**：DND 仍对所有回合生效（含看板回合），预算仍只有 DM 回合花 |
| 新建表单放在哪 | 工具栏胶囊右键菜单新增「新建自动化…」，开一个原生独立窗口（照 `BotMemoryHistoryView` 的形状：`NSWindow` + `NSHostingController`，每次新建、关闭即释放）。没有走 WebUI：字段校验与落库都在 Swift 侧纯类型里，可被单测钉住；也不需要重建 bundle。字段：Bot（`allUnifiedBots(includeDisabled: false)`，默认选中总管）、名称、任务、触发（定时 / 事件分段）、频率（每小时 / 每天 / 工作日 / 每周 / cron）、时间（两个 Stepper，等宽数字）、星期（仅每周）、cron 文本框（仅 cron）、事件（文档保存 / 行情刷新 / 回合结束）。无 emoji、无小字解释、无 hover 动效、字号 13pt；拒绝原因用一行次要文字显示（cron 只支持「分 时 * * *」／Bot、名称与任务都不能为空） |
| 表单 → 记录的单一映射 | 新纯类型 `BotAutomationDraft`（`nonisolated struct`，全部字段带默认值）：`makeRecord(now:)` 是表单字段变成 `BotAutomationRecord` 的**唯一**入口——定时草稿不带事件、事件草稿忽略频率字段、越界时分星期由 `makeRecord` 钳制、坏 cron / 空字段返回 `nil`（不写盘）。`BotAutomationService.create(draft:)` 落库；原有 `create(botID:title:…)` 改为构造 draft 后转发，行为不变（既有测试全绿） |
| 测试 | 追加 3 个：① draft 映射与校验（定时 / 每周 / cron / 事件各自落对字段、越界钳制、空白与坏 cron 一律 `nil`）；② `create(draft:)` 落库、拒绝时不写任何行；③ 总开关——`blockReason(isAutomationEnabled: false)` 恒为 `.automationsDisabled`（含已暂停记录）、主动消息关掉时 DM 回合被挡而看板回合照跑、总开关关掉后跨实例仍关且什么都不跑、重新打开后等待中的回合才跑 |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0：`mode=all files=512 errors=0 warnings=64`（与 §4.22 基线一致）；② `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` → exit 0：`mode=diff files=5 errors=0 warnings=0 (clean)`、`✔ Test run with 176 tests in 7 suites passed`、`** TEST SUCCEEDED **`（基线 173 tests，+3） |
| 未验证 | 真实 App 未跑：表单窗口的排版 / 控件宽度 / Stepper 观感没有截图核对；设置面板「自动化」行的位置与相邻两行一致但没实跑；表单只做「新建」，没有暂停 / 删除 / 编辑入口（暂停 / 删除仍只能由 bot 通过 `editor_action` 发起，主页自动化栏只读）；生产 turn runner 仍未端到端验证（沿用 §4.21 的未验证项）；表单不校验 bot 是否可用（停用 bot 的自动化仍可创建，由 `botDisabled` 闸门在运行期挡） |
| 后续项 | ① 表单的编辑 / 暂停 / 删除入口；② 主页自动化栏加「新建」按钮（现在入口只在工具栏菜单）；③ 「主动消息」开关对看板回合不再生效是本刀的有意语义变更，若要恢复旧行为需把 `reachesUser` 判据从 proactive 闸门上去掉；④ 事件触发器仍只有三个既有信号；⑤ cron 仍只支持 `分 时 * * *` |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；测试只追加到既有 `ProactiveDispatchTests.swift`；测试只用 `FileManager.default.temporaryDirectory`，不读仓库文件；WebUI 与 `BeautifulAgentUI.html` 一行未动；频控 / DND / 层级语义未放宽 |

### 4.26 里程碑之后②b结果（2026-12-08，委派 worktree 隔离 + diff 行内批注回注）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotAutonomousAgentEngine.swift`（新纯类型 `DelegatedWorktreePlan` / `DelegatedWorktreeHandle` / `DelegatedDiffLine` / `DelegatedDiffFile` / `DelegatedDiffNote` / `DelegatedDiffAnnotation` + git 层 `DelegatedWorktree`；`DelegatedWorkerTurnRequest.worktreePath`；`DelegatedWorkerPrompt.systemPrompt` 加隔离说明；`runDelegation` 每回合切 worktree、`completeDelegation` / `reportBackIfNeeded` / `saveDelegationDocument` 带 diff 报告；生产 runner 的 `workingDirectory` 改指 worktree）、`ProactiveDispatchTests.swift`（追加 5 个测试）、`plan.md`；无新增源文件；状态机 / 尝试预算 / 回注幂等 / 层级语义 / 频控 / DND、M4 并行、自动化、harness 方言、WebUI 与 bundle 一行未动 |
| 三处设计选择（用户拍板） | ① **把 bot 工作区引导成 git 仓库**（`git init` + 基线 commit），每个委派回合切独立 worktree —— 永远隔离、永远有 diff；② **保留 worktree 与分支，不自动合并**，改动只以 diff 形式回注，由人／总管决定是否落地；③ **批注纯确定性规则**，无额外模型回合 |
| worktree 隔离怎么落地 | `DelegatedWorktreePlan.make(taskID:attempt:workspace:)`：worktree 落在**工作区旁边**（`BotWorkspaces/.cot-worktrees/<bot>/<slug>-a<attempt>`），永不在工作区内部；分支 `delegation/<slug>-a<attempt>`，slug 只含 `[A-Za-z0-9_-]`（48 字上限，全非 ASCII 时回退 `task`），因此 ref 不会被 git 拒绝；**每次尝试一条分支**，重试不继承上一回合的脏改动。`DelegatedWorktree.ensureRepository` 只在工作区**不是自己的仓库**时 `git init`（写本地 `user.email` / `user.name` / `commit.gpgsign=false`），然后 `add -A` + `commit --allow-empty` 建基线；`add` 走 `git worktree add -q -b <branch> <path> <base>`；`diff` 先在 worktree 里 `add -A`（含新文件、尊重 `.gitignore`）再 `diff --cached --no-color --no-ext-diff -U3 <base>`。任何一步失败（无 `/usr/bin/git`、非目录、命令非零）→ **回退到今天的行为**（就地跑、无 diff），委派本身不会因此失败。git 调用是同步 `Process`，先 `readDataToEndOfFile` 再 `waitUntilExit`，大 diff 不会死锁 |
| 行内批注（纯函数） | `DelegatedDiffAnnotation.parse` 把 unified diff 解析成文件 / 行（保留 old / new 行号，识别 `new file mode` / `deleted file mode` / `Binary files … differ` / `+++ /dev/null` / 带引号路径 / `\ No newline`）。`notes(for:)` 五条确定性规则：越界路径（`..` 段、绝对路径、`~`）、整文件删除、二进制改动、改动超过 400 行、新增行命中密钥正则（`api_key` / `secret` / `token` / `password` + 8 位以上值、`sk-…`、PEM 私钥头；正则 `nonisolated(unsafe) static let` 编译一次）。`report(files:notes:)` 渲染成回注正文：每个文件一行 `path +a −r`，文件级批注紧跟表头，行级批注紧跟它所属的那一行；上限 20 个文件 / 每文件 60 行 / 每行 160 字符，超出部分明确写「还有 N 行未展开」「另有 N 个文件未展开」，不静默截断。**命中密钥规则的行在回注里只保留键名，值被 `redact` 换成 `••••`**（批注 detail 也只写「疑似密钥」，从不回显值） |
| 回注到哪 | ① 总管会话消息正文追加 diff 报告（`workReport` 卡片与 metadata 契约不变，WebUI 一行未动、无需重建 bundle）；② 「AI交付件」文档追加 `## 工作区改动` 段落，diff 报告因此可长期回看；③ `AutonomousWorkReportPayload.steps` 多一条「隔离 worktree 分支 …，改动以 diff 回注」。产物文件 `delegation/<task>.md` 仍写主工作区（与 §4.23 一致） |
| 测试 | 追加 5 个：① 计划（worktree 在工作区外、分支 ref 合法、每次尝试独立、非 ASCII / 全分隔符回退）；② diff 解析与五条规则（行号、增删计数、删除 / 新建 / 二进制识别、密钥批注落在正确的 new 行号、批注不回显密钥值、越界判定、400 行阈值）；③ 报告渲染（行级批注紧跟所属行、文件级批注在表头下、密钥值被遮蔽、长文件与多文件截断有明示）；④ 真实 git（临时目录里 `add` worktree、基线内容一致、worker 改动只出现在 worktree、主工作区逐字节不变、diff 含新增与修改文件、第二次尝试另起分支、非目录被拒）；⑤ 引擎端到端（stub worker 真写文件：拿到非空 worktreePath 且在工作区外、主工作区没有 worker 写的文件、总管消息与交付文档都带批注 diff、密钥值不在回注里、steps 变 3 条） |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0：`mode=all files=512 errors=0 warnings=64`（与 §4.22 基线一致）；② `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` → exit 0：`mode=diff files=7 errors=0 warnings=0 (clean)`、`✔ Test run with 181 tests in 7 suites passed`、`** TEST SUCCEEDED **`（基线 176，+5） |
| 未验证 | 真实 App 未跑：生产 `liveWorkerTurnRunner` 仍未端到端验证（单测注入 stub）；`git worktree add` 在真实 bot 工作区（含大文件 / 已有 `.git` / 用户自建仓库）上的耗时与体积没有实测；git 不可用时的回退路径只有 `ensureRepository` 的非目录用例覆盖，没有跑「完全没有 `/usr/bin/git`」的分支；worktree 与分支**不清理**（成功、失败都保留），长期会累积磁盘占用；批注只覆盖五条规则，语义风险（改错文件、逻辑回归）不在规则范围内；`git diff` 对带空格 / 非 ASCII 路径的解析只覆盖了带引号形式，没有真实样本 |
| 后续项 | ① worktree / 分支的清理与「落地（合并 / 打补丁）」入口（现在只能人工在终端里处理）；② 失败回合的 worktree 也保留，需要一个「查看失败现场」的入口；③ 批注规则可扩（改动集中在一个文件、跨文件重命名、删除多于新增等）；④ 若要模型审 diff，需要另起一次无人值守回合并处理失败回退（本刀刻意不做）；⑤ 事件冷却 / 尝试上限等策略校准仍待真实数据 |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；测试只追加到既有 `ProactiveDispatchTests.swift`；测试只用 `FileManager.default.temporaryDirectory`（真实 git 也只在临时目录里跑），不读仓库文件；WebUI 与 `BeautifulAgentUI.html` 一行未动；层级语义（worker 不开 DM、不联系用户、回注只落总管会话且 `countsAsUnread: false`）与 §4.23 完全一致 |

### 4.27 里程碑之后④结果（2026-12-09，omp 审批可答复通道）

| 项 | 结果 |
|---|---|
| 改动文件 | `PiRPCSession.swift`（`launchArguments` 加 `asksToolApproval`；新纯类型 `PiToolApprovalAnswer`；`PiExtensionUIRequest.isToolApproval`；`handleExtensionUIDialog` 分流；`spawnDaemon` 只给 butler 主 daemon 传审批开关）、`CotButlerManager.swift`（`ButlerNeedsYouPayload.isToolApproval`；`recordNeedsYouRequest` 透传；`answerNeedsYou` 审批分支）、`Round35AIBackendAndDashboardHeroTests.swift`（改 1 个既有 omp 端到端测试 + 追加 3 个）、`ProactiveDispatchTests.swift`（追加 2 个）、`plan.md`；无新增源文件；pi 的 argv、`--no-ui` 规则、提问路由、`rpc_chunk` 重组、子 agent、频控 / DND / 层级语义、WebUI 与 bundle 一行未动 |
| 两处设计选择（用户拍板） | ① **`--approval-mode always-ask` 只给 butler 主回合（槽位 0）的 omp daemon**；槽位 daemon（会议 1–4、自动化 5、委派 6）argv 与今天逐字节相同。② **只有主回合的审批框升级成 Needs-you 卡片**，其余 daemon 一律显式拒绝。自定三点：`Deny` → `cancelled`；**不设超时**（回合中止 / daemon 回收时按既有 `cancelPendingExtensionUI` 拒绝并把卡片标 expired）；回注形态不动 WebUI |
| argv 怎么变 | `launchArguments(..., asksToolApproval:)` 默认 `false`，因此所有既有调用点与既有测试的 argv 逐字节不变。`asksToolApproval == true` 时 omp 追加 `--approval-mode always-ask`，并且**不再加 `--no-ui`**（`--no-ui` 下 `ctx.hasUI == false`，审批框根本到不了宿主）。pi 分支完全不受影响（它本来就 `--no-approve`，永不弹审批） |
| 分流规则（纯判定 + 接线） | `handleExtensionUIDialog` 先算 `isApproval = dialect.isToolApprovalDialog(title:options:)`（判定逻辑未改）。**审批 + 非（butler 且主槽位）→ 立即 `extension_ui_response{cancelled:true}`**（与今天一致）；审批 + butler 主槽位 → 走与 `ask_user` 相同的挂起路径进 Needs-you 队列，只是**不再要求 `inFlightAskUser` 归属**（审批不是 `ask_user` 工具发起的）；问题框的既有归属判定与拒绝规则一行未改 |
| 答复映射（纯函数） | `PiToolApprovalAnswer.reply(for:)`：**只有以 `Approve` 开头的答案（大小写不敏感，含 omp 自己的 `Approve bash for this session`）才批准**，其余——`Deny`、自由文本、空答案、`nil`——一律 `cancelled: true`。自由文本永远不会误批准一次工具调用 |
| 卡片与状态 | `ButlerNeedsYouPayload` 新增可选 `isToolApproval`（旧 JSON 无此键仍可解码；问题卡片编码时**不写**这个键）。`answerNeedsYou` 只在 `isToolApproval == true` 时走审批映射：批准 → `value` + 状态 `answered`；拒绝 → `cancelled` + 状态 `cancelled`。**问题卡片的状态语义刻意保持原样**（空答案仍算 `answered`），不借机改行为 |
| 测试 | 改 1 个：`ompDaemonNegotiatesChunksForwardsSubagentsAndEscalatesApprovalDialogs`——主 daemon 的审批变成 `.needsYou(isToolApproval: true)`、回答前日志里没有任何 `omp-approve-1` 应答、回答 `Approve` 后日志出现 `{"id":"omp-approve-1","value":"Approve"}` 且无 `cancelled`（轮询等 mock 消费 stdin）。追加 5 个：① 槽位 daemon 仍显式拒绝且不产生 `.needsYou`、回合照常收口；② argv（主回合带 `--approval-mode always-ask` 且无 `--no-ui`、槽位与其它通道不带、无宿主对话框的 daemon 仍 `--no-ui`、pi 不受影响）；③ `PiToolApprovalAnswer` 映射（Approve / 会话级 Approve / 大小写 / Deny / 自由文本 / 空 / nil）；④ butler 卡片（批准、拒绝三种写法、问题卡片语义不变、`payload.isToolApproval` 标记）；⑤ payload 向后兼容（旧 JSON 解码为 `nil`、新字段往返、问题 payload 不写该键） |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0：`mode=all files=512 errors=0 warnings=64`（与 §4.22 基线一致）；② `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` → exit 0：`mode=diff files=10 errors=0 warnings=0 (clean)`、`✔ Test run with 186 tests in 7 suites passed`、`** TEST SUCCEEDED **`（基线 181，+5） |
| 未验证 | 真实 omp 未跑：主回合 daemon 现在带 `--approval-mode always-ask` 且不带 `--no-ui`，这条 argv 组合在真实 omp 19.4.7 上**没有实跑验证**（探针结论来自 §4.16：always-ask + 有 UI 会弹 `extension_ui_request`；但真实 daemon 的启动、首个审批框的时序、批准后工具是否真的执行都没实测）。审批框会**阻塞主回合**，用户不回答就一直挂着（刻意不设超时）；卡片在 WebUI 里仍按普通 Needs-you 卡片渲染，没有「这是工具审批」的视觉区分（bundle 未改）。会话级 `Approve … for this session` 的作用域由 omp 决定，宿主不追踪也不撤销。`--approval-mode` 只影响 omp；pi 用户依旧没有审批概念 |
| 风险与回退 | 若真实 omp 在该 argv 下行为异常（启动失败 / 每个工具都弹框导致体验退化），回退只需把 `spawnDaemon` 的 `asksToolApproval: key.channel == .butler && key.isMain` 改回 `false`——`launchArguments` 的默认与 `handleExtensionUIDialog` 的槽位拒绝分支都保持不变 |
| 后续项 | ① 审批卡片的视觉区分与「记住本次会话」提示（需要重建 bundle）；② 审批超时策略（现在无超时）；③ 若要覆盖会议 / 自动化 / 委派，需要先解决「无人值守回合弹框无人应答」的挂住问题（当前一律拒绝）；④ 子 agent 控制（cancel / steer / 读 transcript）仍未做 |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；测试只追加到既有测试文件（另按新行为更新 1 个既有 omp 端到端断言）；测试不读仓库文件；WebUI 与 `BeautifulAgentUI.html` 一行未动；metadata / needsYou payload 向后兼容；层级与频控语义未动 |

### 4.28 里程碑之后⑤结果（2026-12-09，子 agent 控制：list / cancel / steer / transcript）

| 项 | 结果 |
|---|---|
| 改动文件 | `PiKernelManager.swift`（新纯类型 `PiSubagentControl` / `PiSubagentMarkers` / `PiSubagentCommandRequest` / `PiSubagentCommandOutcome`；`AgentHarnessSession` 加四个方法并给默认实现 `.unavailable`；`PiKernelManager` 四个透传 + `subagentCommand(_:)`）、`PiRPCSession.swift`（`subagentSnapshots` 状态、`handleSubagentFrame` 写列表标记、四个运行时命令、transcript 标记落盘、`listSubagents` 刷新标记）、`CotAgentCoordinator.swift`（`CotAgentAction.subagentID` / `message`；三个新动作；可注入 `subagentCommandRunner`；`executeSubagentAction`）、`PiCotToolsExtension.swift`（四个工具 + `toolNames` + 标记读取 / 轮询 helper）、`Round35AIBackendAndDashboardHeroTests.swift`（追加 4 个 + 1 个新 mock omp 脚本）、`ProactiveDispatchTests.swift`（追加 1 个）、`plan.md`；无新增源文件；提问路由、审批通道、`rpc_chunk` 重组、argv、频控 / DND / 层级、WebUI 与 bundle 一行未动 |
| 协议形状的来源 | 之前只探到「未知 id 回 `success:false`」，**成功形状是这次从本机 omp 19.4.9 二进制里内嵌的 RPC schema 读出来的**（不是猜的）：`get_subagents` → `{subagents: SubagentSnapshot[]}`（`id` / `index` / `agent` / `agentSource` / `description?` / `status` / `task?` / `assignment?` / `sessionFile?` / `lastUpdate` / `progress?` / `parentToolCallId?`）；`cancel_subagent{subagentId}` → `{cancelled: boolean}`（「不在运行」也是成功，值为 `false`）；`steer_subagent{subagentId, message}` → **成功无 data**，失败带消息；`get_subagent_messages{subagentId? | sessionFile?, fromByte?}` → `{sessionFile, fromByte, nextByte, reset, entries, messages}`，未知 id 抛 `Unknown subagent or session file unavailable: …`。三条硬校验：`subagentId` 必须是非空字符串、`steer` 的 `message` 必须非空、`fromByte` 必须是有限数 |
| 宿主侧怎么控制 | 纯类型 `PiSubagentControl` 负责**全部**载荷构造与响应解析（形状变了只在一处失败）；`PiRPCRuntime` 四个方法把命令发给**该 key 的 warm daemon**，并区分三种结果：`PiSubagentCommandOutcome.unavailable`（没有 warm daemon，或该家族没有子 agent 面——pi 恒是这一档）、`.rejected(内核原话)`、以及各自的成功值。**载荷本身不合法（空 id / 空指示）在宿主侧就拒绝**，不上线。`AgentHarnessSession` 协议加了四个方法并给默认实现，测试 stub 一行未改 |
| 模型怎么拿到结果（两段式，不新增桥） | ① **列表**走运行时标记：宿主每收到一个子 agent 生命周期 / 进度帧就更新内存快照，并写 `runtime/<stem>-subagents.json`；`list_subagents` 工具直接读它，模型立刻看到 id / 类型 / 状态 / 任务。② **中止 / 追加指示 / 读记录**走既有 `agent_command_queue`：`cancel_subagent` / `steer_subagent` 是即发即忘（效果由进度帧可见）；`read_subagent_transcript` 由宿主取回记录、渲染成纯文本并写 `runtime/<stem>-subagent-<slug>.transcript.txt`，工具**轮询该文件（mtime ≥ 请求开始时间，上限 6 秒 / 250ms 一次）**后把正文返回给模型。标记名只允许 `[A-Za-z0-9_-]{1,128}`，其余（含 `..`、`/`、`.`、超长）一律拒绝——宿主 `PiSubagentMarkers.slug` 与 TS 的 `SUBAGENT_ID_PATTERN` 是同一套规则 |
| 记录怎么渲染 | `PiSubagentControl.render`：角色分块的纯文本（`## [role]` + 文本片段，工具调用渲染成 `[tool_use: name]`），最多保留最后 200 条 / 20000 字符，超出时**明写**「只保留最后 N 条」「更早的消息因长度上限未展开」。空消息渲染成占位而不是丢弃 |
| 队列动作与回执 | `CotAgentAction` 新增可选 `subagentID` / `message`（旧 payload 仍可解码）。`executeSubagentAction`（抽出来以守住函数长度门禁）把三种动作映射成命令并按结果给回执：已中止 `stop.circle`、不在运行 `circle.dashed`、已追加指示 `arrowshape.turn.up.right`、记录条数 `text.alignleft`、内核拒绝 `exclamationmark.triangle` + 原话、`unavailable` 与空 id 直接不产回执。runner 可注入，测试不 spawn 任何进程 |
| 测试 | 追加 6 个：① 纯类型——四个载荷（含空值拒绝、`fromByte`、`sessionFile` 回退）、快照解析（丢无 id 项）、`cancelled` 三态、拒绝原文、记录解析（字符串 / 数组 / 空 / 非对象）、帧 → 快照、渲染截断；② 标记路径与 slug（主 daemon / 槽位 2 的文件名、越界与超长一律 `nil`、列表 JSON）；③ 生成的扩展暴露四个工具、读标记、轮询 mtime、超时常量、三个入队动作、id 白名单、**注册数 == `toolNames` 数**；④ **mock omp daemon 端到端**——列表 / 中止（运行中与不在运行）/ 追加指示（成功、空消息本地拒绝、未知 id 被内核拒绝）/ 读记录（解析 + 标记落盘），并断言命令带着正确 id 与 message 到达 daemon；⑤ 队列动作经注入 runner 的六种结果映射与空 id 拦截 |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0：`mode=all files=512 errors=0 warnings=64`（与 §4.22 基线一致）；② `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` → exit 0：`mode=diff files=13 errors=0 warnings=0 (clean)`、`✔ Test run with 191 tests in 7 suites passed`、`** TEST SUCCEEDED **`（基线 186，+5） |
| 未验证 | **真实 omp 上没有跑过这四个命令**（形状来自二进制内嵌 schema + mock daemon）：真实子 agent 的 `cancel` 是否真的硬杀、`steer` 是否真的把消息当作用户输入送达、`get_subagent_messages` 返回的 `AgentMessage` 真实结构（我的渲染只处理 `content` 为字符串或 `{type,text|name}` 数组）都没实测。控制只作用于**发起该回合的 daemon**（宿主默认 butler 主 daemon）；槽位 daemon 的子 agent 没有控制入口。读记录是**两段式**（工具入队 → 轮询标记），模型要多等一个队列轮询周期；队列被 drain 的时机决定 6 秒超时是否够用，没有真实节奏数据。宿主只订 `progress` 级帧，`subagent_event` 原始会话事件仍不转发 |
| 后续项 | ① 槽位 daemon（会议 / 自动化 / 委派）的子 agent 控制；② 把 transcript 也落成「AI交付件」文档以便长期回看；③ 若真实 `AgentMessage` 出现未知片段类型，需要扩 `message(from:)` 的渲染；④ 子 agent 卡片仍复用工具步骤样式，没有独立的「子 Agent」视觉 |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；测试只追加到既有测试文件；测试不读仓库文件（mock daemon 写在临时目录）；WebUI 与 bundle 一行未动；`AgentHarnessSession` 用默认实现扩展，既有 stub 一行未改 |

### 4.29 里程碑之后⑥结果（2026-12-09，四个策略旋钮的校准）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotLocalDatabase.swift`（四个 `ConfigKey` + 纯解析器 `PolicyKnob`）、`ButlerMeetingRoomManager+Execution.swift`（阈值参数化 + 轮次分组 + `MeetingReplyDeduplication.calibration` + 运行时读旋钮）、`CotMemoryStore.swift`（`shouldRun(..., quietInterval:)` + `calibrateQuietInterval` + 服务读旋钮）、`CotProactiveDispatchService.swift`（`calibrateEventCooldown` + `runEvent` 用校准冷却）、`CotAutonomousAgentEngine.swift`（`maxAttempts` 参数化 + `calibrateMaxAttempts` + 引擎读旋钮 + `PolicyCalibrationSamples`）、`CotLocalDatabase+StructuredMemory.swift`（`botMemoryHistoryTimestamps`）、`ButlerCommandHubView.swift`（`PolicyCalibrationReport` + 校准窗口 + 菜单项「策略校准…」）、`ProactiveDispatchTests.swift`（追加 6 个测试）、`plan.md`；无新增源文件；WebUI 与 bundle、argv、提问 / 审批 / 子 agent、频控 / DND / 层级语义一行未动 |
| 校准的四个旋钮（默认值全部不变） | ① 群聊复读去重阈值 `ai.meeting.dedupSimilarity`（缺省 0.6，合法 0.3–0.95）；② 夜间整理静默期 `ai.memoryTidyUp.quietIntervalSeconds`（缺省 900s，合法 60–3600s）；③ 事件触发冷却 `ai.botAutomations.eventMinIntervalSeconds`（缺省 600s，合法 60–3600s）；④ 委派尝试上限 `ai.delegation.maxAttempts`（缺省 3，合法 1–5）。`PolicyKnob` 纯解析：**未设置 / 空串 / 非数字 / `nan` 一律回退缺省，越界一律钳制**——一次坏校准既不会关掉行为也不会让它失控 |
| 校准策略（都是明写的策略，不是「真相」） | ① **去重**：房间里没有「这两条说的是同一件事」的标注，所以只做决策支持——把存储的 bot 回复按「不同 bot、120 秒窗口内」分组为轮次（房间不存轮次 id，这是**明示的启发式**），报告当前阈值会丢掉的回复占比、贴近阈值的最多 5 对回复，并推荐**在 15% 丢弃预算内尽可能低**的候选阈值（预算被击穿就退到最保守的 0.9）。② **静默期**：必须长于一次写入爆发内观察到的最长停顿（>1 小时的间隔视为两次爆发），向上取整到分钟并钳制。③ **事件冷却**：吞掉爆发间隔（≤1 小时）中最短的 90%，同时不触及跨会话的间隔，向上取整到 10 秒并钳制。④ **尝试上限**：最小的上限，使其之后的尝试贡献的成功数占比 < 5%——不再为几乎翻不了盘的尝试付费 |
| 样本从哪来（全是 App 自己的库） | 去重：全部会议会话的 `meeting_room_messages` payload → `MeetingRoomMessage` → `rounds(from:)`；静默期：`bot_memory_history` 的写入时间戳（新查询 `botMemoryHistoryTimestamps`）；冷却与尝试上限：`autonomous_agent_tasks` 行——`PolicyCalibrationSamples.automationGaps` 按 `automation:<recordID>:<epoch>` 的中段分组求相邻间隔，`delegationAttempts` 取终态委派行的 `(attempt, completed)`。**样本不足时一律返回 `nil`（显示「样本不足」、不提供「采用」按钮），不编造数字** |
| 界面 | 工具栏胶囊右键菜单新增「策略校准…」，原生独立窗口（照 `BotMemoryHistoryView` 的形状）。每行：旋钮名、当前值 → 推荐值、样本量、一行说明（去重行会写「当前阈值下会丢掉 X% 的回复；另有 N 对相似度贴近阈值」）、**「采用」**（写配置键）与**「恢复默认」**。13pt、等宽数字、无 emoji、无小字解释、无 hover 动效。窗口只读样本、写配置，不改任何代码路径的缺省行为 |
| 测试 | 追加 6 个：① `PolicyKnob` 回退 / 钳制 / 规范文本；② 轮次分组（不同 bot 同窗口成轮、同 bot 连说或超窗口断开、用户消息断轮）与丢弃预算（预算击穿 → 最保守候选；全不重复 → 最低候选；样本少 → `nil`）；③ 静默期与冷却策略（爆发内最长停顿、跨爆发间隔被忽略、向上取整、钳制、样本不足）；④ 尝试上限（几乎都首次成功 → 1；第三次仍翻盘 → 3；无成功 / 样本少 → `nil`）；⑤ 样本提取（自动化间隔按 recordID 分组、只取终态委派、忽略其它 missionKey）；⑥ 报告行（当前值读已持久化旋钮、推荐值与缺省值、样本不足时无可用动作） |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0：`mode=all files=512 errors=0 warnings=64`（与 §4.22 基线一致）；② `./Scripts/verify.sh --tests ProactiveDispatchTests --tests Round36ButlerWorkspaceAndMemoryTests --tests MeetingRoomQualityTests --tests Round43VimMaterialProactiveDashboardTests --tests Round35AIBackendAndDashboardHeroTests --tests Round34BeautifulAgentAndPiTests` → exit 0：`mode=diff files=16 errors=0 warnings=0 (clean)`、`✔ Test run with 197 tests in 7 suites passed`、`** TEST SUCCEEDED **`（基线 191，+6） |
| 未验证 | **没有真实用户数据**：本机库里没有会议历史 / 记忆历史 / 自动化与委派行，四个推荐值在真实数据上的表现一次都没跑过——策略本身是合理的，但推荐值是否合适需要真实样本。轮次分组是启发式（房间不存轮次 id），可能把一次跟进误并进上一轮；去重阈值没有标注，只能给预算内建议，不能自动「调准」。校准窗口没有截图核对排版。四个旋钮只有「采用 / 恢复默认」，没有历史记录与回滚到上一版 |
| 后续项 | ① 若要真正的去重校准，需要在丢弃时留一行「被丢弃的回复」记录，作为伪标注；② 校准结果写一条历史（当前值 / 推荐值 / 样本量 / 时间）以便回滚；③ 轮次分组可改为在 `meeting_room_messages` 里存轮次 id，从启发式升级为事实；④ 旋钮也可以在设置面板里露出（现在入口只在工具栏菜单） |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；测试只追加到既有测试文件；测试不读仓库文件；WebUI 与 bundle 一行未动；四个缺省值与既有行为逐字节一致（未设置时所有路径走原常量） |

### 4.30 里程碑之后⑦结果（2026-12-09，委派 worktree 的落地与清理入口）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotAutonomousAgentEngine.swift`（`DelegatedWorktree.run` 支持 stdin + 返回 stderr；新 `handle(taskID:attempt:workspacePath:)` / `hasUncommittedChanges` / `land` / `cleanup`）、`ButlerCommandHubView.swift`（纯判定 `DelegatedTaskActions` + 原生窗口 `DelegatedTasksView` / `DelegatedTaskRowView` + 菜单项「委派任务…」）、`ProactiveDispatchTests.swift`（追加 3 个测试）、`plan.md`；无新增源文件；状态机 / 回注幂等 / 层级语义、审批 / 子 agent / 校准、WebUI 与 bundle 一行未动 |
| 为什么需要这一刀 | §4.26 刻意「保留 worktree、不自动合并」，于是 worker 的文件改动只以 diff 形式回注、**没有任何落地的入口**，worktree 与分支也会无限累积。这一刀补上「落地」与「清理」两件事，仍然**不自动执行**：只由用户在窗口里点 |
| 落地怎么做（安全优先） | `DelegatedWorktree.land(handle)`：① 取该回合的补丁（`add -A` + `diff --cached <base>`，与回注用的是同一份）；② 补丁为空 → 说明「没有可落地的改动」；③ **工作区有未提交改动 → 直接拒绝**（不在别人的未提交改动上叠补丁）；④ 先 `git apply --check`，不通过就**原样返回 git 的原因**，工作区逐字节不变；⑤ 通过后才 `git apply --whitespace=nowarn -`。**刻意不做三方合并**（`--3way` 会在冲突时留下冲突标记，等于把半成品塞进工作区）——冲突必须由人解决 |
| 清理怎么做 | `DelegatedWorktree.cleanup(handle)`：worktree 目录还在就 `git worktree remove --force`，不在就 `git worktree prune`，然后 `git branch -D <branch>`；任一步失败返回 `false`，重复清理不会崩 |
| 不新增持久化 | 句柄可以**从看板行已有的字段重建**：分支与目录是 `(taskID, attempt, workspacePath)` 的纯函数（`DelegatedWorktreePlan.make`），基线 commit 就是分支尖（我们从不在分支上提交），所以 `handle(taskID:attempt:workspacePath:)` 读一次 `git rev-parse <branch>` 即可。`autonomous_agent_tasks` 一列未加 |
| 界面 | 工具栏胶囊右键菜单新增「委派任务…」，原生独立窗口列出 `mission_key = delegated` 的行：标题、看板 detail（排队中 / 执行中 / 摘要 / 失败原因）、第几次尝试，以及四个动作——**落地改动**（仅终态且 worktree 还在）、**清理 worktree**、**重试**（仅 failed 且预算未耗尽，走既有 `retryDelegatedTask`）、**打开工作区**（Finder 选中）。动作结果以一行次要文字回显（落地成功 / 被拒原因 / 清理结果）。按钮可用性由纯判定 `DelegatedTaskActions.availability` 决定，窗口不自己发明规则 |
| 测试 | 追加 3 个：① 真实 git 全流程——worker 只改 worktree、句柄可从行字段重建（另一回合的句柄为 `nil`）、落地后工作区拿到改动、**工作区变脏后落地被拒且内容不变**、清理后目录与分支消失、重复清理返回 `false`；② 补丁不再适用——工作区同一行被本地改写并提交（保持干净），落地返回原因且工作区逐字节不变；③ 动作可用性（终态 / 运行中 / worktree 已清理 / 预算耗尽 / 无工作区） |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0：`mode=all files=512 errors=0 warnings=64`（与 §4.22 基线一致）；② `./Scripts/verify.sh --quick` → `mode=diff files=16 errors=0 warnings=0 (clean)`；③ 7 suites 门禁 → exit 0：`✔ Test run with 200 tests in 7 suites passed`、`** TEST SUCCEEDED **`（基线 197，+3） |
| 未验证 | 真实 App 未跑：窗口排版与四个按钮的观感没有截图核对；落地只在临时目录的真实 git 上验证过，没有在真实 bot 工作区（含大文件、二进制、已被其它回合落地过的历史）上跑过；`git apply` 对二进制改动、二进制补丁与重命名的行为没有覆盖（`diff` 未加 `--binary`，二进制改动很可能**无法落地**，需要真实样本确认）；落地后不做提交，因此工作区会留下未提交改动（这是有意的：改动可见、可撤销），但也意味着下一次落地会被「工作区不干净」挡住，需要用户先提交或丢弃 |
| 后续项 | ① 二进制改动的落地（`git diff --binary` + `git apply --binary`）；② 落地后自动提交成一条 `delegation: <task>` 提交，让连续落地不再互相挡住；③ 失败回合 worktree 的「查看现场」入口（现在只能落地或清理）；④ 委派崩溃恢复（启动时把停在 `queued` / `running` 的行按超时重排或标失败）；⑤ 给委派任务加新建入口（现在只能由总管通过 `delegate_bot_task` 发起） |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；测试只追加到既有测试文件；测试只用 `FileManager.default.temporaryDirectory` 里的真实 git，不读仓库文件；WebUI 与 bundle 一行未动；落地与清理都只在用户点击时发生，无自动写工作区 |

### 4.31 里程碑之后⑧结果（2026-12-09，自动化管理 UI + 委派崩溃恢复）

| 项 | 结果 |
|---|---|
| 改动文件 | `CotProactiveDispatchService.swift`（纯 `BotAutomationPlanner.updatedRecord` + `BotAutomationService.update(id:draft:now:)`）、`ButlerCommandHubView.swift`（表单加编辑模式；新窗口 `AutomationsView` / `AutomationRowView`；菜单项「自动化…」；编辑入口 `openAutomationEditor`）、`CotAutonomousAgentEngine.swift`（新失败种类 `interrupted`；纯 `DelegatedTaskRecovery`；`recoverInterruptedDelegatedTasks`）、`AppDelegate.swift`（启动时跑一次恢复）、`ProactiveDispatchTests.swift`（追加 2 个测试）、`plan.md`；无新增源文件；WebUI 与 bundle、argv、审批 / 子 agent / 校准 / 落地清理一行未动 |
| 自动化编辑语义 | `updatedRecord(existing:draft:now:)`：**身份与历史全部保留**——`id`、`createdAt`、`runCount`、`lastRunKey`、`lastRunAt`、`isPaused` 都不动，只换 bot / 标题 / 任务 / 触发与时间字段，`updatedAt` 记为编辑时刻。因此**改时间表不会让已经跑过的槽位再跑一次**，暂停中的自动化编辑后仍是暂停。草稿被拒（空字段、坏 cron）或 id 未知 → 返回 `nil`，**一个字节都不写** |
| 自动化管理窗口 | 工具栏胶囊菜单新增「自动化…」，原生窗口列出全部自动化：标题、触发文案（`triggerLabel`）、`bot · 已运行 N 次 · 启用中/已暂停`，三个动作——**暂停 / 恢复**（`setPaused`）、**编辑**（用同一张表单预填后打开，按钮变「保存」）、**删除**。表单从「只能新建」变成「新建或编辑」，共用 `BotAutomationDraft` 的同一套校验 |
| 委派崩溃恢复 | 新失败种类 `interrupted`（**不自动重试**，但可手动重试）。纯规则 `DelegatedTaskRecovery.recovered(_:nowMs:)`：只有 `queued` / `running` 的行会被关闭成 `failed + interrupted`；**刻意绕过 `canTransition`**——重启不是一次运行中的生命周期转移，而 `queued` 行根本没进过 `running`，两者都必须收口。`recoverInterruptedDelegatedTasks()` 在 `applicationDidFinishLaunching` 跑一次：逐行落库、把「进行中」条目以错误态结束、按既有幂等 marker **回注一条失败汇报**（每条 attempt 最多一次），返回恢复条数。第二次调用什么都不改 |
| 为什么不做「按超时重排」 | 重启后**不可能还有回合在飞**，所以「停在 queued / running」本身就是充分的判据，不需要超时启发式；自动重排等于在用户没要求时替他们花尝试预算，因此只标失败、留给手动重试 |
| 测试 | 追加 2 个：① 编辑——保留 id / 创建时间 / 运行次数 / 上次槽位与时间、改字段生效、被拒草稿与未知 id 不写盘、暂停状态跨编辑保留；② 恢复——纯规则只碰在飞行中的行且 `interrupted` 不可自动重试但可手动重试；引擎层把 running 行收成 `failed + interrupted` 并回注一次、已完成行不动、第二次恢复返回 0 且不多发消息、恢复后的任务仍可手动重试成功 |
| 门禁 | ① `./Scripts/verify.sh --all` → exit 0：`mode=all files=512 errors=0 warnings=64`（与 §4.22 基线一致）；② 7 suites 门禁 → exit 0：`mode=diff files=17 errors=0 warnings=0 (clean)`、`✔ Test run with 202 tests in 7 suites passed`、`** TEST SUCCEEDED **`（基线 200，+2） |
| 未验证 | 真实 App 未跑：两个窗口（自动化列表、编辑表单）的排版与按钮观感没有截图核对；启动恢复没有在真实重启场景里跑过（单测用注入的 db + butler）；恢复只扫 `fetchRecentAutonomousTasks(limit: 200)`，超过 200 条的历史在飞行行不会被收口；编辑表单没有「放弃修改」确认；自动化仍没有 WebUI 入口（只有工具栏菜单） |
| 后续项 | ① 恢复扫描改为按 status 过滤的专用查询（现在靠 limit 200 的最近行）；② 自动化与委派任务的新建入口；③ 记忆历史任意行回滚；④ 主题笔记 bot 标记按 turn 绑定；⑤ 槽位 daemon 的子 agent 控制与 transcript 落文档；⑥ 审批卡片视觉区分（需重建 bundle）与审批超时策略 |
| 约束遵守 | 无新增 Swift 源文件（pbxproj 未动）；测试只追加到既有测试文件；测试不读仓库文件；WebUI 与 bundle 一行未动；层级语义（恢复回注仍走总管会话、`countsAsUnread: false`、下属 bot 不开 DM）未放宽 |

## 5. 硬约束（会被测试卡住的地方）
- WebUI 源码改动必须重建 `CotEditor/Resources/BeautifulAgentUI.html`（测试断言的是 bundle）。
- bundle 禁出现 `dismissProactiveCard`（`Round43VimMaterialProactiveDashboardTests.swift:240-241`）。
- bundle 禁 emoji `✨🚀🎉🤖`、禁火花 SVG `M12 2l2.4 7.2`、禁「已连接 Pi 内核」；必须保留 `requestAnimationFrame`、`backgroundWorkers`、`showEffort:!1`。
- 随记文档必须纯文本（禁 `#` 与 `*`），`sanitizePlainText` 输出需保持精确（`Round43…:150-151, 203-208`）；富卡片只能走 IM metadata 新字段。
- 首个 pendingAction 场景的 tip category 必须仍是「待办提醒」（`Round43…:186`）；dedupKey 语义不可破坏。
- 频控 / DND / 层级语义不可放宽：只有 butler 与 weeklyReport 可私聊，下属 Bot 不得产生 DM session（`ProactiveDispatchTests.swift:172-193`）。
- metadata 向后兼容：旧 `[AppliedActionReceipt]` 数组 JSON 必须仍可解码（`IMConversationTests.swift:337-351`）。
- 交付前 `./Scripts/verify.sh` 必须退出 0。

## 6. 放弃的路线与原因

- **ACP 驱动 pi**：pi 无原生 ACP（PR #836 关闭未合并，`src/modes/` 无 acp 目录）；三个社区适配器都缺权限门禁或思考流。omp 原生 ACP 完整，留作 omp 的可选增强。Swift 侧无官方 ACP SDK。
- **驱动 orca 运行时**：`orca serve` 可无窗口运行，但配对协议未公开，CLI 没有 bot 与 Needs you 命令——恰好是本方案要做的两块。
- **MCP 工具化**：官方 Swift MCP SDK 存在，但 pi 上游无 `--mcp-config`（属第三方 `pi-mcp-adapter`），omp 默认 `tools.commands: true` 会把 MCP 工具折叠成 bash 命令。待 pi 的 MCP 配置入口核实后再评估。
- **GRDB 替换裸 SQLite3**：现有层有测试兜底且能跑，迁移风险与本次目标无关。
- **旧 proactive 卡片的「关闭」交互**：测试明确禁止复活。

# 交接文档：AI 总管升级

> 截至 2026-12-09。本文件随每次里程碑提交一起更新；当前 HEAD 见 `git log -1`，已推送到 `origin/main`（`github.com/cmy-hhxx/cmyot`）。
> 设计与验收的唯一依据是 [`plan.md`](plan.md)；本文件是接手入口，只讲「现在是什么、还差什么、坑在哪」。

## 0. 一句话现状

主动汇报卡、Needs you 队列、主页四栏、群聊并行与走 harness、pi / omp 双家族 harness（omp 主回合的工具审批已可答复、子 agent 可列出 / 中止 / 追加指示 / 读记录）、每个 bot 的 SOUL / MEMORY、自动化触发器（含独立总开关与新建表单）、委派闭环（worker 在独立 git worktree 里跑、diff 带行内批注回注）、工具栏 UI 都已落地并通过门禁；整仓形式验证审计已转绿。剩下的都是小项与只能在真机上做的验证。

## 1. 先跑这两条验证

```bash
# 整仓静态审计（当前：0 error / 64 warning）
./Scripts/verify.sh --all

# 形式验证 diff + 回归测试（当前：202 tests / 7 suites 全绿）
./Scripts/verify.sh \
  --tests ProactiveDispatchTests \
  --tests Round36ButlerWorkspaceAndMemoryTests \
  --tests MeetingRoomQualityTests \
  --tests Round43VimMaterialProactiveDashboardTests \
  --tests Round35AIBackendAndDashboardHeroTests \
  --tests Round34BeautifulAgentAndPiTests
```

注意事项：

- 用 grep 过滤门禁输出会漏掉大写 `[ERROR]`；要么看全文，要么 `grep '\[ERROR\]'`。
- `xcodebuild` 必须带 `-skipPackagePluginValidation`（`verify.sh` 已带）。
- 门禁**挂住**（不是红）几乎一定是某个测试读了仓库文件被 macOS TCC 阻塞，见 §6。

## 2. 代码地图

| 领域 | 文件 | 关键类型 / 入口 |
|---|---|---|
| harness 运行时 | `CotEditor/Sources/AI/Features/PiRPCSession.swift` | `actor PiRPCRuntime`、`PiDaemonKey(channel, slot)`、`PiHarnessDialect(pi/omp)`、`PiDaemonIdleReclaim`、`PendingExtensionUIEntry`、`TextScaleSlider`（工具栏） |
| harness 入口 | `CotEditor/Sources/AI/Features/PiKernelManager.swift` | `runRPCTurn(..., concurrentSlot:, botID:, harness:)`、`protocol AgentHarnessSession`（含四个子 agent 方法，默认 `.unavailable`）、`PiSubagentControl` / `PiSubagentMarkers` / `PiSubagentCommandOutcome`、`discoverHarnessBinary`、`syncWorkspace` |
| 工具 | `CotEditor/Sources/AI/Features/PiCotToolsExtension.swift` | `cot-tools.ts` 生成器；`toolNames`（omp `--tools` 用）、`fastCotToolNames` |
| 群聊 / 会议 | `CotEditor/Sources/AI/Features/ButlerMeetingRoomManager+Execution.swift`、`ButlerMeetingRoomManager.swift` | `MeetingTurnFanOut`、`runFanOutBotTurns`、`MeetingHarnessRouting`、`MeetingReplyDeduplication`、`harnessSession` |
| 人设与记忆 | `CotEditor/Sources/AI/Features/CotMemoryStore.swift`、`CotEditor/Sources/Models/Database/CotLocalDatabase+StructuredMemory.swift` | `BotMemoryLines`、`BotSoul`、`BotTopicNotes`、`BotMemoryHistory`、`BotMemoryTidy` / `BotMemoryTidyPlanner` / `BotMemoryTidyService`、`bot_memory_history` / `bot_automations` 表 |
| 主动汇报 / 自动化 | `CotEditor/Sources/AI/Features/CotProactiveDispatchService.swift`、`ProactiveDailyJournalService.swift` | dispatcher tick、`BotAutomationPlanner` / `BotAutomationService`（`isEnabled` 总开关、`create(draft:)`、`update(id:draft:)`）、`BotAutomationDraft`、`ButlerBriefingPayload` |
| 委派 | `CotEditor/Sources/AI/Features/CotAutonomousAgentEngine.swift` | `DelegatedTaskStateMachine`（含 `interrupted`）、`DelegatedTaskRecovery`、`BotWorkspaceSandbox`、`DelegatedWorktreePlan` / `DelegatedWorktree`（git 层）、`DelegatedDiffAnnotation`（解析 + 行内批注 + 遮蔽密钥）、`runDelegatedTask` / `retryDelegatedTask` |
| UI | `CotEditor/Sources/AI/UI/ButlerCommandHubView.swift`、`BeautifulAgentWebView.swift`、`CotEditor/Sources/Document Window/DocumentWindowController.swift` | 工具栏胶囊菜单（SOUL / MEMORY / 记忆历史 / 撤销）、`homeNeedsYou` / `homeHistory` / `homeAutomations` payload、文档工具栏 |
| WebUI | `WebUI/beautiful-agent/src/` | `App.tsx`、`primitives/{ButlerHomeView,NeedsYouCard,BriefingCard}.tsx`、`types.ts` |

## 3. 已完成（→ plan.md 小节）

- **M1 汇报卡** → §4.2：结构化 briefing metadata、事件驱动（1.2s 去抖），信号 → 卡片实测约 1.3s（目标 ≤5s）。
- **M3 Needs you + 主页** → §4.3、§4.5：`ask_user` 工具、提问队列（投递失败即 expired）、主页四栏、菜单栏 tip 跳主页（`selectTab` 桥）。
- **M4 群聊** → §4.7、§4.10–§4.13、§4.17：并发 fan-out（4×400ms 桩实测约 430ms，墙钟 ≈ 最慢单个 bot）、同通道多槽位 daemon、槽位提问进同一队列、会议 bot 走 harness（工具 + 提问）、设置开关 / 用量统计 / 提问者显示、进度模式复读去重。
- **M2 harness 家族** → §4.8、§4.9、§4.14–§4.16：omp 方言（ready 握手、模型解析、`--tools` 收窄、提问往返、eval 桥、子 agent、审批（主回合可答复，见 §4.27）、`rpc_chunk` v2 重组）、daemon 空闲 300s 回收、`AgentHarnessSession` protocol、discover 合并。
- **M5 人设与记忆** → §4.6、§4.18–§4.20：每个 bot 的 `SOUL.md` / `MEMORY.md`、`memory/<topic>.md` 工具、记忆历史窗口与撤销、SOUL 手写保护、保守夜间整理。
- **里程碑之后** → §4.21（定时 / 事件触发器 + 主页自动化栏）、§4.23（委派闭环）、§4.24（文档工具栏 UI）、§4.25（自动化独立总开关 + 新建自动化表单）、§4.26（②b：worktree 隔离 + diff 行内批注回注）、§4.27（omp 审批可答复通道）、§4.28（子 agent 控制）、§4.29（四个策略旋钮的校准）、§4.30（委派 worktree 的落地与清理入口）、§4.31（自动化管理 UI + 委派崩溃恢复）。
- **整仓审计** → §4.22：`--all` 从 26 个 error 清到 0。

## 4. 还没做

### 4.1 未开始

- 无（②b 已在 §4.26 落地）。

### 4.2 只能真机验证（headless 测不到）

- 帧率：IM 列表滚动 / 卡片动效（目标 120fps 不掉帧）——一直是「无法测量」。
- 工具栏真实前后截图（`screencapture` 被 TCC 拒；需给宿主进程屏幕录制权限后跑 `--args --ui-demo`）；字号抬升与去掉 hover `scaleEffect` 的观感。
- 端到端：菜单栏 tip → 主页；改 `SOUL.md` / `MEMORY.md` 后下一轮对话；并行墙钟（真实网络）；omp 在运行中的 App 里跑一轮；300s 默认回收时刻。

### 4.3 已实现但只有 mock / 单测覆盖

- harness 槽位并发、omp 提问链路与模型解析、自动化与委派的生产 runner、夜间整理的真实 3 点窗口、**omp 主回合审批（`--approval-mode always-ask` 的真实 argv 未实跑）**、**子 agent 四个命令（真实 omp 未跑，形状取自二进制内嵌 schema + mock daemon）**、子 agent 事件映射。

### 4.4 后续小项

- 主题笔记的 bot 标记按 turn 绑定（同 daemon key 上被取消的上一回合可能读到新标记）。
- 任意历史行回滚（现在只能撤销最新一条）。
- 复读去重阈值 0.6 现在可校准（`ai.meeting.dedupSimilarity`），但缺真实会议语料与标注。
- `PiRPCSession.swift` 已 2800+ 行，触发 SwiftLint `file_length` warning（阈值 2000，不卡门禁）。

## 5. 已知取舍与风险（接手必读）

1. **委派不再走罐头分支**：`delegate_bot_task` 现在统一跑真实 worker 回合，weeklyReport / organizeAndMerge / persona 的确定性分支不再被委派路径调用（自主巡检仍保留）。失败是显式状态、可重试；要罐头兜底需另加回退路径。
2. **老 SOUL.md 被视为手写**：App 没记录过快照的 soul 不会被全局人设覆盖，直到该 bot 保存一次人设。防数据丢失优先，代价是全局人设对这类 bot 暂时不生效。
3. **夜间整理只删行**：只合并可证明重复的事实行（词身份相同、忽略大小写与行尾句号），保留最新日期；不做措辞压缩、不凭语义删事实。
4. **工具栏是 4 个胶囊**：macOS 26 上弹出按钮必然独占胶囊，「语法 + 字号同胶囊」做不到；要同胶囊只能换掉弹出按钮控件。
5. **槽位预算**：会议 1–4、自动化 5、委派 6（预算默认 4 个槽位 daemon）。占满时会议 / 自动化回落 `AIService`、委派跳过本轮。
6. **其它 bot 的记忆不进 SQLite 索引**（表没有 bot 维度），随记 / 汇报 / 记忆抽取看不到它们；文件即真相。
7. **子 agent 控制的形状来自 omp 二进制内嵌的 RPC schema**（§4.28）：`get_subagents` → `{subagents}`；`cancel_subagent` → `{cancelled}`（不在运行也是成功）；`steer_subagent` → 成功无 data，`message` 必填；`get_subagent_messages` → `{sessionFile, fromByte, nextByte, reset, entries, messages}`。控制只作用于 butler 主 daemon；`list_subagents` 读宿主写的 `runtime/<stem>-subagents.json`，`read_subagent_transcript` 入队后轮询 `runtime/<stem>-subagent-<slug>.transcript.txt`（6 秒上限）。
8. **omp 的坑**：扩展工具经内置 `eval` 桥调用（外层 `toolName` 是 `eval`）；未知 `--model` 会启动即退出，所以走 `get_available_models` + `set_model`；**审批只对 butler 主回合可答复**（`--approval-mode always-ask`、不带 `--no-ui`），槽位 daemon 与其它通道一律显式拒绝；只有 `Approve…` 开头的答案会批准，其余（含自由文本）一律 `cancelled`；真实 omp 上这条 argv 组合未实跑，回退＝把 `spawnDaemon` 的 `asksToolApproval` 改回 `false`。
9. **esbuild 被 TCC 挂住**：`~/Desktop` 下原生 esbuild 读文件会永久阻塞。重建 WebUI 要把 `WebUI/beautiful-agent`（含 `node_modules`）复制到 `/tmp` 构建，再把 `dist/index.html` 拷回 `CotEditor/Resources/BeautifulAgentUI.html`。
10. **委派 worker 跑在 git worktree 里，改动默认不落主工作区**（落地与清理由「委派任务…」窗口手动触发，见 §4.30；落地不做提交、二进制改动可能无法落地）（§4.26，用户拍板）：bot 工作区首次被 `git init` + 基线 commit；每次尝试一条分支 `delegation/<slug>-a<n>`，worktree 在 `BotWorkspaces/.cot-worktrees/<bot>/` 下；成功 / 失败都保留，不自动合并、不清理。产物 `delegation/<task>.md` 仍写主工作区；worker 的文件改动只以带批注的 diff 回注总管会话与「AI交付件」文档。git 不可用时静默回退到「就地跑、无 diff」。
11. **四个策略旋钮可校准但缺省不变**（§4.29）：`ai.meeting.dedupSimilarity` / `ai.memoryTidyUp.quietIntervalSeconds` / `ai.botAutomations.eventMinIntervalSeconds` / `ai.delegation.maxAttempts`，入口是工具栏菜单「策略校准…」。未设置时全部走原常量；坏值回退缺省、越界钳制。本机没有真实样本，推荐值未在真实数据上验证过。
12. **「主动消息」开关不再挡看板回合**（§4.25 的有意变更）：自动化有自己的总开关 `ai.botAutomations.enabled`；主动消息开关只挡会私聊用户的回合（butler / weeklyReport）。DND 仍对所有回合生效、预算仍只由 DM 回合花。要恢复旧行为需把 `blockReason` 里的 `reachesUser` 判据从 proactive 闸门上去掉。

## 6. 硬约束（会被测试 / 门禁卡住）

- **不能新增 Swift 源文件**（pbxproj 不手改）；新类型塞进现有文件，测试只能**追加**到现有测试文件。
- **测试不得读仓库文件**：不要用 `#filePath` + `String(contentsOf:)` 读源码——仓库在 `~/Desktop` 下，二进制重建后 TCC 会让 `open()` 永久阻塞（曾让门禁挂死）。用 `FileManager.default.temporaryDirectory` 造夹具。
- **bundle 约束**：禁 `dismissProactiveCard`、禁 emoji `✨🚀🎉🤖`、禁火花 SVG `M12 2l2.4 7.2`、禁「已连接 Pi 内核」；必须保留 `requestAnimationFrame`、`backgroundWorkers`、`showEffort:!1`。WebUI 改完必须重建 bundle。
- **metadata 向后兼容**：旧 `[AppliedActionReceipt]` 数组 JSON、旧 needsYou / briefing payload 必须仍可解码。
- **频控 / DND / 层级语义不可放宽**：只有 butler 与 weeklyReport 可私聊；下属 bot 不得开 DM session；自动化与委派都花同一份冷却预算。
- **形式验证**：函数 > 260 行报错、> 140 行警告；`var body` 里不造 Formatter / 正则 / 同步 IO；字号 ≥ 9.5pt；禁 emoji 与陈词滥调图标；hover 只做表面着色。

## 7. 下一步建议顺序

1. 真机跑一遍（`--args --ui-demo` + 屏幕录制权限）：核对工具栏、字号与 hover 观感，顺手测帧率。
2. 记忆历史任意行回滚，或主题笔记 bot 标记按 turn 绑定。
3. 槽位 daemon 的子 agent 控制 / transcript 落成可回看的文档。
4. 真机验证四个旋钮的校准推荐值（策略与界面已在 §4.29 落地，本机无真实样本）。

## 8. 常用命令与探针

```bash
# 门禁（见 §1）

# 重建 WebUI（/tmp 中转，绕开 esbuild 的 TCC 阻塞）
cp -R WebUI/beautiful-agent /tmp/cot-webui-build && \
  (cd /tmp/cot-webui-build && PATH="/Users/cmy/.nvm/versions/node/v24.14.1/bin:$PATH" npm run build) && \
  cp /tmp/cot-webui-build/dist/index.html CotEditor/Resources/BeautifulAgentUI.html

# harness 探针（临时目录，用完即删，别进仓库）
pi  --mode rpc --no-session --offline --no-extensions -e <ext.ts> --no-mcp --no-skills \
    --no-prompt-templates --no-themes --no-context-files --no-approve
omp --mode rpc --no-ui --no-session
```

探针结论（pi 1.6.0 / omp 19.4.7）已写进 plan.md §3.3.1 与 §4.15 / §4.16；单 daemon 无法并发、omp 需 v2 才有分片等事实不要重新推翻。

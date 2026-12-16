# AgentIsland 同类对标分析与优化追溯报告

> 本文档对应项目需求 **R1（热门同类开源与网络实现全面对标分析）** 与 **R2（按收益排序的探索与实验性优化开发）**，系统记录调研结论、现状诊断、ROI 排序依据、代码落地追溯与 Hook 机制评估结论。

---

## 1. 开源与网络同类项目对标调研 (R1)

调研覆盖两类强相关生态：**Category A（macOS Dynamic Island / Notch 交互框架与应用）** 与 **Category B（AI Coding Agent 灵动岛/菜单栏监控工具）**，并核验各主流 AI Coding Agent 的本地会话日志与 Hook 协议格式。

### 1.1 Category A — macOS Dynamic Island / Notch 框架与应用

| 项目 / 仓库 | 开源协议 / 形态 | UI 与动效亮点 | 窗口与命中测试 (Hit-Testing) | 多屏与刘海几何适配 | 工程架构与可借鉴点 |
|---|---|---|---|---|---|
| **boring.notch** (`TheBoredTeam/boring.notch`) | GPL-3.0 开源应用 | 贴合 MacBook 硬件刘海的**连续凹耳轮廓 (`NotchShape`)**，悬停延迟展开与流体 Spring 形变 | AppKit `NSPanel` 承载 SwiftUI 视图；将可见容器边界与外围窗口阴影分离 | 基于硬件刘海尺寸与安全区计算，区分内置刘海屏与无刘海模式 | 窗口几何管理与 SwiftUI 内容渲染解耦；防误触悬停滞回（dwell）避免扫过菜单栏即展开 |
| **DynamicNotchKit** (`MrKai77/DynamicNotchKit`) | 开源 SwiftPM 库 | 硬件刘海贴顶模式 vs 外接屏悬浮圆角药丸双形态切换，无缝形变过渡 | `NSWindow` / `NSPanel` 统一 Presenter 协调，非激活面板不抢占前台焦点 | 利用 `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea` 与 `safeAreaInsets.top` 精算菜单栏安全区 | 极简通用的双形态几何抽象，外接屏严守菜单栏高度与左右菜单安全宽度 |
| **NotchDrop** (`Lakr233/NotchDrop`) | 开源应用 | 紧凑态与拖放展开态的轻量视觉引导，拖拽进入即时反馈 | 自定义 `NSPanel` 结合 `NSPasteboard` 拖拽追踪，可见区外选择性穿透 | 锚定顶部刘海区域居中布局 | 可见渲染区域外的鼠标事件穿透思想，避免透明 Padding 吞掉菜单栏点击 |
| **Alcove** | 商业 UX 标杆 | 单帧连续形变零卡顿（zero-jank）、极简暗色磨砂与微弱边缘光效 | 严格限定交互命中区；`Escape` 键与外部点击即时收起 | 多屏一致性视觉比例控制 | 将「键盘焦点不抢占（hover 不 `makeKey`）」与「显式点击/键盘收起」做到平衡 |
| **NotchNook** | 商业 UX 标杆 | **Hover Peek 与 Click Expand 双意图分层**，多任务卡片切换动效流畅 | 仅在可见药丸/面板范围内拦截鼠标事件，不阻挡相邻状态栏图标 | 支持独立显示器与刘海屏自适应句柄 | 区分「轻量预览」与「深度交互」两种意图，减少高频打断 |
| **Atoll** | GPL-3.0 开源应用 | 暗黑高对比度（Obsidian Glass），紧凑侧翼展示实时遥测胶囊（CPU/RAM/Agent 状态） | 原生 SwiftUI + AppKit 混合宿主 | 刘海两侧侧翼信息密度紧凑且不溢出 | 模块化 Live Activity Provider 注册机制，适合展示实时耗时与 Token 遥测 |

### 1.2 Category B — AI Coding Agent 监控与灵动岛/菜单栏工具

| 项目 / 仓库 | 支持 Agent | 采集与 IPC 机制 | 交互特性 | 架构亮点与启示 |
|---|---|---|---|---|
| **claude-island / Vibe Notch** (`farouqaldori/vibe-notch`) | Claude Code CLI | 写入 `~/.claude/settings.json` 生命周期 Hook + 本地 Unix Domain Socket + JSONL 日志监听 | 权限审批卡片、子任务清单、点击一键跳转宿主终端/标签页、侧翼状态徽章 | **单向通知 + 点击切回宿主应用**大幅降低误操作；需要明确区分主会话与子 Agent（sidechain）记录 |
| **AgentNotch** | Claude Code, Codex CLI | Hook 脚本 + 会话 transcript / rollout 文件监听 | 实时工具执行流展示、「思考中 / 工具执行中」语义区分、终端窗口激活 | 多 Agent 状态归一为统一生命周期枚举，避免前端视图为每种 CLI 硬编码分支 |
| **CodexBar** (`steipete/CodexBar`) | Codex CLI, Claude Code, Cursor, Gemini CLI | 本地配置与会话目录自动发现 + 本地/OAuth Token 与用量日志解析 | **多 Provider 统一抽象**、独立工具品牌徽章与配色、Token 用量与限额遥测、未安装时优雅降级 | **Provider Registry（适配器注册表）+ 零配置本地发现**，无需用户手动修改每款 CLI 配置即可开箱监控 |
| **CodeIsland** | Claude Code + 多终端 Agent | Hook + `~/.claude/projects/<slug>/<uuid>.jsonl` 日志解析 | 多会话快速切换、一键复制会话 ID/摘要、按宿主 IDE/终端（Ghostty, iTerm2, Cursor, VS Code）智能唤醒 | 会话卡片应携带宿主应用与工作区线索，实现跨终端/IDE 的准确窗口切回 |

### 1.3 主流 AI Coding Agent 本地数据与 Hook 协议核验结论

为保证零配置被动发现与可选 Hook 接入的 100% 准确性，调研核验了各工具在 macOS 上的落盘与事件格式：

1. **Antigravity**：
   - **Hooks**：`~/.gemini/config/hooks.json`（key `antigravity-island`），事件包括 `SessionStart`、`PreInvocation`、`PostToolUse`、`PostInvocation`、`Stop`，核心标识字段为 `conversationId` + `hookEventName`。
   - **Transcripts**：`~/.gemini/{antigravity,antigravity-ide,antigravity-cli}/brain/<id>/.system_generated/logs/transcript.jsonl`（存在双重 JSON 字符串编码的 `tool_calls[].args`）。
2. **Claude Code**：
   - **Transcripts**：`~/.claude/projects/<project-slug>/<uuid>.jsonl`，含 `sessionId`、`cwd`、`isSidechain`、`type`（`"summary" | "user" | "assistant"`）、`message.content[]`（`text` / `thinking` / `tool_use` / `tool_result`）、`message.usage`（`input_tokens`、`output_tokens`、`cache_read_input_tokens`、`cache_creation_input_tokens`）。子 Agent 会生成 `agent-*.jsonl` 或 `isSidechain: true` 记录，解析时必须过滤以免覆盖主会话状态。
   - **Hooks**：`~/.claude/settings.json`（`SessionStart`、`UserPromptSubmit`、`PreToolUse`、`PostToolUse`、`PostToolUseFailure`、`Stop`、`StopFailure`、`SessionEnd`），通过 `stdin` 传入 `session_id`、`hook_event_name`、`transcript_path`、`tool_name`、`tool_input`、`cwd`。
3. **OpenAI Codex CLI**：
   - **Transcripts**：`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` 及 `~/.codex/archived_sessions/*.jsonl`，行格式为 `{timestamp, type, payload}`，覆盖 `session_meta`（`id`、`cwd`）、`turn_context`（`model`）、`response_item`（`function_call` / `function_call_output` / `custom_tool_call` / `local_shell_call` / `reasoning` / `message`）与 `event_msg`（`user_message`、`agent_message`、`agent_reasoning`、`token_count`（需防范 `info: null`）、`exec_command_end`、`turn_aborted`）。
   - **Notify**：`~/.codex/config.toml` 的 `notify` 回调，传入 `type: "agent-turn-complete"`、`thread-id`、`turn-id`、`cwd`、`input-messages`、`last-assistant-message`。
4. **Gemini CLI**：
   - **Transcripts**：`~/.gemini/tmp/<project_hash>/chats/session-*.json`（单对象 `{sessionId, messages:[...]}`）或 `.jsonl`，包含 `user`、`gemini`/`model`（含 `thoughts`、`toolCalls`、`tokens`）、`error` 与 `info` 消息；部分会话无 `cwd` 时需支持目录名或默认标题兜底。
   - **Hooks**：`~/.gemini/settings.json`（`SessionStart`、`BeforeAgent`、`BeforeTool`、`AfterTool`、`Notification`、`AfterAgent`、`SessionEnd`），同样使用 `session_id` + `hook_event_name`，需与 Claude Code 精确消歧。

---

## 2. AgentIsland 现状诊断与收益排序 (ROI Matrix)

### 2.1 优化前核心短板诊断

基于对优化前代码库（`AntigravityIslandCore`、`AgyIslandHook`、`AntigravityIsland` App）的逐文件排查，识别出以下 5 类关键问题：

1. **多 Agent 适配缺失**：虽在架构说明中预留多工具扩展，但 `SessionState` 缺少 `agentKind`、`startedAt`、`tokenUsage`、`hostAppName` 等字段；`SessionMonitor` 仅扫描 Antigravity `brain` 目录；`HookPayloadParser` 仅识别 `conversationId`；`AntigravityActivator` 硬编码只唤醒名称/Bundle ID 包含 `antigravity` 的进程。
2. **主线程磁盘 I/O 与状态机不可测**：`SessionMonitor` 的 `0.75s` 定时器直接在 `@MainActor` 同步执行目录枚举、`Data(contentsOf:)` 与 JSONL 解析；`seenAlertFingerprints` 为无界 `Set<String>`，长周期运行存在内存持续增长风险；核心合并/超时/告警状态机耦合在 App Target 的 `@MainActor` 类中，无法通过 `swift test` 进行单元测试。
3. **灵动岛轮廓与命中测试体验瑕疵**：容器采用直角顶部的 `UnevenRoundedRectangle`，在硬件刘海屏上缺乏凹耳过渡；`DynamicIslandWindowController` 在面板外围预留 `24pt/28pt` 阴影留白且未做点击穿透，`compact` 态及展开态透明边距会拦截下方菜单栏或窗口鼠标事件；悬停 `160ms` 直接展开且无 `Escape` 快捷键收起，易在划过菜单栏时误触发；每次悬停/刷新存在抢占焦点风险。
4. **1 秒级无效重建开销（Churn）**：`AppDelegate` 每 `1.0s` 定时器无条件重建整棵 `NSMenu` 并触发 `refreshRestingState()` -> `NSScreen.screens` 检测与面板遍历，在空闲期仍产生不必要的 CPU/WindowServer 开销。
5. **可观测性不足**：设置界面缺少各 Agent Provider 的目录发现、扫描文件数、耗时与活跃会话诊断信息；`runDemoSimulation()` 仅演示单个 Antigravity 会话。

### 2.2 按收益排序的优化项矩阵 (ROI Matrix)

| 优先级 | 改进项 | 所属维度 | 预估收益 (Impact) | 工程成本 (Effort) | 对标来源 | 核心依据与价值 |
|---|---|---|---|---|---|---|
| **Rank 1** | **后台 `SessionScannerActor` + 剥离可单测的 `SessionReconciler`** | 架构 / 稳定性 | **高 (High)** | 中 (Medium) | 工程稳定性基线 | 彻底消除 `0.75s` 主线程磁盘 I/O 与大日志解析卡顿；将告警指纹缓存限制为有界 FIFO（512 条）；将复杂状态机迁入 `AntigravityIslandCore` 实现 100% 单元测试覆盖。 |
| **Rank 2** | **可扩展多 Agent 适配器注册表（Antigravity + Claude Code + Codex CLI + Gemini CLI）** | 多 Agent 适配 | **高 (High)** | 中 (Medium) | `CodexBar`, `AgentNotch`, `CodeIsland` | 零配置被动发现本地日志即可开箱监控四大主流 Agent；`HookPayloadParser` 与 `agy-island-hook` 同步支持四端 Payload 与前缀隔离 ID。 |
| **Rank 3** | **多宿主 IDE / 终端智能激活 (`AntigravityActivator.activateSession`)** | 多 Agent 交互 | **高 (High)** | 低 (Low) | `claude-island`, `CodeIsland` | 点击不同 Agent 会话卡片时自动匹配并唤起对应宿主（Antigravity、Cursor、VS Code、Ghostty、iTerm2、Warp、Terminal），补齐多工具闭环。 |
| **Rank 4** | **凹耳 `NotchShape` + `PassthroughHostingView` 点击穿透 + `Escape`/悬停滞回** | UI / 动效 / 交互 | **高 (High)** | 中 (Medium) | `boring.notch`, `DynamicNotchKit`, `Alcove`, `NotchNook` | 修复透明边距吞点击痛点；刘海屏呈现自然凹耳轮廓、外接屏保持悬浮药丸；悬停滞回提升至 `260ms` 并仅在显式点击/打开设置时 `makeKey()`，支持 `Escape` 收起。 |
| **Rank 5** | **分 Agent 品牌徽章、实时耗时/Token 遥测与快捷复制** | UI / 可观测性 | **中高 (Medium-High)** | 低-中 (Low-Medium) | `CodexBar`, `Atoll` | 紧凑态与展开态展示 Agent 徽章（`AGY`/`CLD`/`CDX`/`GEM`）、实时运行时长、Token 用量胶囊、Agent 筛选栏、一键复制 ID/摘要，以及 3 Agent 并发演示模式。 |
| **Rank 6** | **消除 1 秒菜单/窗口重建抖动 + Provider 诊断面板** | 稳定性 / 可观测性 | **中 (Medium)** | 低 (Low) | `CodexBar`, `DynamicNotchKit` | 通过状态签名缓存与逐屏几何 Diff 消除空闲期 1s `NSMenu` 和 `setFrame` 重建；在设置页展示各 Provider 目录发现与扫描耗时诊断。 |
| **Rank 7** | **沉淀 `docs/BENCHMARK_ANALYSIS.md` 与文档更新** | 文档 / 可追溯性 | **中 (Medium)** | 低 (Low) | R1/R2 验收规范 | 建立同类项目对标矩阵、ROI 排序依据与 R1->R2 代码级追溯链路，确保后续演进可验证。 |

---

## 3. 优化落地与对标追溯表 (R1 -> R2 Traceability)

### 3.1 R1 洞察 -> R2 代码落地全链路映射

| 优化项 | 对应 R1 对标洞察 | 涉及新增 / 修改文件 | 核心符号与实现要点 | 验证方式 |
|---|---|---|---|---|
| **1. 多 Agent 适配器注册表 & 数据模型向后兼容** | `CodexBar` 多 Provider 抽象 + 上游日志 Schema 核验 | `Sources/AntigravityIslandCore/AgentAdapter.swift` (NEW)<br>`Sources/AntigravityIslandCore/ClaudeCodeAdapter.swift` (NEW)<br>`Sources/AntigravityIslandCore/CodexAdapter.swift` (NEW)<br>`Sources/AntigravityIslandCore/GeminiCLIAdapter.swift` (NEW)<br>`Sources/AntigravityIslandCore/Models.swift`<br>`Sources/AntigravityIslandCore/SharedPaths.swift`<br>`Sources/AntigravityIslandCore/JSONHelpers.swift` | - 定义 `AgentKind`（`antigravity`/`claudeCode`/`codex`/`geminiCLI`）、`TokenUsage`、`ProviderDiagnostics`、`AgentDiscoveredFile`、`AgentTranscriptAdapter`、`AntigravityTranscriptAdapter` 与 `AgentAdapterRegistry`。<br>- `ClaudeCodeAdapter` 扫描 `~/.claude/projects/`，过滤 `agent-*.jsonl` 与 `isSidechain == true`，解析 `tool_use`/`tool_result`/`AskUserQuestion`/`ExitPlanMode`/`TodoWrite` 与 `usage`。<br>- `CodexAdapter` 按 `YYYY/MM/DD` 剪枝扫描 `~/.codex/sessions/` 与 `archived_sessions/`，解包字符串化 `arguments` 与 `token_count`（防 `info: null`）。<br>- `GeminiCLIAdapter` 兼容单对象 `session-*.json` 与 `.jsonl`，提取 `thoughts`/`toolCalls`/`tokens`/`error` 及无 `cwd` 目录兜底。<br>- `SessionState` 与 `AppSettings` 通过显式 `CodingKeys` + `decodeIfPresent` 保证旧版 JSON 无损解码（默认 `agentKind == .antigravity`、`enabledAgents == allCases`、`hoverToExpand == true`、`showElapsedInCompact == true`）。 | `MultiAgentAdaptersTests.swift` 覆盖三端 Fixture 解析与旧版 JSON 向后兼容；`AntigravityIslandCoreTests.swift` 原有 8 项测试保持全绿。 |
| **2. Hook Payload 协议消歧与无冲突会话 ID** | `claude-island` / `AgentNotch` 多工具 Hook 接入 | `Sources/AntigravityIslandCore/HookPayloadParser.swift`<br>`Sources/AntigravityIslandCore/SessionFileStore.swift`<br>`Sources/AgyIslandHook/main.swift` | - `HookPayloadParser.resolveIdentity(from:)` 按 `conversationId` -> `thread-id`/`agent-turn-complete` -> `session_id` + 显式字段/`transcript_path` 路径（`/.gemini/` vs `/.claude/`）/事件名（`BeforeTool`/`AfterTool`/`AfterAgent` vs `PreToolUse`/`PostToolUse`/`Stop`）精确消歧。<br>- `AgentKind.canonicalSessionId(rawId:)` 生成无冲突 ID（Antigravity 保留原始 ID，其余加 `claude:` / `codex:` / `gemini:` 前缀），并在 `SessionFileStore.saveSession` 统一对临时文件名做 `sanitizedSessionFilenameComponent`。<br>- `AgyIslandHookCLI` 仅在 `current.agentKind == .antigravity` 时调用本地 `GetConversation` RPC，确保 Claude/Codex/Gemini Hook 永不阻塞；保持 `AGY_ISLAND_SESSIONS_DIR` 测试隔离并始终输出 `{}\n`。 | `MultiAgentAdaptersTests.swift` 验证 Claude/Codex/Gemini Hook 消歧与状态流转；使用 `AGY_ISLAND_SESSIONS_DIR` 实测 `agy-island-hook` CLI 端到端写入。 |
| **3. 后台扫描 Actor 与纯值类型状态协调器** | 工程稳定性与异步解耦 | `Sources/AntigravityIsland/SessionScannerActor.swift` (NEW)<br>`Sources/AntigravityIslandCore/SessionReconciler.swift` (NEW)<br>`Sources/AntigravityIsland/SessionMonitor.swift` | - `SessionScannerActor` 将 `SessionFileStore.loadAllSessions()`、多 Provider 目录枚举、mtime/size 增量缓存及大文件读取全部移出 `@MainActor`。<br>- 针对 `> 2MB` 文件采用首行+末尾 512KB 对齐换行符的 tail-safe 读取，并严格限定**仅用于按行分隔的 `.jsonl` 文件**（绝不截断 Gemini 单对象 `.json`）。<br>- `SessionMonitor` 引入单飞并发守卫（`isScanning` / latest-wins）防止乱序回写。<br>- `SessionReconciler.reconcile(input:)` 统一处理 `enabledAgents` 过滤（保留 `demoSessions`）、`demo > hook+transcript > hook > transcript` 合并优先级、180s 僵尸 `.running` 过期、退避抹除（watermark）与最多 512 条有界指纹缓存。 | `MultiAgentAdaptersTests.swift` 验证 `enabledAgents` 过滤、`demoSessions` 保留、180s 过期、watermark 与 512 条指纹上限；`swift test` 全量通过。 |
| **4. 多宿主应用 / 终端智能唤醒** | `claude-island` / `CodeIsland` 宿主终端跳转 | `Sources/AntigravityIsland/AntigravityActivator.swift` | - 新增 `@MainActor static func activateSession(_ session: SessionState) -> Bool`，结合 `session.hostAppName` 与 `agentKind.hostAppPreferenceHints` 匹配运行中的宿主应用（Antigravity、Cursor、VS Code、Ghostty、iTerm2、Warp、Terminal、Zed 等），并保留既有 `activateAntigravity(copyConversationId:)` 与 `revealWorkspace(_:)` 兼容。 | 编译检查与会话卡片点击唤醒路径验证。 |
| **5. 凹耳刘海轮廓、点击穿透与交互打磨** | `boring.notch` (`NotchShape`), `DynamicNotchKit`, `Alcove`, `NotchNook`, `Atoll`, `CodexBar` | `Sources/AntigravityIsland/NotchShape.swift` (NEW)<br>`Sources/AntigravityIsland/DynamicIslandWindowController.swift`<br>`Sources/AntigravityIsland/IslandStateController.swift`<br>`Sources/AntigravityIsland/DynamicIslandView.swift`<br>`Sources/AntigravityIsland/SessionCardView.swift`<br>`Sources/AntigravityIsland/SettingsPanelView.swift`<br>`Sources/AntigravityIsland/ThemeHelpers.swift` | - `NotchShape(isNotchMode:)` 在刘海屏贴顶态渲染内嵌在分配宽度内的平滑凹耳（不越界、不被 `NSHostingView` 裁剪），外接屏使用悬浮圆角药丸。<br>- `PassthroughHostingView` 在翻转坐标系下（`convert(point, from: superview)`）判定 `interactiveBounds`，透明阴影留白点击穿透；紧凑态收紧阴影外溢；`globalClickMonitor` 依据真实渲染交互矩形而非整块 `panel.frame` 判定外部点击。<br>- 悬停展开滞回提升至 `260ms` 并受 `AppSettings.hoverToExpand` 控制；仅显式点击展开或打开设置时调用 `panel.makeKey()`，支持本地 `.keyDown` 监听 `Escape`（`keyCode == 53`）收起。<br>- 紧凑态与卡片增加分 Agent 徽章/色点、实时运行耗时、Token 用量胶囊、Agent 过滤栏、快捷复制与 3 Agent 并发 `runDemoSimulation()`。 | `swift build -c release` / `./scripts/build_app.sh` 产物构建验证与实际启动运行检查。 |
| **6. 消除 1 秒重建抖动与 Provider 诊断** | `CodexBar` 诊断与运行时能效优化 | `Sources/AntigravityIsland/AppDelegate.swift`<br>`Sources/AntigravityIsland/SettingsStore.swift`<br>`Sources/AntigravityIsland/NotificationManager.swift`<br>`Sources/AntigravityIsland/SettingsPanelView.swift` | - `AppDelegate` 缓存菜单/状态签名，仅在未读/运行数/Hook 状态/布局设置变化时重建 `NSMenu` 并触发 `refreshRestingState()`。<br>- `DynamicIslandWindowController.syncAllPanels` 对比每块屏幕的目标 `CGRect` 与 `IslandPresentation`，跳过无变化的 `setFrame`。<br>- `SessionMonitor` 暴露 `providerDiagnostics: [ProviderDiagnostics]`，在设置面板展示各 Agent 扫描目录数、文件数、活跃会话数与耗时。 | `./scripts/build_app.sh` 打包与运行时状态栏/设置面板验证。 |

---

## 4. Hook 机制评估结论

围绕题目中的核心决策点——**「是否调整现有 Hook 机制」**——在对比 `claude-island` 的阻塞式 `PreToolUse` 权限审批拦截模式与 `CodexBar` 的本地被动采集模式后，得出如下架构结论并落地实施：

1. **保留 Antigravity 零权限干扰生命周期 Hook（不注入 `PreToolUse`）**：
   - **现状与历史教训**：Antigravity 原有设计刻意不在 `~/.gemini/config/hooks.json` 中注册 `PreToolUse`（`HookInstaller.status` 甚至会将包含 `PreToolUse` 的旧配置标记为 `.outdated`），而仅挂接 `SessionStart`、`PreInvocation`、`PostToolUse`、`PostInvocation` 与 `Stop`。同时 `agy-island-hook` 始终在标准输出写入 `{}\n` 并在 `< 5ms` 内退出（仅 Antigravity 在缺失自定义标题时发起上限 `250ms–300ms` 的本地 LS 查询）。
   - **不改为阻塞拦截的原因**：虽然 `claude-island` 通过 Hook 阻断工具调用以在灵动岛上弹出「允许/拒绝」按钮，但该方式一旦监控 App 退出、Socket 超时或跨工具协议变更，便会直接卡死用户的 Agent 执行流水线；相比之下，Antigravity 与各终端 Agent 本身已具备原生交互确认流，灵动岛定位为**零风险伴随式观察与唤醒入口（Observe & Jump）**，可在 `< 5ms` 零阻塞的前提下准确识别待处理提问、方案确认与执行超时。
2. **「零配置被动日志适配器 + 可选非阻塞 Hook 兼容」双轨扩展**：
   - **开箱即用零侵入**：面向 Claude Code、Codex CLI 与 Gemini CLI，默认通过 `ClaudeCodeAdapter`、`CodexAdapter`、`GeminiCLIAdapter` 被动扫描本地落盘会话日志，**不主动篡改 `~/.claude/settings.json`、`~/.codex/config.toml` 或 `~/.gemini/settings.json`**，避免与其他开发者插件或 Hook 冲突。
   - **按需扩展能力**：同时在 `HookPayloadParser` 与 `agy-island-hook` 中完整适配了 Claude Code、Gemini CLI 与 Codex CLI `notify` 的事件 Schema，并为 `ANTIGRAVITY_LS_ADDRESS` 标题查询加上严格的 `current.agentKind == .antigravity` 门控。用户若希望获得亚秒级状态推送，可自行将 `agy-island-hook` 挂载到对应工具的非阻塞 Hook/Notify 中即可无缝生效。

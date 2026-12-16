# Changelog

本文档记录 **AgentIsland** 的主要版本变更与演进历史，格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)。

## [Unreleased]

## [1.0.0] - 2026-12-16

> 首个正式公开 Release 版本。基于同类开源项目（`boring.notch`、`DynamicNotchKit`、`NotchDrop`、`Alcove`、`NotchNook`、`Atoll`、`claude-island`、`AgentNotch`、`CodexBar`、`CodeIsland`）的全面对标分析完成多 Agent 适配、异步扫描架构、刘海双形态与点击穿透重构，并配置 GitHub Actions CI 与 Universal Binary 自动发布。详细调研与追溯见 [docs/BENCHMARK_ANALYSIS.md](docs/BENCHMARK_ANALYSIS.md)。

### Added
- **GitHub Actions CI & Release 自动化**：新增 `.github/workflows/ci.yml`（PR/Push 自动运行 `swift test` 与 macOS `.app` 打包校验）与 `.github/workflows/release.yml`（推送 `v*` 标签自动构建 Apple Silicon + Intel Universal `.app` 归档、SHA256 校验并发布 GitHub Release）。
- **多 Agent 零配置并发监控**：
  - 新增统一适配器抽象与注册表 `AgentAdapterRegistry`（`AgentAdapter.swift`），在保留 Antigravity 双引擎的同时，开箱新增三款主流 Coding Agent 适配器：
    - **Claude Code**（`ClaudeCodeAdapter.swift`）：自动扫描 `~/.claude/projects/<project>/*.jsonl`，过滤 `agent-*.jsonl` 与 `isSidechain` 子会话，解析思考摘要、工具执行、`AskUserQuestion`/`ExitPlanMode` 待处理事件、`TodoWrite` 步骤与 Token 用量。
    - **Codex CLI**（`CodexAdapter.swift`）：按 `YYYY/MM/DD` 日期剪枝扫描 `~/.codex/sessions/` 与 `archived_sessions/`，解析工具调用、`token_count` 与异常中断。
    - **Gemini CLI**（`GeminiCLIAdapter.swift`）：兼容扫描 `~/.gemini/tmp/<project>/chats/session-*.json` 与 `.jsonl`，提取思考流、`toolCalls`、`tokens` 遥测与错误状态。
  - 扩展 `HookPayloadParser` 与 `agy-island-hook`，在保留 Antigravity 零权限干扰（不注入 `PreToolUse`）的同时，兼容 Claude Code、Codex CLI（`notify` 回调）与 Gemini CLI 的非阻塞 Hook 载荷。
- **异步扫描与可测试状态机架构**：
  - 新增 `SessionScannerActor.swift`，将磁盘目录枚举、文件读取、`mtime+size` 增量缓存与 JSONL 解析全部移出 `@MainActor`。
  - 新增 `SessionReconciler.swift`，将多源状态合并优先级（`demo > hook+transcript > hook > transcript`）、180s 僵尸运行态过期、退避抹除（watermark）及告警去重逻辑抽离为纯值类型状态机。
- **刘海双形态、点击穿透与多宿主交互**：
  - 新增 `NotchShape.swift`，硬件刘海屏贴顶态渲染平滑内嵌凹耳轮廓，外接/非刘海显示器自动切换为悬浮圆角药丸。
  - 新增 `PassthroughHostingView` 透明区域点击穿透，仅可见岛体响应指针与点击，不再遮挡菜单栏状态图标与下方窗口。
  - 升级 `AntigravityActivator.activateSession`，按会话所属 Agent 与宿主线索智能切回 Antigravity、Cursor、VS Code、Ghostty、iTerm2、Warp、Terminal、Zed 等宿主 IDE/终端。
- **UI 遥测、可观测性与演示模式**：
  - 紧凑态与展开态新增分 Agent 品牌徽章（`AGY`/`CLD`/`CDX`/`GEM`）、实时运行耗时、Token 用量胶囊、多 Agent 筛选栏及一键复制会话 ID/摘要。
  - 设置面板新增各 Agent 启用开关、`悬停自动展开` / `紧凑态显示耗时` 开关与 **Provider 诊断面板**（目录数、扫描文件数、活跃会话数与耗时）。
  - 升级演示模式为 3-Agent 并发模拟（`runDemoSimulation`）。
- **文档与测试**：
  - 新增 [docs/BENCHMARK_ANALYSIS.md](docs/BENCHMARK_ANALYSIS.md) 对标分析与 R1 → R2 追溯报告。
  - 新增 `Tests/AntigravityIslandCoreTests/MultiAgentAdaptersTests.swift`（13 项核心单元测试，含多字节 UTF-8 截断边界回归测试），总测试数提升至 21/21 全通过。

### Changed
- **交互与焦点策略优化**：悬停展开滞回提升至 `260ms`；悬停不再抢占前台 IDE/终端键盘焦点，仅在显式点击或打开设置时聚焦窗口，并支持按 **`Escape`** 一键收起；收紧紧凑态阴影外溢。
- **降低空闲期系统开销**：`AppDelegate` 引入状态与菜单签名缓存，`DynamicIslandWindowController` 增加逐屏几何与展示状态 Diff，消除空闲期 1 秒级的 `NSMenu` 重建与冗余 `setFrame` 抖动。
- **数据模型向后兼容**：`Models.swift` 中的 `SessionState` 与 `AppSettings` 扩展 `agentKind`、`startedAt`、`tokenUsage`、`hostAppName`、`enabledAgents`、`hoverToExpand`、`showElapsedInCompact` 等字段，使用 `decodeIfPresent` 保证旧版持久化配置与会话快照无损升级。
- 更新 [README.md](README.md) 同步多 Agent 特性、交互架构与构建说明。

### Fixed
- 修复长时间运行下 `seenAlertFingerprints` 无界增长风险，改为最多 512 条的有界 FIFO 去重缓存。
- 修复超大 `.jsonl`（`> 2MB`）读取开销与截断乱码问题：采用首行 + 末尾 512KB 对齐换行与多字节 UTF-8 边界读取，并严格限定不对单对象 `.json`（如 Gemini CLI 会话）截断。
- 修复多工具 Hook 载荷冲突问题：精确消歧 Claude Code 与 Gemini CLI 的 `session_id` + `hook_event_name` 载荷，采用前缀规范化会话 ID（`claude:` / `codex:` / `gemini:`），并对持久化文件名做安全字符清洗。
- 修复非 Antigravity Hook 可能触发本地语言服务器 RPC 查询的问题：将 `GetConversation` RPC 严格限定于 `.antigravity` 会话，确保多端 Hook 保持 `< 10ms` 非阻塞返回。

---

## [0.1.0-alpha] - 2026-12-14

### Added
- 初始化 **AgentIsland** macOS 灵动岛应用（原生 SwiftUI + AppKit `NSPanel`），支持 Antigravity 生命周期 Hook（`agy-island-hook`）与 `transcript.jsonl` 双引擎监控。
- 支持通过本地服务解析真实对话标题，并在紧凑态药丸中轮播多任务状态（`aecedb5`）。
- 支持多屏幕停靠策略、宽度档位、常驻/按需弹出切换、系统通知与提示音提醒。

### Fixed
- 修复任务关闭/清除、空闲待机状态重置与紧凑态跑马灯滚动问题（`9b77c20`）。
- 修复 Swift 6 下 `UNUserNotificationCenter` 授权回调引发的 `@MainActor` 崩溃（`b9084bf`）。
- 修复漏触发 `Stop` Hook 时过期运行态会话长期残留的问题（`cc7c6ad`）。
- 修复误报权限审批提醒及步骤序号未按 1-based 显示的问题（`e2938ca`）。

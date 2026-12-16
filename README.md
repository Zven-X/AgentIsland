# AgentIsland (macOS)

[![CI](https://github.com/Zven-X/AgentIsland/actions/workflows/ci.yml/badge.svg)](https://github.com/Zven-X/AgentIsland/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Zven-X/AgentIsland)](https://github.com/Zven-X/AgentIsland/releases)

原生 **SwiftUI + AppKit (`NSPanel`)** 开发的 macOS 灵动岛程序，用于实时监控多款 AI Coding Agent（现已开箱支持 **Antigravity**、**Claude Code**、**Codex CLI** 与 **Gemini CLI**）的活跃会话进展，并在有待处理事项、任务完成、阶段推进或执行异常时第一时间通知你。

> 相关文档：[对标调研与架构追溯](docs/BENCHMARK_ANALYSIS.md) · [产品定位与演进边界](docs/PRODUCT_POSITIONING.md) · [变更日志](CHANGELOG.md)

## 核心特性

- **多 Agent 零配置并发监控**
  - **Antigravity** (`AGY`)：保留零权限干扰的 Lifecycle Hooks 引擎（`~/.gemini/config/hooks.json` + 原生 Swift 二进制 `agy-island-hook`，< 5ms 执行、不注入 `PreToolUse`）与 `transcript.jsonl` 日志双引擎兜底。
  - **Claude Code** (`CLD`)：零配置自动扫描 `~/.claude/projects/<project>/*.jsonl`，自动过滤 `agent-*.jsonl` / `isSidechain` 子会话记录，提取思考摘要、工具执行、`AskUserQuestion`/`ExitPlanMode` 待处理状态、`TodoWrite` 步骤与 Token 用量；同时兼容 Claude Code Hook Payload。
  - **Codex CLI** (`CDX`)：零配置按日期剪枝扫描 `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` 与 `archived_sessions/`，解析工具调用、`token_count` 与异常中断；同时兼容 `config.toml` 的 `notify` 回调。
  - **Gemini CLI** (`GEM`)：零配置扫描 `~/.gemini/tmp/<project>/chats/session-*.json*`，提取思考流、`toolCalls`（含 `awaiting_approval`）、`tokens` 遥测与错误状态；同时兼容 Gemini CLI Hook 事件消歧。
  - 支持在设置中按需开启/关闭任意 Agent 适配器，并查看 **Provider 诊断面板**（已发现目录数、扫描文件数、活跃会话与扫描耗时）。
- **精准事件识别与提醒**
  - **待处理提醒**（琥珀色高亮 + 提示音 + macOS 系统通知）：Agent 提问、方案等待确认（`RequestFeedback` / `ExitPlanMode`）、需要授权执行或长耗时工具等待。
  - **任务完成提醒**（翠绿高亮 + 提示音 + 系统通知）：回合正常结束，展示最新回复摘要与耗时/Token 遥测。
  - **错误中断提醒**（珊瑚红高亮 + 提示音 + 系统通知）：工具执行异常或会话报错终止。
  - **阶段性进展提示**（天蓝轻量脉动）：`update_focus` 焦点更新、`update_steps` / `TodoWrite` 步骤清单推进。
- **刘海轮廓、点击穿透与防误触交互**
  - **双形态 `NotchShape`**：刘海屏贴顶态渲染平滑内嵌凹耳轮廓，外接/非刘海显示器自动切换为菜单栏悬浮圆角药丸。
  - **透明边缘点击穿透 (`PassthroughHostingView`)**：仅可见岛体区域响应指针与点击，周围透明阴影不再遮挡菜单栏状态图标与下方窗口。
  - **有意图交互**：悬停展开带 `260ms` 滞回（可在设置中关闭 `悬停自动展开`）且不抢占终端/IDE 键盘焦点；仅在显式点击或打开设置时聚焦窗口，并支持 **`Escape` 一键收起**。
  - **多屏幕自适应**：支持 **主屏 / 刘海屏**、**跟随鼠标屏幕**、**固定指定屏幕** 以及 **所有屏幕同时停靠**，支持 `紧凑 / 自动适配 / 宽松` 三档宽度与 **「常驻顶部药丸 / 仅进展或通知时弹出」** 切换。
- **异步稳定性与多宿主智能唤醒**
  - **后台 `SessionScannerActor` + `SessionReconciler`**：磁盘枚举、缓存比对与 JSONL 解析全部移出主线程，配合单飞并发守卫与有界（512 条）告警指纹缓存，杜绝空闲期 1 秒菜单/窗口重建抖动。
  - **多宿主一键跳转 (`AntigravityActivator.activateSession`)**：点击不同 Agent 会话卡片可智能切回对应宿主 IDE 或终端（Antigravity、Cursor、VS Code、Ghostty、iTerm2、Warp、Terminal 等），支持一键复制会话 ID/摘要及 **多 Agent 并发演示模式**。

## 下载与安装（macOS 14+）

直接从 [GitHub Releases](https://github.com/Zven-X/AgentIsland/releases) 下载最新 `AgentIsland-*-macos-universal.zip`（支持 Apple Silicon 与 Intel）：

```bash
# 解压并将 AntigravityIsland.app 移入 /Applications 后，如遇未公证拦截提示可执行：
xattr -dr com.apple.quarantine /Applications/AntigravityIsland.app
open /Applications/AntigravityIsland.app
```

## 从源码构建与运行

```bash
# 运行单元测试（包含核心与多 Agent 适配器测试）
swift test

# 打包为 macOS .app 应用（生成 build/AntigravityIsland.app）
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# 启动应用
open build/AntigravityIsland.app
```

> 若在受限沙盒环境下遇到 Clang Module Cache 权限问题，可使用：
> `CLANG_MODULE_CACHE_PATH=/tmp/swift_mod_cache swift test --disable-sandbox`

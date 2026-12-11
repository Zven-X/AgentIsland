# AgentIsland (macOS)

原生 **SwiftUI + AppKit (`NSPanel`)** 开发的 macOS 灵动岛程序，用于实时监控多款 AI Coding Agent（当前已深度适配 **Antigravity**，架构预留扩展 **Codex**、**Claude Code** 等工具）的活跃会话进展，并在有待处理事项、任务完成、阶段推进或执行异常时第一时间通知你。

## 核心特性

- **双引擎实时监控**
  - **Lifecycle Hooks 实时引擎**：通过 `~/.gemini/config/hooks.json` 挂载轻量原生 Swift 二进制 `agy-island-hook`（< 5ms 执行，不注入 `PreToolUse`，100% 零权限干扰），实时捕获 `SessionStart`、`PreInvocation`、`PostToolUse`、`PostInvocation`、`Stop` 事件。
  - **`transcript.jsonl` 日志兜底**：自动扫描本地活跃会话日志，即使后启动应用也能自动发现现有会话并提取标题、步骤进度与最新回复摘要。
- **精准事件识别与提醒**
  - **待处理提醒**（琥珀色高亮 + 提示音 + macOS 系统通知）：Agent 提问（`ask_question`）、方案等待确认（`RequestFeedback`）、需要授权执行（`BypassSandbox`）。
  - **任务完成提醒**（翠绿高亮 + 提示音 + 系统通知）：回合正常结束（`Stop`），展示回复摘要。
  - **错误中断提醒**（珊瑚红高亮 + 提示音 + 系统通知）：工具执行异常或会话报错终止。
  - **阶段性进展提示**（天蓝轻量脉动）：`update_focus` 焦点更新、`update_steps` 步骤清单推进。
- **多屏幕停靠与菜单栏自适应**
  - 支持 **主屏 / 刘海屏**、**跟随鼠标屏幕**、**固定指定屏幕** 以及 **所有屏幕同时停靠** 四种模式。
  - 自动适配刘海屏安全区与外接显示器菜单栏高度，提供 `紧凑 / 自动适配 / 宽松` 三档宽度调节，支持 **「常驻顶部药丸」** 与 **「仅进展/通知时弹出」** 切换。
- **一键管理与跳转**
  - 应用内与菜单栏提供 **一键安装 / 同步 / 卸载 Hook**，安全合并写入配置，完整保留其他已有 Hook。
  - 点击灵动岛中的会话卡片可一键切回对应应用，并支持「演示流程」快速体验全部通知形态。

## 构建与运行

```bash
# 运行单元测试
swift test

# 打包为 macOS .app 应用（生成 build/AntigravityIsland.app）
chmod +x scripts/build_app.sh
./scripts/build_app.sh

# 启动应用
open build/AntigravityIsland.app
```

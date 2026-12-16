# AgentIsland 产品定位、生态覆盖评估与演进边界

> 本文档回答一个核心架构与产品问题：**「开源生态里已有不少 macOS 灵动岛与 AI Agent 监控工具，AgentIsland 是否在重复造轮子？它真正的差异化护城河和演进边界是什么？」**
>
> 技术层面的同类项目对标矩阵与代码落地追溯，见 [docs/BENCHMARK_ANALYSIS.md](BENCHMARK_ANALYSIS.md)。

---

## 1. 核心结论

**AgentIsland 不是简单的“重复造轮子”，但必须清晰区分“可借力的通用底座”与“真正差异化的核心价值”。**

如果你的核心诉求是：
> **「在不改写各工具配置、不阻塞 Agent 执行流水线的前提下，在 macOS 顶部灵动岛统一盯住 Antigravity 与其他主流 AI Coding Agent 的实时任务状态，第一时间获知谁在等你确认、谁已完工、谁已报错，并一键跳回对应窗口」**

那么截至目前，**开源与商业生态中没有任何一个现成项目能够完整覆盖这套需求组合**。

---

## 2. 现有生态覆盖度拆解

将现有同类项目按产品定位分为三类，其能力覆盖与核心缺口如下：

| 类别 | 代表项目 | 能覆盖的部分 | 覆盖不了的关键缺口 |
|---|---|---|---|
| **通用 macOS 灵动岛框架 / 工具箱** | `boring.notch`、`DynamicNotchKit`、`NotchDrop`、`Alcove`、`NotchNook`、`Atoll` | 刘海硬件轮廓贴合、流体动效、点击穿透、多屏适配、媒体/日历/文件拖放等通用 Notch 体验 | 完全不理解 AI Coding Agent 协议与本地会话日志，无法识别思考、工具调用、方案确认（`RequestFeedback` / `ExitPlanMode`）或错误中断等业务事件。 |
| **垂直 AI Agent 灵动岛** | `claude-island / Vibe Notch`、`AgentNotch`、`CodeIsland` | Claude Code（及少数扩展到 Codex）的灵动岛状态流、终端跳转与部分权限交互 | 1. **几乎不支持 Antigravity**：缺少对其 `brain/<id>/transcript.jsonl` 双重编码工具参数、零阻塞 Lifecycle Hook、本地服务真实标题解析以及 `update_steps` / `RequestFeedback` 语义的适配；<br>2. **拦截耦合风险**：部分工具依赖阻塞式 `PreToolUse` Hook，一旦监控端退出或 Socket 超时易卡死 Agent 流水线；<br>3. **多工具覆盖不足**：少有开箱零配置同时兼容 Antigravity + Claude Code + Codex CLI + Gemini CLI 的方案。 |
| **多 Agent 菜单栏用量 / 状态工具** | `CodexBar` | 多工具自动发现、账号配额与 Token 消耗统计、Provider 诊断 | 定位偏**账单/额度观测**，并非面向实时开发节奏的**任务事件流提醒（进行中 → 等人类介入 → 完成/报错）**与高频一键跳转入口。 |

---

## 3. AgentIsland 的真正差异化护城河（What We Own）

继续投入研发应牢牢锚定以下四个差异化支点：

1. **Antigravity 一等公民深度适配**
   - 开源社区目前几乎空白的领域，覆盖 `agy-island-hook` 亚 5ms 轻量上报、`transcript.jsonl` 双引擎兜底、真实对话标题解析及核心交互事件精准映射。
2. **多 Agent 零配置并发事件流**
   - 同时接入 Antigravity、Claude Code、Codex CLI、Gemini CLI，默认采用**被动本地日志发现**，**不篡改用户的 `~/.claude/settings.json`、`~/.codex/config.toml` 或 `~/.gemini/settings.json`**，避免与其他开发者插件冲突；同时保留可选的非阻塞 Hook 兼容能力。
3. **非阻塞「Observe & Jump」安全哲学**
   - 刻意**不注入阻塞式 `PreToolUse` 拦截**，定位为零风险伴随式观察与唤醒入口：永不卡死 Agent 执行，只做高信噪比状态提醒与快速跳回原生 IDE/终端处理。
4. **面向高并发多任务开发者的克制交互**
   - 低误报提醒、按需弹出 vs 常驻切换、多屏幕自适应、紧凑态跑马灯与耗时/Token 轻遥测，以及跨 Antigravity / Cursor / VS Code / Ghostty / iTerm2 / Warp / Terminal 的智能宿主唤醒。

---

## 4. 明确的非目标边界（Non-Goals：避免真·重复造轮子）

为了防止项目偏离核心价值、陷入与成熟通用项目的低效内卷，明确以下**不做**的边界：

- **不做大而全的通用 Notch 工具箱**：不引入音乐播放器控制、日历日程、系统剪贴板、文件暂存拖放等功能（这些场景直接交由 `boring.notch`、`Alcove`、`NotchNook` 等专注产品处理）。
- **不做强侵入阻塞式审批代理**：不为了在灵动岛上放一个「允许/拒绝」按钮而牺牲 Agent 执行稳定性与跨版本协议抗脆弱性。
- **不与专业计费/配额工具正面竞争**：不追求完整账号计费报表、多组织账单汇总等重型财务统计（这类需求与 `CodexBar` 定位互补），灵动岛内仅呈现服务于当前会话判断的轻量 Token 与耗时遥测。

---

## 5. 自研价值判断与演进原则

### 5.1 什么时候值得继续自研 vs 直接用现成方案？
- **值得继续自研维护**：当你日常使用 Antigravity，或同时混跑多款 AI Coding Agent，且高度在意「零阻塞 + 低误报 + 第一时间知道哪个会话在等你」。
- **可直接采用现成开源方案**：如果你未来完全切换到单一 Claude Code 工作流、不再使用 Antigravity 且可接受 Hook 侵入，那么 `claude-island` / `AgentNotch` 已可覆盖约 70%–80% 的基础诉求。

### 5.2 后续高 ROI 演进方向
1. **持续打磨事件识别准确率与低误报率**：更精准区分「真正等待人类确认/输入」与「正常长耗时命令执行」，这是 Agent 监控工具最核心的体验壁垒。
2. **深化“一键直达”跳转精度**：在宿主应用级别唤醒的基础上，进一步探索精准定位至目标工作区窗口或终端标签页。
3. **保持原生轻量与适配器可扩展性**：UI 底座保持原生 SwiftUI + AppKit 轻量实现（必要时仅借鉴 `DynamicNotchKit` / `boring.notch` 的成熟几何与交互范式），将新 Agent 扩展收敛在独立的 `AgentTranscriptAdapter` 插件化实现中。
4. **若面向开源社区发布**：定位应保持高度聚焦——**「纯原生 Swift、零配置非阻塞、面向多 AI Coding Agent（Antigravity / Claude Code / Codex / Gemini CLI）的 macOS 实时任务灵动岛」**。

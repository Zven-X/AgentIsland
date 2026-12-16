import Foundation

public struct HookApplyResult: Sendable {
    public var session: SessionState
    public var emittedAlertKind: AlertEventKind?
    public var alertHeadline: String?
    public var alertDetail: String?

    public init(
        session: SessionState,
        emittedAlertKind: AlertEventKind? = nil,
        alertHeadline: String? = nil,
        alertDetail: String? = nil
    ) {
        self.session = session
        self.emittedAlertKind = emittedAlertKind
        self.alertHeadline = alertHeadline
        self.alertDetail = alertDetail
    }
}

public enum HookPayloadParser {
    public struct ResolvedIdentity: Sendable, Equatable {
        public var agentKind: AgentKind
        public var canonicalId: String
        public var eventName: String

        public init(agentKind: AgentKind, canonicalId: String, eventName: String) {
            self.agentKind = agentKind
            self.canonicalId = canonicalId
            self.eventName = eventName
        }
    }

    public static func resolveIdentity(from payload: [String: Any]) -> ResolvedIdentity? {
        let explicitAgent = parseExplicitAgent(
            JSONHelpers.unwrapString(payload["agent"])
                ?? JSONHelpers.unwrapString(payload["agentKind"])
                ?? JSONHelpers.unwrapString(payload["provider"])
        )

        // 1. Antigravity schema: `conversationId` present
        if let conversationId = JSONHelpers.unwrapString(payload["conversationId"]),
           !conversationId.isEmpty {
            let kind = explicitAgent ?? .antigravity
            let eventName = JSONHelpers.unwrapString(payload["hookEventName"]) ?? "Unknown"
            return ResolvedIdentity(
                agentKind: kind,
                canonicalId: kind.canonicalSessionId(rawId: conversationId),
                eventName: eventName
            )
        }

        // 2. Codex CLI notify schema: `thread-id` / `thread_id` or `type == "agent-turn-complete"`
        let codexType = JSONHelpers.unwrapString(payload["type"])
        if let threadId = JSONHelpers.unwrapString(payload["thread-id"])
            ?? JSONHelpers.unwrapString(payload["thread_id"]),
           !threadId.isEmpty {
            let kind = explicitAgent ?? .codex
            let eventName = codexType ?? JSONHelpers.unwrapString(payload["hook_event_name"]) ?? "agent-turn-complete"
            return ResolvedIdentity(
                agentKind: kind,
                canonicalId: kind.canonicalSessionId(rawId: threadId),
                eventName: eventName
            )
        }
        if codexType == "agent-turn-complete" || explicitAgent == .codex {
            let rawId = JSONHelpers.unwrapString(payload["session_id"])
                ?? JSONHelpers.unwrapString(payload["sessionId"])
                ?? JSONHelpers.unwrapString(payload["turn-id"])
            if let rawId, !rawId.isEmpty {
                return ResolvedIdentity(
                    agentKind: .codex,
                    canonicalId: AgentKind.codex.canonicalSessionId(rawId: rawId),
                    eventName: codexType ?? "agent-turn-complete"
                )
            }
            return nil
        }

        // 3. Claude Code vs Gemini CLI schema (`session_id` + `hook_event_name`)
        guard let rawSessionId = JSONHelpers.unwrapString(payload["session_id"])
            ?? JSONHelpers.unwrapString(payload["sessionId"]),
              !rawSessionId.isEmpty else {
            return nil
        }

        let eventName = JSONHelpers.unwrapString(payload["hook_event_name"])
            ?? JSONHelpers.unwrapString(payload["hookEventName"])
            ?? "Unknown"
        let transcriptPath = JSONHelpers.unwrapString(payload["transcript_path"])
            ?? JSONHelpers.unwrapString(payload["transcriptPath"])
            ?? ""

        let agentKind: AgentKind
        if let explicitAgent, explicitAgent == .claudeCode || explicitAgent == .geminiCLI {
            agentKind = explicitAgent
        } else if transcriptPath.contains("/.gemini/") {
            agentKind = .geminiCLI
        } else if transcriptPath.contains("/.claude/") {
            agentKind = .claudeCode
        } else if isGeminiSpecificEvent(eventName) {
            agentKind = .geminiCLI
        } else if isClaudeSpecificEvent(eventName) {
            agentKind = .claudeCode
        } else {
            agentKind = explicitAgent ?? .claudeCode
        }

        return ResolvedIdentity(
            agentKind: agentKind,
            canonicalId: agentKind.canonicalSessionId(rawId: rawSessionId),
            eventName: eventName
        )
    }

    private static func parseExplicitAgent(_ raw: String?) -> AgentKind? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "antigravity", "agy": return .antigravity
        case "claude", "claudecode", "claude_code", "claude-code": return .claudeCode
        case "codex", "codexcli", "codex-cli", "openai-codex": return .codex
        case "gemini", "geminicli", "gemini_cli", "gemini-cli": return .geminiCLI
        default: return nil
        }
    }

    private static func isGeminiSpecificEvent(_ eventName: String) -> Bool {
        switch eventName {
        case "BeforeTool", "AfterTool", "AfterAgent", "BeforeAgent", "BeforeModel", "AfterModel", "Notification":
            return true
        default:
            return false
        }
    }

    private static func isClaudeSpecificEvent(_ eventName: String) -> Bool {
        switch eventName {
        case "PreToolUse", "PostToolUse", "PostToolUseFailure", "UserPromptSubmit",
             "Stop", "StopFailure", "SubagentStart", "SubagentStop":
            return true
        default:
            return false
        }
    }

    public static func apply(
        payloadData: Data,
        to existing: SessionState?,
        now: Date = Date()
    ) -> HookApplyResult? {
        guard let rawObj = try? JSONSerialization.jsonObject(with: payloadData),
              let dict = rawObj as? [String: Any] else {
            return nil
        }
        return apply(payload: dict, to: existing, now: now)
    }

    public static func apply(
        payload: [String: Any],
        to existing: SessionState?,
        now: Date = Date()
    ) -> HookApplyResult? {
        guard let identity = resolveIdentity(from: payload) else {
            return nil
        }

        let agentKind = identity.agentKind
        let canonicalId = identity.canonicalId
        let eventName = identity.eventName

        var session = existing ?? SessionState(
            id: canonicalId,
            title: agentKind.defaultSessionTitle,
            source: .hook,
            updatedAt: now,
            agentKind: agentKind,
            startedAt: now
        )
        session.agentKind = agentKind
        if session.startedAt == nil {
            session.startedAt = now
        }
        session.source = .hook
        session.updatedAt = now
        session.lastHookEvent = eventName

        // Common metadata enrichment
        if let workspacePaths = payload["workspacePaths"] as? [String],
           let firstPath = workspacePaths.first, !firstPath.isEmpty {
            session.workspacePath = firstPath
            session.workspaceName = JSONHelpers.workspaceDisplayName(from: firstPath)
        } else if let cwd = JSONHelpers.unwrapString(payload["cwd"]), !cwd.isEmpty,
                  (session.workspacePath == nil || agentKind != .antigravity) {
            session.workspacePath = cwd
            session.workspaceName = JSONHelpers.workspaceDisplayName(from: cwd)
        }

        if let transcriptPath = JSONHelpers.unwrapString(payload["transcriptPath"])
            ?? JSONHelpers.unwrapString(payload["transcript_path"]),
           !transcriptPath.isEmpty {
            session.transcriptPath = transcriptPath
        }

        if let model = JSONHelpers.friendlyModelName(
            JSONHelpers.unwrapString(payload["modelName"]) ?? JSONHelpers.unwrapString(payload["model"])
        ) {
            session.modelName = model
        }

        if let hostApp = JSONHelpers.unwrapString(payload["hostApp"])
            ?? JSONHelpers.unwrapString(payload["host_app"]),
           !hostApp.isEmpty {
            session.hostAppName = hostApp
        }

        if let rawName = JSONHelpers.unwrapString(payload["conversationTitle"])
            ?? JSONHelpers.unwrapString(payload["sessionName"])
            ?? JSONHelpers.unwrapString(payload["sessionTitle"])
            ?? JSONHelpers.unwrapString(payload["title"])
            ?? JSONHelpers.unwrapString(payload["summary"]) {
            let trimmed = JSONHelpers.truncate(rawName, maxLength: 56)
            if !trimmed.isEmpty && !SessionState.isGenericTitle(trimmed) {
                session.sessionName = trimmed
            }
        }

        let promptRaw = JSONHelpers.unwrapString(payload["lastUserInput"])
            ?? JSONHelpers.unwrapString(payload["prompt"])
            ?? extractLastInputMessage(payload["input-messages"])
        if let lastInput = JSONHelpers.cleanUserPrompt(promptRaw), !lastInput.isEmpty {
            session.currentCommand = lastInput
            if SessionState.isGenericTitle(session.title) {
                session.title = lastInput
            }
        }

        if let replyRaw = JSONHelpers.unwrapString(payload["last-assistant-message"])
            ?? JSONHelpers.unwrapString(payload["last_assistant_message"])
            ?? JSONHelpers.unwrapString(payload["prompt_response"]),
           !replyRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            session.lastReplyPreview = JSONHelpers.truncate(replyRaw, maxLength: 100)
        }

        switch agentKind {
        case .antigravity:
            return applyAntigravityEvent(eventName: eventName, payload: payload, session: session, now: now)
        case .claudeCode:
            return applyClaudeEvent(eventName: eventName, payload: payload, session: session, now: now)
        case .geminiCLI:
            return applyGeminiEvent(eventName: eventName, payload: payload, session: session, now: now)
        case .codex:
            return applyCodexEvent(eventName: eventName, payload: payload, session: session, now: now)
        }
    }

    private static func extractLastInputMessage(_ raw: Any?) -> String? {
        guard let arr = raw as? [Any] else { return nil }
        for item in arr.reversed() {
            if let s = JSONHelpers.unwrapString(item), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return s
            }
        }
        return nil
    }

    private static func clearActiveTool(_ session: inout SessionState) {
        session.activeToolName = nil
        session.activeToolId = nil
        session.activeToolSummary = nil
        session.activeToolStartedAt = nil
        session.activeToolLikelyNeedsApproval = false
        session.activeToolExpectedRunSeconds = nil
    }

    // MARK: - Antigravity Events

    private static func applyAntigravityEvent(
        eventName: String,
        payload: [String: Any],
        session initialSession: SessionState,
        now: Date
    ) -> HookApplyResult {
        var session = initialSession
        var alertKind: AlertEventKind?
        var alertHeadline: String?
        var alertDetail: String?

        switch eventName {
        case "SessionStart":
            session.status = .running
            session.pendingAction = nil
            session.lastError = nil
            session.terminationReason = nil
            if session.title == "Antigravity 会话", let ws = session.workspaceName {
                session.title = "\(ws) 新会话"
            }

        case "PreInvocation":
            let invocationNum = (payload["invocationNum"] as? NSNumber)?.intValue ?? 0
            if invocationNum == 0 {
                session.pendingAction = nil
                session.lastError = nil
                session.terminationReason = nil
                session.unreadAlert = false
                session.focus = nil
                session.thinkingSummary = nil
                if let lastInput = JSONHelpers.cleanUserPrompt(JSONHelpers.unwrapString(payload["lastUserInput"])),
                   !lastInput.isEmpty {
                    session.currentCommand = lastInput
                    if session.title == "Antigravity 会话" || session.title.hasSuffix("新会话") {
                        session.title = lastInput
                    }
                }
            }
            if session.status != .waitingForInput {
                session.status = .running
            }

        case "PreToolUse":
            let toolCall = payload["toolCall"] as? [String: Any] ?? [:]
            let toolName = JSONHelpers.unwrapString(toolCall["name"]) ?? "tool"
            let toolId = JSONHelpers.unwrapString(toolCall["id"])
            let args = toolCall["args"] as? [String: Any] ?? [:]
            let lowerTool = toolName.lowercased()

            if lowerTool == "update_focus" {
                if let newFocus = JSONHelpers.unwrapString(args["focus"]), !newFocus.isEmpty {
                    let changed = session.focus != newFocus
                    session.focus = newFocus
                    session.status = .running
                    if changed {
                        alertKind = .progress
                        alertHeadline = "进展更新"
                        alertDetail = newFocus
                        session.lastAlertFingerprint = "progress:focus:\(newFocus)"
                    }
                }
            } else if lowerTool == "update_steps" {
                if let newSteps = JSONHelpers.parseSteps(from: args["steps"]) {
                    let oldDone = session.completedStepsCount
                    let oldStepNum = session.displayStepNumber
                    let oldCurrent = session.currentInProgressStep?.title
                    session.steps = newSteps
                    session.status = .running
                    let newDone = session.completedStepsCount
                    let newStepNum = session.displayStepNumber
                    let newCurrent = session.currentInProgressStep?.title
                    if newStepNum != oldStepNum || newDone != oldDone || newCurrent != oldCurrent {
                        alertKind = .progress
                        alertHeadline = "步骤进度 (\(newStepNum)/\(newSteps.count))"
                        alertDetail = newCurrent ?? (newDone == newSteps.count ? "全部步骤已完成" : "任务清单已更新")
                        session.lastAlertFingerprint = "progress:steps:\(newStepNum):\(newCurrent ?? "")"
                    }
                }
            } else if lowerTool == "ask_question" {
                let q = JSONHelpers.extractFirstQuestion(from: args["questions"]) ?? "Agent 提出了问题，等待你选择"
                session.status = .waitingForInput
                session.activeToolName = toolName
                session.activeToolId = toolId
                session.activeToolSummary = "等待回答：\(q)"
                session.activeToolStartedAt = now
                session.activeToolLikelyNeedsApproval = true
                session.activeToolExpectedRunSeconds = nil
                session.pendingAction = PendingAction(
                    kind: .question,
                    title: "Agent 等待你回答",
                    detail: q,
                    toolName: toolName,
                    since: now
                )
                session.unreadAlert = true
                alertKind = .pendingAction
                alertHeadline = "待处理 · 等待你的回答"
                alertDetail = q
                session.lastAlertFingerprint = "pending:question:\(toolId ?? q)"
            } else if (lowerTool == "write_file" || lowerTool == "edit_file"),
                      let feedbackSummary = JSONHelpers.extractArtifactRequestFeedback(from: args) {
                session.status = .waitingForInput
                session.activeToolName = toolName
                session.activeToolId = toolId
                session.activeToolSummary = feedbackSummary
                session.activeToolStartedAt = now
                session.activeToolLikelyNeedsApproval = false
                session.activeToolExpectedRunSeconds = nil
                session.pendingAction = PendingAction(
                    kind: .planReview,
                    title: "方案待你确认",
                    detail: feedbackSummary,
                    toolName: toolName,
                    since: now
                )
                session.unreadAlert = true
                alertKind = .pendingAction
                alertHeadline = "待处理 · 方案等待确认"
                alertDetail = feedbackSummary
                session.lastAlertFingerprint = "pending:plan:\(toolId ?? feedbackSummary)"
            } else {
                let (summary, likelyApproval) = JSONHelpers.summarizeToolCall(name: toolName, args: args)
                session.status = .running
                session.activeToolName = toolName
                session.activeToolId = toolId
                session.activeToolSummary = summary
                session.activeToolStartedAt = now
                session.activeToolLikelyNeedsApproval = likelyApproval
                session.activeToolExpectedRunSeconds = JSONHelpers.expectedRunSeconds(name: toolName, args: args)
                if session.pendingAction?.kind != .planReview {
                    session.pendingAction = nil
                }
            }

        case "PostToolUse":
            let toolCall = payload["toolCall"] as? [String: Any] ?? [:]
            let toolName = JSONHelpers.unwrapString(toolCall["name"]) ?? ""
            let toolId = JSONHelpers.unwrapString(toolCall["id"])
            let args = toolCall["args"] as? [String: Any] ?? [:]
            let lowerTool = toolName.lowercased()
            let errorText = JSONHelpers.unwrapString(payload["error"])

            if session.activeToolId == nil || session.activeToolId == toolId {
                clearActiveTool(&session)
            }

            if lowerTool == "update_focus" {
                if let newFocus = JSONHelpers.unwrapString(args["focus"]), !newFocus.isEmpty {
                    let changed = session.focus != newFocus
                    session.focus = newFocus
                    session.status = .running
                    if changed {
                        alertKind = .progress
                        alertHeadline = "进展更新"
                        alertDetail = newFocus
                        session.lastAlertFingerprint = "progress:focus:\(newFocus)"
                    }
                }
            } else if lowerTool == "update_steps" {
                if let newSteps = JSONHelpers.parseSteps(from: args["steps"]) {
                    let oldDone = session.completedStepsCount
                    let oldStepNum = session.displayStepNumber
                    let oldCurrent = session.currentInProgressStep?.title
                    session.steps = newSteps
                    session.status = .running
                    let newDone = session.completedStepsCount
                    let newStepNum = session.displayStepNumber
                    let newCurrent = session.currentInProgressStep?.title
                    if newStepNum != oldStepNum || newDone != oldDone || newCurrent != oldCurrent {
                        alertKind = .progress
                        alertHeadline = "步骤进度 (\(newStepNum)/\(newSteps.count))"
                        alertDetail = newCurrent ?? (newDone == newSteps.count ? "全部步骤已完成" : "任务清单已更新")
                        session.lastAlertFingerprint = "progress:steps:\(newStepNum):\(newCurrent ?? "")"
                    }
                }
            } else if (lowerTool == "write_file" || lowerTool == "edit_file"),
                      let feedbackSummary = JSONHelpers.extractArtifactRequestFeedback(from: args) {
                session.status = .waitingForInput
                session.pendingAction = PendingAction(
                    kind: .planReview,
                    title: "方案待你确认",
                    detail: feedbackSummary,
                    toolName: toolName,
                    since: now
                )
                session.unreadAlert = true
                alertKind = .pendingAction
                alertHeadline = "待处理 · 方案等待确认"
                alertDetail = feedbackSummary
                session.lastAlertFingerprint = "pending:plan:\(toolId ?? feedbackSummary)"
            } else if lowerTool == "ask_question" || session.pendingAction?.kind == .toolApproval {
                session.pendingAction = nil
                session.status = .running
            }

            if let errorText, !errorText.isEmpty {
                let cleaned = JSONHelpers.truncate(errorText, maxLength: 100)
                session.lastError = cleaned
                session.unreadAlert = true
                alertKind = .error
                alertHeadline = "工具执行异常 (\(toolName))"
                alertDetail = cleaned
                session.lastAlertFingerprint = "error:tool:\(toolId ?? toolName):\(cleaned)"
            }

        case "PostInvocation":
            if session.status == .needsApproval {
                session.status = .running
                session.pendingAction = nil
            }
            clearActiveTool(&session)

        case "Stop":
            let reason = JSONHelpers.unwrapString(payload["terminationReason"]) ?? "NO_TOOL_CALL"
            let errorText = JSONHelpers.unwrapString(payload["error"])
            session.terminationReason = reason
            clearActiveTool(&session)

            if reason == "ERROR" || (errorText != nil && !errorText!.isEmpty) {
                let detail = JSONHelpers.truncate(errorText ?? "会话因异常中断", maxLength: 110)
                session.status = .error
                session.lastError = detail
                session.pendingAction = PendingAction(
                    kind: .error,
                    title: "执行出错",
                    detail: detail,
                    since: now
                )
                session.unreadAlert = true
                alertKind = .error
                alertHeadline = "会话执行出错"
                alertDetail = detail
                session.lastAlertFingerprint = "error:stop:\(Int(now.timeIntervalSince1970)):\(detail)"
            } else if reason == "USER_CANCELED" {
                session.status = .idle
                session.pendingAction = nil
            } else if reason == "MAX_INVOCATIONS" || reason == "MAX_TOKEN_BUDGET_EXCEEDED" || reason == "MAX_FORCED_INVOCATIONS" {
                let detail = reason == "MAX_TOKEN_BUDGET_EXCEEDED" ? "达到 Token 上限，等待你继续" : "达到单轮调用上限，等待你继续"
                session.status = .waitingForInput
                session.pendingAction = PendingAction(
                    kind: .question,
                    title: "会话已暂停",
                    detail: detail,
                    since: now
                )
                session.unreadAlert = true
                alertKind = .pendingAction
                alertHeadline = "待处理 · 会话暂停"
                alertDetail = detail
                session.lastAlertFingerprint = "pending:limit:\(reason):\(Int(now.timeIntervalSince1970))"
            } else {
                if session.pendingAction?.kind == .planReview {
                    session.status = .waitingForInput
                    session.unreadAlert = true
                    alertKind = .pendingAction
                    alertHeadline = "待处理 · 方案等待确认"
                    alertDetail = session.pendingAction?.detail ?? "请查看并确认执行计划"
                    session.lastAlertFingerprint = "pending:plan-stop:\(Int(now.timeIntervalSince1970))"
                } else {
                    session.status = .completed
                    session.pendingAction = nil
                    session.unreadAlert = true
                    alertKind = .completed
                    alertHeadline = "任务已完成"
                    alertDetail = session.focus ?? session.lastReplyPreview ?? "有新的回复等待查看"
                    session.lastAlertFingerprint = "completed:\(Int(now.timeIntervalSince1970))"
                }
            }

        default:
            break
        }

        return HookApplyResult(
            session: session,
            emittedAlertKind: alertKind,
            alertHeadline: alertHeadline,
            alertDetail: alertDetail
        )
    }

    // MARK: - Claude Code Events

    private static func applyClaudeEvent(
        eventName: String,
        payload: [String: Any],
        session initialSession: SessionState,
        now: Date
    ) -> HookApplyResult {
        var session = initialSession
        var alertKind: AlertEventKind?
        var alertHeadline: String?
        var alertDetail: String?

        let toolName = JSONHelpers.unwrapString(payload["tool_name"]) ?? "tool"
        let toolId = JSONHelpers.unwrapString(payload["tool_use_id"])
        let toolInput = (payload["tool_input"] as? [String: Any])
            ?? (JSONHelpers.unwrapJSONObject(payload["tool_input"]) as? [String: Any])
            ?? [:]

        switch eventName {
        case "SessionStart":
            session.status = .running
            session.pendingAction = nil
            session.lastError = nil
            session.terminationReason = nil
            if SessionState.isGenericTitle(session.title), let ws = session.workspaceName {
                session.title = "\(ws) 新会话"
            }

        case "UserPromptSubmit":
            session.status = .running
            session.pendingAction = nil
            session.lastError = nil
            session.terminationReason = nil
            session.unreadAlert = false
            session.focus = nil
            session.thinkingSummary = nil
            clearActiveTool(&session)

        case "PreToolUse":
            let lowerTool = toolName.lowercased()
            if lowerTool == "askuserquestion" {
                let q = JSONHelpers.extractFirstQuestion(from: toolInput["questions"]) ?? "Claude Code 等待你的回答"
                session.status = .waitingForInput
                session.activeToolName = toolName
                session.activeToolId = toolId
                session.activeToolSummary = "等待回答：\(q)"
                session.activeToolStartedAt = now
                session.activeToolLikelyNeedsApproval = true
                session.pendingAction = PendingAction(
                    kind: .question,
                    title: "Claude 等待你回答",
                    detail: q,
                    toolName: toolName,
                    since: now
                )
                session.unreadAlert = true
                alertKind = .pendingAction
                alertHeadline = "待处理 · 等待你的回答"
                alertDetail = q
                session.lastAlertFingerprint = "pending:question:\(toolId ?? q)"
            } else if lowerTool == "exitplanmode" {
                let detail = "Claude Code 请求退出计划模式并确认方案"
                session.status = .waitingForInput
                session.activeToolName = toolName
                session.activeToolId = toolId
                session.activeToolSummary = "方案待你确认"
                session.activeToolStartedAt = now
                session.pendingAction = PendingAction(
                    kind: .planReview,
                    title: "方案待你确认",
                    detail: detail,
                    toolName: toolName,
                    since: now
                )
                session.unreadAlert = true
                alertKind = .pendingAction
                alertHeadline = "待处理 · 方案等待确认"
                alertDetail = detail
                session.lastAlertFingerprint = "pending:plan:\(toolId ?? detail)"
            } else if lowerTool == "todowrite",
                      let newSteps = JSONHelpers.parseTodoSteps(from: toolInput["todos"]) {
                let oldDone = session.completedStepsCount
                let oldStepNum = session.displayStepNumber
                let oldCurrent = session.currentInProgressStep?.title
                session.steps = newSteps
                session.status = .running
                let newDone = session.completedStepsCount
                let newStepNum = session.displayStepNumber
                let newCurrent = session.currentInProgressStep?.title
                if newStepNum != oldStepNum || newDone != oldDone || newCurrent != oldCurrent {
                    alertKind = .progress
                    alertHeadline = "步骤进度 (\(newStepNum)/\(newSteps.count))"
                    alertDetail = newCurrent ?? (newDone == newSteps.count ? "全部步骤已完成" : "任务清单已更新")
                    session.lastAlertFingerprint = "progress:steps:\(newStepNum):\(newCurrent ?? "")"
                }
            } else {
                let (summary, likelyApproval) = JSONHelpers.summarizeToolCall(name: toolName, args: toolInput)
                session.status = .running
                session.activeToolName = toolName
                session.activeToolId = toolId
                session.activeToolSummary = summary
                session.activeToolStartedAt = now
                session.activeToolLikelyNeedsApproval = likelyApproval
                if session.pendingAction?.kind != .planReview {
                    session.pendingAction = nil
                }
            }

        case "PostToolUse":
            if session.activeToolId == nil || session.activeToolId == toolId {
                clearActiveTool(&session)
            }
            let lowerTool = toolName.lowercased()
            if lowerTool == "todowrite",
               let newSteps = JSONHelpers.parseTodoSteps(from: toolInput["todos"]) {
                let oldDone = session.completedStepsCount
                let oldStepNum = session.displayStepNumber
                let oldCurrent = session.currentInProgressStep?.title
                session.steps = newSteps
                session.status = .running
                let newDone = session.completedStepsCount
                let newStepNum = session.displayStepNumber
                let newCurrent = session.currentInProgressStep?.title
                if newStepNum != oldStepNum || newDone != oldDone || newCurrent != oldCurrent {
                    alertKind = .progress
                    alertHeadline = "步骤进度 (\(newStepNum)/\(newSteps.count))"
                    alertDetail = newCurrent ?? (newDone == newSteps.count ? "全部步骤已完成" : "任务清单已更新")
                    session.lastAlertFingerprint = "progress:steps:\(newStepNum):\(newCurrent ?? "")"
                }
            } else if lowerTool == "askuserquestion" || lowerTool == "exitplanmode" || session.pendingAction?.kind == .toolApproval {
                session.pendingAction = nil
                session.status = .running
            } else if session.status != .waitingForInput {
                session.status = .running
            }

            if let errorText = JSONHelpers.unwrapString(payload["error"]), !errorText.isEmpty {
                let cleaned = JSONHelpers.truncate(errorText, maxLength: 100)
                session.lastError = cleaned
                session.unreadAlert = true
                alertKind = .error
                alertHeadline = "工具执行异常 (\(toolName))"
                alertDetail = cleaned
                session.lastAlertFingerprint = "error:tool:\(toolId ?? toolName):\(cleaned)"
            }

        case "PostToolUseFailure":
            clearActiveTool(&session)
            let errText = JSONHelpers.unwrapString(payload["error"]) ?? "工具 \(toolName) 执行失败"
            let cleaned = JSONHelpers.truncate(errText, maxLength: 100)
            session.lastError = cleaned
            session.unreadAlert = true
            alertKind = .error
            alertHeadline = "工具执行异常 (\(toolName))"
            alertDetail = cleaned
            session.lastAlertFingerprint = "error:tool:\(toolId ?? toolName):\(cleaned)"

        case "Stop":
            clearActiveTool(&session)
            if let errorText = JSONHelpers.unwrapString(payload["error"]), !errorText.isEmpty {
                let detail = JSONHelpers.truncate(errorText, maxLength: 110)
                session.status = .error
                session.lastError = detail
                session.pendingAction = PendingAction(kind: .error, title: "执行出错", detail: detail, since: now)
                session.unreadAlert = true
                alertKind = .error
                alertHeadline = "会话执行出错"
                alertDetail = detail
                session.lastAlertFingerprint = "error:stop:\(Int(now.timeIntervalSince1970)):\(detail)"
            } else if session.pendingAction?.kind == .planReview {
                session.status = .waitingForInput
                session.unreadAlert = true
                alertKind = .pendingAction
                alertHeadline = "待处理 · 方案等待确认"
                alertDetail = session.pendingAction?.detail ?? "请查看并确认执行计划"
                session.lastAlertFingerprint = "pending:plan-stop:\(Int(now.timeIntervalSince1970))"
            } else {
                session.status = .completed
                session.pendingAction = nil
                session.unreadAlert = true
                alertKind = .completed
                alertHeadline = "任务已完成"
                alertDetail = session.lastReplyPreview ?? session.focus ?? "Claude Code 回合已完成"
                session.lastAlertFingerprint = "completed:\(Int(now.timeIntervalSince1970))"
            }

        case "StopFailure":
            clearActiveTool(&session)
            let errText = JSONHelpers.unwrapString(payload["error"])
                ?? JSONHelpers.unwrapString(payload["error_details"])
                ?? "Claude Code 会话中断"
            let detail = JSONHelpers.truncate(errText, maxLength: 110)
            session.status = .error
            session.lastError = detail
            session.pendingAction = PendingAction(kind: .error, title: "执行出错", detail: detail, since: now)
            session.unreadAlert = true
            alertKind = .error
            alertHeadline = "会话执行出错"
            alertDetail = detail
            session.lastAlertFingerprint = "error:stop:\(Int(now.timeIntervalSince1970)):\(detail)"

        case "SessionEnd":
            clearActiveTool(&session)
            let reason = (JSONHelpers.unwrapString(payload["reason"]) ?? "").lowercased()
            session.terminationReason = reason.isEmpty ? nil : reason
            if reason == "clear" || reason == "logout" {
                session.status = .idle
                session.pendingAction = nil
            } else if session.status == .running {
                session.status = .completed
                session.pendingAction = nil
            }

        default:
            break
        }

        return HookApplyResult(
            session: session,
            emittedAlertKind: alertKind,
            alertHeadline: alertHeadline,
            alertDetail: alertDetail
        )
    }

    // MARK: - Gemini CLI Events

    private static func applyGeminiEvent(
        eventName: String,
        payload: [String: Any],
        session initialSession: SessionState,
        now: Date
    ) -> HookApplyResult {
        var session = initialSession
        var alertKind: AlertEventKind?
        var alertHeadline: String?
        var alertDetail: String?

        let toolName = JSONHelpers.unwrapString(payload["tool_name"]) ?? "tool"
        let toolId = JSONHelpers.unwrapString(payload["tool_use_id"]) ?? JSONHelpers.unwrapString(payload["call_id"])
        let toolInput = (payload["tool_input"] as? [String: Any])
            ?? (JSONHelpers.unwrapJSONObject(payload["tool_input"]) as? [String: Any])
            ?? [:]

        switch eventName {
        case "SessionStart":
            session.status = .running
            session.pendingAction = nil
            session.lastError = nil
            session.terminationReason = nil
            if SessionState.isGenericTitle(session.title), let ws = session.workspaceName {
                session.title = "\(ws) 新会话"
            }

        case "BeforeAgent":
            session.status = .running
            session.pendingAction = nil
            session.lastError = nil
            session.unreadAlert = false
            session.focus = nil
            session.thinkingSummary = nil
            clearActiveTool(&session)

        case "BeforeTool":
            if toolName.lowercased() == "ask_user" {
                let q = JSONHelpers.extractFirstQuestion(from: toolInput["questions"])
                    ?? JSONHelpers.unwrapString(toolInput["question"])
                    ?? "Gemini 等待你的回答"
                session.status = .waitingForInput
                session.activeToolName = toolName
                session.activeToolId = toolId
                session.activeToolSummary = "等待回答：\(q)"
                session.activeToolStartedAt = now
                session.activeToolLikelyNeedsApproval = true
                session.pendingAction = PendingAction(
                    kind: .question,
                    title: "Gemini 等待你回答",
                    detail: q,
                    toolName: toolName,
                    since: now
                )
                session.unreadAlert = true
                alertKind = .pendingAction
                alertHeadline = "待处理 · 等待你的回答"
                alertDetail = q
                session.lastAlertFingerprint = "pending:question:\(toolId ?? q)"
            } else {
                let (summary, likelyApproval) = JSONHelpers.summarizeToolCall(name: toolName, args: toolInput)
                session.status = .running
                session.activeToolName = toolName
                session.activeToolId = toolId
                session.activeToolSummary = summary
                session.activeToolStartedAt = now
                session.activeToolLikelyNeedsApproval = likelyApproval
                if session.pendingAction?.kind != .planReview {
                    session.pendingAction = nil
                }
            }

        case "AfterTool":
            clearActiveTool(&session)
            if toolName.lowercased() == "ask_user" || session.pendingAction?.kind == .toolApproval {
                session.pendingAction = nil
            }
            session.status = .running
            if let errorText = JSONHelpers.unwrapString(payload["error"]), !errorText.isEmpty {
                let cleaned = JSONHelpers.truncate(errorText, maxLength: 100)
                session.lastError = cleaned
                session.unreadAlert = true
                alertKind = .error
                alertHeadline = "工具执行异常 (\(toolName))"
                alertDetail = cleaned
                session.lastAlertFingerprint = "error:tool:\(toolId ?? toolName):\(cleaned)"
            }

        case "Notification":
            let message = JSONHelpers.unwrapString(payload["message"]) ?? "需要确认工具执行权限"
            let cleaned = JSONHelpers.truncate(message, maxLength: 100)
            session.status = .needsApproval
            session.pendingAction = PendingAction(
                kind: .toolApproval,
                title: "需要授权执行",
                detail: cleaned,
                toolName: toolName,
                since: now
            )
            session.unreadAlert = true
            alertKind = .pendingAction
            alertHeadline = "待审批 · Gemini CLI"
            alertDetail = cleaned
            session.lastAlertFingerprint = "pending:notif:\(Int(now.timeIntervalSince1970)):\(cleaned)"

        case "AfterAgent":
            clearActiveTool(&session)
            if let errorText = JSONHelpers.unwrapString(payload["error"]), !errorText.isEmpty {
                let detail = JSONHelpers.truncate(errorText, maxLength: 110)
                session.status = .error
                session.lastError = detail
                session.pendingAction = PendingAction(kind: .error, title: "执行出错", detail: detail, since: now)
                session.unreadAlert = true
                alertKind = .error
                alertHeadline = "会话执行出错"
                alertDetail = detail
                session.lastAlertFingerprint = "error:stop:\(Int(now.timeIntervalSince1970)):\(detail)"
            } else {
                session.status = .completed
                session.pendingAction = nil
                session.unreadAlert = true
                alertKind = .completed
                alertHeadline = "任务已完成"
                alertDetail = session.lastReplyPreview ?? session.focus ?? "Gemini CLI 回合已完成"
                session.lastAlertFingerprint = "completed:\(Int(now.timeIntervalSince1970))"
            }

        case "SessionEnd":
            clearActiveTool(&session)
            if session.status == .running {
                session.status = .completed
                session.pendingAction = nil
            }

        default:
            break
        }

        return HookApplyResult(
            session: session,
            emittedAlertKind: alertKind,
            alertHeadline: alertHeadline,
            alertDetail: alertDetail
        )
    }

    // MARK: - Codex CLI Events

    private static func applyCodexEvent(
        eventName: String,
        payload: [String: Any],
        session initialSession: SessionState,
        now: Date
    ) -> HookApplyResult {
        var session = initialSession
        clearActiveTool(&session)

        let turnId = JSONHelpers.unwrapString(payload["turn-id"])
            ?? JSONHelpers.unwrapString(payload["turn_id"])

        if let errorText = JSONHelpers.unwrapString(payload["error"]), !errorText.isEmpty {
            let detail = JSONHelpers.truncate(errorText, maxLength: 110)
            session.status = .error
            session.lastError = detail
            session.pendingAction = PendingAction(kind: .error, title: "执行出错", detail: detail, since: now)
            session.unreadAlert = true
            session.lastAlertFingerprint = "error:codex:\(turnId ?? "\(Int(now.timeIntervalSince1970))")"
            return HookApplyResult(
                session: session,
                emittedAlertKind: .error,
                alertHeadline: "会话执行出错",
                alertDetail: detail
            )
        }

        session.status = .completed
        session.pendingAction = nil
        session.lastError = nil
        session.unreadAlert = true
        let detail = session.lastReplyPreview ?? "Codex 回合已完成"
        session.lastAlertFingerprint = "completed:codex:\(turnId ?? "\(Int(now.timeIntervalSince1970))")"

        return HookApplyResult(
            session: session,
            emittedAlertKind: .completed,
            alertHeadline: "任务已完成",
            alertDetail: detail
        )
    }
}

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
        guard let conversationId = JSONHelpers.unwrapString(payload["conversationId"]),
              !conversationId.isEmpty else {
            return nil
        }

        let eventName = JSONHelpers.unwrapString(payload["hookEventName"]) ?? "Unknown"
        var session = existing ?? SessionState(id: conversationId, source: .hook, updatedAt: now)
        session.source = .hook
        session.updatedAt = now
        session.lastHookEvent = eventName

        // Common metadata enrichment
        if let workspacePaths = payload["workspacePaths"] as? [String],
           let firstPath = workspacePaths.first, !firstPath.isEmpty {
            session.workspacePath = firstPath
            session.workspaceName = JSONHelpers.workspaceDisplayName(from: firstPath)
        } else if let cwd = JSONHelpers.unwrapString(payload["cwd"]), !cwd.isEmpty,
                  session.workspacePath == nil {
            session.workspacePath = cwd
            session.workspaceName = JSONHelpers.workspaceDisplayName(from: cwd)
        }

        if let transcriptPath = JSONHelpers.unwrapString(payload["transcriptPath"]),
           !transcriptPath.isEmpty {
            session.transcriptPath = transcriptPath
        }

        if let model = JSONHelpers.friendlyModelName(JSONHelpers.unwrapString(payload["modelName"])) {
            session.modelName = model
        }

        if let rawName = JSONHelpers.unwrapString(payload["conversationTitle"])
            ?? JSONHelpers.unwrapString(payload["sessionName"])
            ?? JSONHelpers.unwrapString(payload["sessionTitle"])
            ?? JSONHelpers.unwrapString(payload["title"])
            ?? JSONHelpers.unwrapString(payload["summary"]) {
            let trimmed = JSONHelpers.truncate(rawName, maxLength: 56)
            if !trimmed.isEmpty && trimmed != "Antigravity 会话" {
                session.sessionName = trimmed
            }
        }

        if let lastInput = JSONHelpers.cleanUserPrompt(JSONHelpers.unwrapString(payload["lastUserInput"])),
           !lastInput.isEmpty {
            session.currentCommand = lastInput
            if session.title == "Antigravity 会话" || session.title.isEmpty || session.title.hasSuffix("新会话") {
                session.title = lastInput
            }
        }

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
                // Fresh user turn started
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
                // Never immediately flag as needsApproval on PreToolUse — auto-approved commands execute immediately.
                // Let the wait-threshold logic decide if it is genuinely stalled waiting for user approval.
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
                session.activeToolName = nil
                session.activeToolId = nil
                session.activeToolSummary = nil
                session.activeToolStartedAt = nil
                session.activeToolLikelyNeedsApproval = false
                session.activeToolExpectedRunSeconds = nil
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
            session.activeToolName = nil
            session.activeToolId = nil
            session.activeToolSummary = nil
            session.activeToolStartedAt = nil
            session.activeToolLikelyNeedsApproval = false
            session.activeToolExpectedRunSeconds = nil

        case "Stop":
            let reason = JSONHelpers.unwrapString(payload["terminationReason"]) ?? "NO_TOOL_CALL"
            let errorText = JSONHelpers.unwrapString(payload["error"])
            session.terminationReason = reason
            session.activeToolName = nil
            session.activeToolId = nil
            session.activeToolSummary = nil
            session.activeToolStartedAt = nil
            session.activeToolLikelyNeedsApproval = false
            session.activeToolExpectedRunSeconds = nil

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
                // Normal completion (NO_TOOL_CALL, TERMINAL_STEP_TYPE, etc.)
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
}

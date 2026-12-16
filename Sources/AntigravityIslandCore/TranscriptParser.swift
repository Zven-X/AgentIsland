import Foundation

/// Passive read-only parser for Antigravity `transcript.jsonl` files.
/// Provides fallback session discovery, title/reply enrichment, and zero-hook monitoring.
public enum TranscriptParser {
    public struct ParseOptions: Sendable {
        /// Consider a session "actively running" if modified within this window and last step looks in-flight.
        public var recentActivityWindow: TimeInterval
        /// Threshold after which a permission-gated or stalled tool call triggers an alert.
        public var approvalWaitSeconds: TimeInterval
        /// Whether normal (non-permission) long-running tools should trigger a stalled alert.
        public var notifyStalledTools: Bool

        public init(
            recentActivityWindow: TimeInterval = 45,
            approvalWaitSeconds: TimeInterval = 8,
            notifyStalledTools: Bool = false
        ) {
            self.recentActivityWindow = recentActivityWindow
            self.approvalWaitSeconds = approvalWaitSeconds
            self.notifyStalledTools = notifyStalledTools
        }
    }

    public static func parse(
        transcriptURL: URL,
        conversationId: String,
        options: ParseOptions = ParseOptions(),
        now: Date = Date()
    ) -> SessionState? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: transcriptURL.path),
              let modifiedDate = attrs[.modificationDate] as? Date,
              let data = try? Data(contentsOf: transcriptURL),
              !data.isEmpty else {
            return nil
        }

        return parse(
            data: data,
            conversationId: conversationId,
            transcriptPath: transcriptURL.path,
            fileModifiedAt: modifiedDate,
            options: options,
            now: now
        )
    }

    public static func parse(
        data: Data,
        conversationId: String,
        transcriptPath: String,
        fileModifiedAt: Date,
        options: ParseOptions = ParseOptions(),
        now: Date = Date()
    ) -> SessionState? {
        guard !data.isEmpty else { return nil }
        let content = String(decoding: data, as: UTF8.self)

        var session = SessionState(
            id: conversationId,
            title: "Antigravity 会话",
            status: .idle,
            transcriptPath: transcriptPath,
            source: .transcript,
            updatedAt: fileModifiedAt
        )

        var lastStepDate: Date = fileModifiedAt
        var pendingToolCallsCount = 0
        var lastToolCalls: [(name: String, args: [String: Any])] = []
        var lastStepType: String?
        var lastPlannerHasContent = false
        var lastPlannerHadToolCalls = false
        var hasRunningGenericStep = false
        var lastUserInputStepIndex: Int = -1
        var sawAnyEntry = false

        for lineSub in content.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = String(lineSub).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            sawAnyEntry = true

            let stepType = JSONHelpers.unwrapString(obj["type"]) ?? ""
            let stepIndex = (obj["step_index"] as? NSNumber)?.intValue ?? 0
            let stepStatus = JSONHelpers.unwrapString(obj["status"]) ?? "DONE"
            if let created = JSONHelpers.parseISO8601(JSONHelpers.unwrapString(obj["created_at"])) {
                lastStepDate = created
            }
            lastStepType = stepType

            if stepType == "USER_INPUT" {
                lastUserInputStepIndex = stepIndex
                pendingToolCallsCount = 0
                lastToolCalls = []
                hasRunningGenericStep = false
                session.pendingAction = nil
                session.lastError = nil
                session.focus = nil
                session.thinkingSummary = nil
                if let rawContent = JSONHelpers.unwrapString(obj["content"]),
                   let cleaned = JSONHelpers.cleanUserPrompt(rawContent) {
                    session.currentCommand = cleaned
                    if session.title == "Antigravity 会话" {
                        session.title = cleaned
                    }
                }
            } else if stepType == "PLANNER_RESPONSE" {
                if let model = JSONHelpers.friendlyModelName(JSONHelpers.unwrapString(obj["model"])) {
                    session.modelName = model
                }
                if let thinking = JSONHelpers.unwrapString(obj["thinking"]) {
                    let trimmed = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        session.thinkingSummary = JSONHelpers.truncate(trimmed, maxLength: 90)
                    }
                }
                if let reply = JSONHelpers.unwrapString(obj["content"]), !reply.isEmpty {
                    session.lastReplyPreview = JSONHelpers.truncate(reply, maxLength: 100)
                    lastPlannerHasContent = true
                } else {
                    lastPlannerHasContent = false
                }

                if let toolCalls = obj["tool_calls"] as? [[String: Any]], !toolCalls.isEmpty {
                    lastPlannerHadToolCalls = true
                    hasRunningGenericStep = false
                    pendingToolCallsCount = toolCalls.count
                    lastToolCalls = []

                    for tc in toolCalls {
                        let name = JSONHelpers.unwrapString(tc["name"]) ?? ""
                        let args = tc["args"] as? [String: Any] ?? [:]
                        lastToolCalls.append((name: name, args: args))
                        let lower = name.lowercased()

                        if lower == "update_focus", let focus = JSONHelpers.unwrapString(args["focus"]), !focus.isEmpty {
                            session.focus = focus
                        } else if lower == "update_steps", let steps = JSONHelpers.parseSteps(from: args["steps"]) {
                            session.steps = steps
                        } else if lower == "write_file" || lower == "edit_file" {
                            if let path = JSONHelpers.unwrapString(args["Path"]), session.workspacePath == nil {
                                let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
                                if !dir.contains("/.gemini/") {
                                    session.workspacePath = dir
                                    session.workspaceName = JSONHelpers.workspaceDisplayName(from: dir)
                                }
                            }
                            if let feedback = JSONHelpers.extractArtifactRequestFeedback(from: args) {
                                session.pendingAction = PendingAction(
                                    kind: .planReview,
                                    title: "方案待你确认",
                                    detail: feedback,
                                    toolName: name,
                                    since: lastStepDate
                                )
                            }
                        } else if lower == "read_file", let path = JSONHelpers.unwrapString(args["Path"]),
                                  session.workspacePath == nil, !path.contains("/.gemini/") {
                            let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
                            session.workspacePath = dir
                            session.workspaceName = JSONHelpers.workspaceDisplayName(from: dir)
                        }
                    }
                } else {
                    lastPlannerHadToolCalls = false
                    pendingToolCallsCount = 0
                    lastToolCalls = []
                    if stepStatus != "DONE" {
                        session.status = .running
                    }
                }
            } else if stepType == "GENERIC" {
                if stepStatus == "RUNNING" {
                    hasRunningGenericStep = true
                }
                if pendingToolCallsCount > 0 {
                    pendingToolCallsCount -= 1
                }
                if pendingToolCallsCount == 0 {
                    // Tool batch completed; clear ask_question if it was active
                    if session.pendingAction?.kind == .question || session.pendingAction?.kind == .toolApproval {
                        session.pendingAction = nil
                    }
                }
            } else if stepType.contains("ERROR") {
                if let err = JSONHelpers.unwrapString(obj["content"]), !err.isEmpty {
                    session.lastError = JSONHelpers.truncate(err, maxLength: 100)
                }
            }
        }

        guard sawAnyEntry else { return nil }
        session.updatedAt = max(fileModifiedAt, lastStepDate)
        let age = now.timeIntervalSince(session.updatedAt)
        // Use fileModifiedAt (when the tool call was actually flushed), NOT PLANNER_RESPONSE.created_at (when LLM started thinking)
        let idleSinceWrite = max(0, now.timeIntervalSince(fileModifiedAt))

        // Infer final status from transcript tail
        if let askCall = lastToolCalls.first(where: { $0.name.lowercased() == "ask_question" }),
           pendingToolCallsCount > 0 {
            let q = JSONHelpers.extractFirstQuestion(from: askCall.args["questions"]) ?? "Agent 正在等你回答"
            session.status = .waitingForInput
            session.activeToolName = askCall.name
            session.activeToolSummary = "等待回答：\(q)"
            session.activeToolStartedAt = fileModifiedAt
            session.pendingAction = PendingAction(
                kind: .question,
                title: "Agent 等待你回答",
                detail: q,
                toolName: askCall.name,
                since: fileModifiedAt
            )
        } else if hasRunningGenericStep && age <= 300 {
            // A background command/task is actively running — never misclassify as waiting for approval
            session.status = .running
            session.pendingAction = nil
        } else if pendingToolCallsCount > 0,
                  let activeCall = lastToolCalls.last(where: {
                      let l = $0.name.lowercased()
                      return l != "update_focus" && l != "update_steps"
                  }) ?? lastToolCalls.last {
            let (summary, likelyApproval) = JSONHelpers.summarizeToolCall(name: activeCall.name, args: activeCall.args)
            session.activeToolName = activeCall.name
            session.activeToolSummary = summary
            session.activeToolStartedAt = fileModifiedAt
            session.activeToolLikelyNeedsApproval = likelyApproval
            session.activeToolExpectedRunSeconds = JSONHelpers.expectedRunSeconds(name: activeCall.name, args: activeCall.args)

            let requiredApprovalWait = session.effectiveApprovalWaitSeconds(baseThreshold: options.approvalWaitSeconds)
            let shouldAlertApproval = likelyApproval
                && idleSinceWrite >= requiredApprovalWait
                && age < 600
            let shouldAlertStalled = options.notifyStalledTools
                && !likelyApproval
                && idleSinceWrite >= max(requiredApprovalWait, 15)
                && age < 600

            if shouldAlertApproval {
                session.status = .needsApproval
                session.pendingAction = PendingAction(
                    kind: .toolApproval,
                    title: "需要授权执行",
                    detail: summary,
                    toolName: activeCall.name,
                    since: fileModifiedAt
                )
            } else if shouldAlertStalled {
                session.status = .needsApproval
                session.pendingAction = PendingAction(
                    kind: .toolApproval,
                    title: "工具执行耗时较长",
                    detail: summary,
                    toolName: activeCall.name,
                    since: fileModifiedAt
                )
            } else if age <= options.recentActivityWindow {
                session.status = .running
            } else {
                session.status = .idle
            }
        } else if lastStepType == "PLANNER_RESPONSE" && lastPlannerHasContent && !lastPlannerHadToolCalls {
            if session.pendingAction?.kind == .planReview {
                session.status = .waitingForInput
            } else {
                session.status = .completed
            }
        } else if lastStepType == "USER_INPUT" || (lastStepType == "GENERIC" && age <= options.recentActivityWindow) {
            if age <= options.recentActivityWindow {
                session.status = .running
            } else if lastUserInputStepIndex >= 0 && session.pendingAction?.kind == .planReview {
                session.status = .waitingForInput
            } else {
                session.status = .idle
            }
        } else if age <= options.recentActivityWindow {
            session.status = .running
        } else {
            session.status = session.lastReplyPreview != nil ? .completed : .idle
        }

        return session
    }
}

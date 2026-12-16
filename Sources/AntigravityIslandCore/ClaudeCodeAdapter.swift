import Foundation

public struct ClaudeCodeAdapter: AgentTranscriptAdapter, Sendable {
    public let kind: AgentKind = .claudeCode
    public let rootDirectory: URL

    public init(rootDirectory: URL = SharedPaths.claudeProjectsDirectory) {
        self.rootDirectory = rootDirectory
    }

    public func discoverFiles(now: Date, maxAge: TimeInterval) -> [AgentDiscoveredFile] {
        discoverFiles(in: rootDirectory, now: now, maxAge: maxAge)
    }

    public func discoverFiles(in rootDir: URL, now: Date, maxAge: TimeInterval) -> [AgentDiscoveredFile] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootDir.path),
              let entries = try? fm.contentsOfDirectory(
                  at: rootDir,
                  includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var discovered: [AgentDiscoveredFile] = []

        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true {
                guard let children = try? fm.contentsOfDirectory(
                    at: entry,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                ) else {
                    continue
                }
                for fileURL in children {
                    if let file = makeDiscoveredFileIfValid(url: fileURL, fm: fm, now: now, maxAge: maxAge) {
                        discovered.append(file)
                    }
                }
            } else if let file = makeDiscoveredFileIfValid(url: entry, fm: fm, now: now, maxAge: maxAge) {
                discovered.append(file)
            }
        }

        return discovered
    }

    private func makeDiscoveredFileIfValid(
        url: URL,
        fm: FileManager,
        now: Date,
        maxAge: TimeInterval
    ) -> AgentDiscoveredFile? {
        guard url.pathExtension.lowercased() == "jsonl" else { return nil }
        let fileName = url.lastPathComponent
        // Skip sidechain helper transcripts (agent-*.jsonl)
        guard !fileName.hasPrefix("agent-") else { return nil }
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let mtime = attrs[.modificationDate] as? Date,
              now.timeIntervalSince(mtime) <= maxAge else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let rawId = url.deletingPathExtension().lastPathComponent
        let canonicalId = AgentKind.claudeCode.canonicalSessionId(rawId: rawId)
        return AgentDiscoveredFile(
            url: url,
            sessionId: canonicalId,
            modifiedAt: mtime,
            size: size
        )
    }

    public func parse(
        data: Data,
        sessionId: String,
        sourcePath: String,
        fileModifiedAt: Date,
        options: TranscriptParser.ParseOptions,
        now: Date
    ) -> SessionState? {
        guard !data.isEmpty else { return nil }
        let content = String(decoding: data, as: UTF8.self)

        struct PendingToolUse {
            let id: String
            let name: String
            let input: [String: Any]
            let timestamp: Date
        }

        struct MessageUsage {
            var input: Int
            var output: Int
            var cached: Int
        }

        var resolvedRawId = sessionId
        var session = SessionState(
            id: sessionId.isEmpty ? "" : AgentKind.claudeCode.canonicalSessionId(rawId: sessionId),
            title: AgentKind.claudeCode.defaultSessionTitle,
            status: .idle,
            transcriptPath: sourcePath,
            source: .transcript,
            updatedAt: fileModifiedAt,
            agentKind: .claudeCode
        )

        var sawValidEntry = false
        var firstTimestamp: Date?
        var lastTimestamp: Date?
        var pendingTools: [PendingToolUse] = []
        var usageByMessageId: [String: MessageUsage] = [:]
        var lastStopReason: String?
        var hasAssistantText = false

        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
        for (lineIdx, lineSub) in lines.enumerated() {
            guard let lineData = String(lineSub).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            // Skip sidechain records so subagents never overwrite main session state
            if JSONHelpers.unwrapBool(obj["isSidechain"]) == true {
                continue
            }

            sawValidEntry = true

            if resolvedRawId.isEmpty,
               let sid = JSONHelpers.unwrapString(obj["sessionId"]), !sid.isEmpty {
                resolvedRawId = sid
                session.id = AgentKind.claudeCode.canonicalSessionId(rawId: sid)
            }

            if let cwd = JSONHelpers.unwrapString(obj["cwd"]), !cwd.isEmpty {
                session.workspacePath = cwd
                session.workspaceName = JSONHelpers.workspaceDisplayName(from: cwd)
            }

            let recordDate = JSONHelpers.parseISO8601(JSONHelpers.unwrapString(obj["timestamp"]))
            if let recordDate {
                if firstTimestamp == nil {
                    firstTimestamp = recordDate
                }
                lastTimestamp = recordDate
            }

            let recordType = (JSONHelpers.unwrapString(obj["type"]) ?? "").lowercased()

            if recordType == "summary" {
                if let summary = JSONHelpers.unwrapString(obj["summary"]) {
                    let trimmed = JSONHelpers.truncate(summary, maxLength: 56)
                    if !trimmed.isEmpty {
                        session.sessionName = trimmed
                    }
                }
                continue
            }

            if recordType == "user" {
                let isMeta = JSONHelpers.unwrapBool(obj["isMeta"]) == true
                guard let message = obj["message"] as? [String: Any] else { continue }

                if let strContent = JSONHelpers.unwrapString(message["content"]) {
                    if !isMeta {
                        let stripped = JSONHelpers.stripControlContextTags(strContent)
                        if let cleaned = JSONHelpers.cleanUserPrompt(stripped), !cleaned.isEmpty {
                            session.currentCommand = cleaned
                            if SessionState.isGenericTitle(session.title) {
                                session.title = cleaned
                            }
                            session.pendingAction = nil
                            session.lastError = nil
                            session.focus = nil
                            session.thinkingSummary = nil
                            pendingTools.removeAll()
                            hasAssistantText = false
                            lastStopReason = nil
                        }
                    }
                } else if let blocks = message["content"] as? [[String: Any]] {
                    var sawToolResult = false
                    var textParts: [String] = []

                    for block in blocks {
                        let blockType = (JSONHelpers.unwrapString(block["type"]) ?? "").lowercased()
                        if blockType == "tool_result" {
                            sawToolResult = true
                            let toolUseId = JSONHelpers.unwrapString(block["tool_use_id"])
                            if let toolUseId,
                               let idx = pendingTools.firstIndex(where: { $0.id == toolUseId }) {
                                pendingTools.remove(at: idx)
                            } else if !pendingTools.isEmpty {
                                pendingTools.removeFirst()
                            }

                            if JSONHelpers.unwrapBool(block["is_error"]) == true {
                                let errText = extractTextFromToolResultContent(block["content"])
                                if let errText, !errText.isEmpty {
                                    session.lastError = JSONHelpers.truncate(errText, maxLength: 100)
                                }
                            }
                        } else if blockType == "text" {
                            if let rawText = JSONHelpers.unwrapString(block["text"]) {
                                let stripped = JSONHelpers.stripControlContextTags(rawText)
                                if !stripped.isEmpty {
                                    textParts.append(stripped)
                                }
                            }
                        }
                    }

                    if sawToolResult && pendingTools.isEmpty {
                        session.activeToolName = nil
                        session.activeToolId = nil
                        session.activeToolSummary = nil
                        session.activeToolStartedAt = nil
                        session.activeToolLikelyNeedsApproval = false
                        session.activeToolExpectedRunSeconds = nil
                        if session.pendingAction?.kind == .question || session.pendingAction?.kind == .toolApproval {
                            session.pendingAction = nil
                        }
                    }

                    // Do NOT overwrite currentCommand on tool_result-only user records
                    if !sawToolResult && !isMeta && !textParts.isEmpty {
                        let joined = textParts.joined(separator: " ")
                        if let cleaned = JSONHelpers.cleanUserPrompt(joined), !cleaned.isEmpty {
                            session.currentCommand = cleaned
                            if SessionState.isGenericTitle(session.title) {
                                session.title = cleaned
                            }
                            session.pendingAction = nil
                            session.lastError = nil
                            session.focus = nil
                            session.thinkingSummary = nil
                            pendingTools.removeAll()
                            hasAssistantText = false
                            lastStopReason = nil
                        }
                    }
                }
            } else if recordType == "assistant" {
                guard let message = obj["message"] as? [String: Any] else { continue }

                if let model = JSONHelpers.friendlyModelName(JSONHelpers.unwrapString(message["model"])) {
                    session.modelName = model
                }
                if let stopReason = JSONHelpers.unwrapString(message["stop_reason"]) {
                    lastStopReason = stopReason
                }

                if let usage = message["usage"] as? [String: Any] {
                    let msgKey = JSONHelpers.unwrapString(message["id"])
                        ?? JSONHelpers.unwrapString(obj["requestId"])
                        ?? "line-\(lineIdx)"
                    let inp = JSONHelpers.unwrapInt(usage["input_tokens"]) ?? 0
                    let out = JSONHelpers.unwrapInt(usage["output_tokens"]) ?? 0
                    let cacheRead = JSONHelpers.unwrapInt(usage["cache_read_input_tokens"]) ?? 0
                    let cacheCreate = JSONHelpers.unwrapInt(usage["cache_creation_input_tokens"]) ?? 0
                    usageByMessageId[msgKey] = MessageUsage(
                        input: inp,
                        output: out,
                        cached: cacheRead + cacheCreate
                    )
                }

                if let strContent = JSONHelpers.unwrapString(message["content"]), !strContent.isEmpty {
                    session.lastReplyPreview = JSONHelpers.truncate(strContent, maxLength: 100)
                    hasAssistantText = true
                } else if let blocks = message["content"] as? [[String: Any]] {
                    for block in blocks {
                        let blockType = (JSONHelpers.unwrapString(block["type"]) ?? "").lowercased()
                        switch blockType {
                        case "thinking":
                            if let thinking = JSONHelpers.unwrapString(block["thinking"]) {
                                let trimmed = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty {
                                    session.thinkingSummary = JSONHelpers.truncate(trimmed, maxLength: 90)
                                }
                            }
                        case "text":
                            if let text = JSONHelpers.unwrapString(block["text"]) {
                                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty {
                                    session.lastReplyPreview = JSONHelpers.truncate(trimmed, maxLength: 100)
                                    hasAssistantText = true
                                }
                            }
                        case "tool_use":
                            let toolId = JSONHelpers.unwrapString(block["id"]) ?? "tool-\(lineIdx)"
                            let toolName = JSONHelpers.unwrapString(block["name"]) ?? "tool"
                            let inputDict = (block["input"] as? [String: Any])
                                ?? (JSONHelpers.unwrapJSONObject(block["input"]) as? [String: Any])
                                ?? [:]

                            if toolName.lowercased() == "todowrite",
                               let todos = JSONHelpers.parseTodoSteps(from: inputDict["todos"]) {
                                session.steps = todos
                            }

                            pendingTools.append(PendingToolUse(
                                id: toolId,
                                name: toolName,
                                input: inputDict,
                                timestamp: recordDate ?? fileModifiedAt
                            ))
                            hasAssistantText = false
                        default:
                            break
                        }
                    }
                }
            }
        }

        guard sawValidEntry else { return nil }
        if session.id.isEmpty {
            return nil
        }

        session.startedAt = firstTimestamp
        session.updatedAt = max(fileModifiedAt, lastTimestamp ?? fileModifiedAt)

        if !usageByMessageId.isEmpty {
            var totalIn = 0
            var totalOut = 0
            var totalCached = 0
            for u in usageByMessageId.values {
                totalIn += u.input
                totalOut += u.output
                totalCached += u.cached
            }
            session.tokenUsage = TokenUsage(
                inputTokens: totalIn,
                outputTokens: totalOut,
                cachedTokens: totalCached,
                totalTokens: totalIn + totalOut + totalCached
            )
        }

        let age = now.timeIntervalSince(session.updatedAt)
        let idleSinceWrite = max(0, now.timeIntervalSince(fileModifiedAt))

        if let askCall = pendingTools.first(where: { $0.name.lowercased() == "askuserquestion" }) {
            let q = JSONHelpers.extractFirstQuestion(from: askCall.input["questions"]) ?? "Claude Code 等待你的回答"
            session.status = .waitingForInput
            session.activeToolName = askCall.name
            session.activeToolId = askCall.id
            session.activeToolSummary = "等待回答：\(q)"
            session.activeToolStartedAt = askCall.timestamp
            session.activeToolLikelyNeedsApproval = true
            session.pendingAction = PendingAction(
                kind: .question,
                title: "Claude 等待你回答",
                detail: q,
                toolName: askCall.name,
                since: askCall.timestamp
            )
        } else if let planCall = pendingTools.first(where: { $0.name.lowercased() == "exitplanmode" }) {
            session.status = .waitingForInput
            session.activeToolName = planCall.name
            session.activeToolId = planCall.id
            session.activeToolSummary = "方案待你确认"
            session.activeToolStartedAt = planCall.timestamp
            session.pendingAction = PendingAction(
                kind: .planReview,
                title: "方案待你确认",
                detail: session.lastReplyPreview ?? "Claude Code 请求退出计划模式并确认方案",
                toolName: planCall.name,
                since: planCall.timestamp
            )
        } else if let activeCall = pendingTools.last {
            let (summary, likelyApproval) = JSONHelpers.summarizeToolCall(name: activeCall.name, args: activeCall.input)
            session.activeToolName = activeCall.name
            session.activeToolId = activeCall.id
            session.activeToolSummary = summary
            session.activeToolStartedAt = activeCall.timestamp
            session.activeToolLikelyNeedsApproval = likelyApproval

            let requiredWait = max(options.approvalWaitSeconds, 15)
            if options.notifyStalledTools && idleSinceWrite >= requiredWait && age < 600 {
                session.status = .needsApproval
                session.pendingAction = PendingAction(
                    kind: .toolApproval,
                    title: "工具执行耗时较长",
                    detail: summary,
                    toolName: activeCall.name,
                    since: activeCall.timestamp
                )
            } else if age <= options.recentActivityWindow {
                session.status = .running
            } else {
                session.status = .idle
            }
        } else if lastStopReason == "end_turn" || (hasAssistantText && lastStopReason != "tool_use") {
            session.status = .completed
        } else if age <= options.recentActivityWindow {
            session.status = .running
        } else {
            session.status = session.lastReplyPreview != nil ? .completed : .idle
        }

        return session
    }

    private func extractTextFromToolResultContent(_ raw: Any?) -> String? {
        if let str = JSONHelpers.unwrapString(raw) {
            return str
        }
        if let blocks = raw as? [[String: Any]] {
            let texts = blocks.compactMap { JSONHelpers.unwrapString($0["text"]) }
            if !texts.isEmpty {
                return texts.joined(separator: " ")
            }
        }
        return nil
    }
}

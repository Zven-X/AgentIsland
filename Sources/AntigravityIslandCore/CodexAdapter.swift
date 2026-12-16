import Foundation

public struct CodexAdapter: AgentTranscriptAdapter, Sendable {
    public let kind: AgentKind = .codex
    public let rootDirectory: URL
    public let archivedDirectory: URL?

    public init(
        rootDirectory: URL = SharedPaths.codexSessionsDirectory,
        archivedDirectory: URL? = SharedPaths.codexArchivedSessionsDirectory
    ) {
        self.rootDirectory = rootDirectory
        self.archivedDirectory = archivedDirectory
    }

    public func discoverFiles(now: Date, maxAge: TimeInterval) -> [AgentDiscoveredFile] {
        discoverFiles(in: rootDirectory, archivedDir: archivedDirectory, now: now, maxAge: maxAge)
    }

    public func discoverFiles(
        in rootDir: URL,
        archivedDir: URL? = nil,
        now: Date,
        maxAge: TimeInterval
    ) -> [AgentDiscoveredFile] {
        let fm = FileManager.default
        var discovered: [AgentDiscoveredFile] = []

        if fm.fileExists(atPath: rootDir.path) {
            discovered.append(contentsOf: scanSessionsRoot(rootDir, fm: fm, now: now, maxAge: maxAge))
        }

        if let archivedDir, fm.fileExists(atPath: archivedDir.path),
           let archivedFiles = try? fm.contentsOfDirectory(
               at: archivedDir,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            for fileURL in archivedFiles where fileURL.pathExtension.lowercased() == "jsonl" {
                if let item = makeDiscoveredFileIfValid(url: fileURL, fm: fm, now: now, maxAge: maxAge) {
                    discovered.append(item)
                }
            }
        }

        return discovered
    }

    private func scanSessionsRoot(
        _ rootDir: URL,
        fm: FileManager,
        now: Date,
        maxAge: TimeInterval
    ) -> [AgentDiscoveredFile] {
        guard let yearEntries = try? fm.contentsOfDirectory(
            at: rootDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        // 1-day safety pad handles local vs UTC midnight differences cleanly
        let minDayStart = calendar.startOfDay(for: now.addingTimeInterval(-maxAge - 86_400))
        let maxDayEnd = now.addingTimeInterval(86_400)

        var discovered: [AgentDiscoveredFile] = []

        for yearEntry in yearEntries {
            let yearIsDir = (try? yearEntry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !yearIsDir {
                if yearEntry.pathExtension.lowercased() == "jsonl",
                   let item = makeDiscoveredFileIfValid(url: yearEntry, fm: fm, now: now, maxAge: maxAge) {
                    discovered.append(item)
                }
                continue
            }

            guard let year = Int(yearEntry.lastPathComponent), year >= 2020, year <= 2100,
                  let monthEntries = try? fm.contentsOfDirectory(
                      at: yearEntry,
                      includingPropertiesForKeys: [.isDirectoryKey],
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for monthEntry in monthEntries {
                guard let month = Int(monthEntry.lastPathComponent), (1...12).contains(month),
                      let dayEntries = try? fm.contentsOfDirectory(
                          at: monthEntry,
                          includingPropertiesForKeys: [.isDirectoryKey],
                          options: [.skipsHiddenFiles]
                      ) else {
                    continue
                }

                for dayEntry in dayEntries {
                    guard let day = Int(dayEntry.lastPathComponent), (1...31).contains(day) else {
                        continue
                    }
                    var comps = DateComponents()
                    comps.year = year
                    comps.month = month
                    comps.day = day
                    if let folderDate = calendar.date(from: comps) {
                        let folderEnd = folderDate.addingTimeInterval(86_400)
                        if folderEnd < minDayStart || folderDate > maxDayEnd {
                            continue
                        }
                    }

                    guard let files = try? fm.contentsOfDirectory(
                        at: dayEntry,
                        includingPropertiesForKeys: nil,
                        options: [.skipsHiddenFiles]
                    ) else {
                        continue
                    }

                    for fileURL in files where fileURL.pathExtension.lowercased() == "jsonl" {
                        if let item = makeDiscoveredFileIfValid(url: fileURL, fm: fm, now: now, maxAge: maxAge) {
                            discovered.append(item)
                        }
                    }
                }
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
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let mtime = attrs[.modificationDate] as? Date,
              now.timeIntervalSince(mtime) <= maxAge else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let rawId = peekSessionId(at: url) ?? extractIdFromFilename(url)
        let canonicalId = AgentKind.codex.canonicalSessionId(rawId: rawId)
        return AgentDiscoveredFile(
            url: url,
            sessionId: canonicalId,
            modifiedAt: mtime,
            size: size
        )
    }

    private func peekSessionId(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4096), !head.isEmpty else {
            return nil
        }
        let str = String(decoding: head, as: UTF8.self)
        guard let firstLine = str.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first,
              let lineData = String(firstLine).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
              JSONHelpers.unwrapString(obj["type"]) == "session_meta",
              let payload = obj["payload"] as? [String: Any],
              let id = JSONHelpers.unwrapString(payload["id"]),
              !id.isEmpty else {
            return nil
        }
        return id
    }

    private func extractIdFromFilename(_ url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        // Codex filenames typically look like rollout-2026-03-01T12-00-00-<uuid>
        if stem.count > 37 {
            let suffix = String(stem.suffix(36))
            if UUID(uuidString: suffix) != nil {
                return suffix
            }
        }
        return stem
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

        struct PendingCall {
            let callId: String
            let name: String
            let args: [String: Any]
            let timestamp: Date
        }

        var resolvedId = sessionId.isEmpty ? "" : AgentKind.codex.canonicalSessionId(rawId: sessionId)
        var session = SessionState(
            id: resolvedId,
            title: AgentKind.codex.defaultSessionTitle,
            status: .idle,
            transcriptPath: sourcePath,
            source: .transcript,
            updatedAt: fileModifiedAt,
            agentKind: .codex
        )

        var sawValidEntry = false
        var firstTimestamp: Date?
        var lastTimestamp: Date?
        var pendingCalls: [PendingCall] = []
        var hasAgentReply = false
        var turnAborted = false

        let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
        for (lineIdx, lineSub) in lines.enumerated() {
            guard let lineData = String(lineSub).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            sawValidEntry = true

            let recordDate = JSONHelpers.parseISO8601(JSONHelpers.unwrapString(obj["timestamp"]))
            if let recordDate {
                if firstTimestamp == nil {
                    firstTimestamp = recordDate
                }
                lastTimestamp = recordDate
            }

            let topType = (JSONHelpers.unwrapString(obj["type"]) ?? "").lowercased()
            let payload = obj["payload"] as? [String: Any] ?? [:]

            switch topType {
            case "session_meta":
                if resolvedId.isEmpty,
                   let metaId = JSONHelpers.unwrapString(payload["id"]), !metaId.isEmpty {
                    resolvedId = AgentKind.codex.canonicalSessionId(rawId: metaId)
                    session.id = resolvedId
                }
                if let cwd = JSONHelpers.unwrapString(payload["cwd"]), !cwd.isEmpty {
                    session.workspacePath = cwd
                    session.workspaceName = JSONHelpers.workspaceDisplayName(from: cwd)
                }

            case "turn_context":
                if let model = JSONHelpers.friendlyModelName(JSONHelpers.unwrapString(payload["model"])) {
                    session.modelName = model
                }
                if session.workspacePath == nil,
                   let cwd = JSONHelpers.unwrapString(payload["cwd"]), !cwd.isEmpty {
                    session.workspacePath = cwd
                    session.workspaceName = JSONHelpers.workspaceDisplayName(from: cwd)
                }

            case "response_item":
                let itemType = (JSONHelpers.unwrapString(payload["type"]) ?? "").lowercased()
                switch itemType {
                case "function_call", "custom_tool_call", "local_shell_call":
                    let name = JSONHelpers.unwrapString(payload["name"])
                        ?? (itemType == "local_shell_call" ? "shell" : "tool")
                    let callId = JSONHelpers.unwrapString(payload["call_id"])
                        ?? JSONHelpers.unwrapString(payload["id"])
                        ?? "call-\(lineIdx)"
                    let rawArgs = payload["arguments"] ?? payload["input"] ?? payload["action"]
                    let args = (rawArgs as? [String: Any])
                        ?? (JSONHelpers.unwrapJSONObject(rawArgs) as? [String: Any])
                        ?? [:]
                    pendingCalls.append(PendingCall(
                        callId: callId,
                        name: name,
                        args: args,
                        timestamp: recordDate ?? fileModifiedAt
                    ))
                    hasAgentReply = false
                    turnAborted = false

                case "function_call_output", "custom_tool_call_output":
                    let callId = JSONHelpers.unwrapString(payload["call_id"])
                    if let callId,
                       let idx = pendingCalls.firstIndex(where: { $0.callId == callId }) {
                        pendingCalls.remove(at: idx)
                    } else if !pendingCalls.isEmpty {
                        pendingCalls.removeFirst()
                    }
                    if pendingCalls.isEmpty {
                        session.activeToolName = nil
                        session.activeToolId = nil
                        session.activeToolSummary = nil
                        session.activeToolStartedAt = nil
                    }

                case "reasoning":
                    if let summaryItems = payload["summary"] as? [[String: Any]] {
                        let texts = summaryItems.compactMap { JSONHelpers.unwrapString($0["text"]) }
                        if let lastText = texts.last, !lastText.isEmpty {
                            session.thinkingSummary = JSONHelpers.truncate(lastText, maxLength: 90)
                        }
                    }

                case "message":
                    let role = (JSONHelpers.unwrapString(payload["role"]) ?? "").lowercased()
                    let text = extractMessageText(from: payload["content"])
                    if role == "user", let text, !text.isEmpty {
                        let stripped = JSONHelpers.stripControlContextTags(text)
                        if let cleaned = JSONHelpers.cleanUserPrompt(stripped), !cleaned.isEmpty,
                           session.currentCommand == nil {
                            session.currentCommand = cleaned
                            if SessionState.isGenericTitle(session.title) {
                                session.title = cleaned
                            }
                        }
                    } else if role == "assistant", let text, !text.isEmpty {
                        session.lastReplyPreview = JSONHelpers.truncate(text, maxLength: 100)
                        hasAgentReply = true
                        turnAborted = false
                    }

                default:
                    break
                }

            case "event_msg":
                let eventType = (JSONHelpers.unwrapString(payload["type"]) ?? "").lowercased()
                switch eventType {
                case "user_message":
                    if let msg = JSONHelpers.unwrapString(payload["message"]) {
                        let stripped = JSONHelpers.stripControlContextTags(msg)
                        if let cleaned = JSONHelpers.cleanUserPrompt(stripped), !cleaned.isEmpty {
                            session.currentCommand = cleaned
                            if SessionState.isGenericTitle(session.title) {
                                session.title = cleaned
                            }
                            session.pendingAction = nil
                            session.lastError = nil
                            session.thinkingSummary = nil
                            pendingCalls.removeAll()
                            hasAgentReply = false
                            turnAborted = false
                        }
                    }

                case "agent_message":
                    if let msg = JSONHelpers.unwrapString(payload["message"]) {
                        let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            session.lastReplyPreview = JSONHelpers.truncate(trimmed, maxLength: 100)
                            hasAgentReply = true
                            turnAborted = false
                        }
                    }

                case "agent_reasoning":
                    if let text = JSONHelpers.unwrapString(payload["text"]) {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            session.thinkingSummary = JSONHelpers.truncate(trimmed, maxLength: 90)
                        }
                    }

                case "token_count":
                    // Codex frequently emits `info: null` before token totals exist
                    if let info = payload["info"] as? [String: Any] {
                        let usageDict = (info["total_token_usage"] as? [String: Any])
                            ?? (info["last_token_usage"] as? [String: Any])
                        if let usageDict {
                            let inp = JSONHelpers.unwrapInt(usageDict["input_tokens"]) ?? 0
                            let cached = JSONHelpers.unwrapInt(usageDict["cached_input_tokens"])
                                ?? JSONHelpers.unwrapInt(usageDict["cache_read_input_tokens"])
                                ?? 0
                            let out = JSONHelpers.unwrapInt(usageDict["output_tokens"]) ?? 0
                            let total = JSONHelpers.unwrapInt(usageDict["total_tokens"]) ?? (inp + out + cached)
                            session.tokenUsage = TokenUsage(
                                inputTokens: inp,
                                outputTokens: out,
                                cachedTokens: cached,
                                totalTokens: total
                            )
                        }
                    }

                case "exec_command_end":
                    if let callId = JSONHelpers.unwrapString(payload["call_id"]),
                       let idx = pendingCalls.firstIndex(where: { $0.callId == callId }) {
                        pendingCalls.remove(at: idx)
                    }

                case "turn_aborted":
                    turnAborted = true
                    pendingCalls.removeAll()
                    session.activeToolName = nil
                    session.activeToolId = nil
                    session.activeToolSummary = nil
                    session.activeToolStartedAt = nil

                default:
                    break
                }

            default:
                break
            }
        }

        guard sawValidEntry, !session.id.isEmpty else { return nil }

        session.startedAt = firstTimestamp
        session.updatedAt = max(fileModifiedAt, lastTimestamp ?? fileModifiedAt)

        let age = now.timeIntervalSince(session.updatedAt)
        let idleSinceWrite = max(0, now.timeIntervalSince(fileModifiedAt))

        if let askCall = pendingCalls.first(where: { $0.name.lowercased() == "request_user_input" }) {
            let q = JSONHelpers.extractFirstQuestion(from: askCall.args["questions"])
                ?? JSONHelpers.unwrapString(askCall.args["question"])
                ?? "Codex 等待你的输入"
            session.status = .waitingForInput
            session.activeToolName = askCall.name
            session.activeToolId = askCall.callId
            session.activeToolSummary = "等待回答：\(q)"
            session.activeToolStartedAt = askCall.timestamp
            session.activeToolLikelyNeedsApproval = true
            session.pendingAction = PendingAction(
                kind: .question,
                title: "Codex 等待你回答",
                detail: q,
                toolName: askCall.name,
                since: askCall.timestamp
            )
        } else if let activeCall = pendingCalls.last {
            let (summary, likelyApproval) = JSONHelpers.summarizeToolCall(name: activeCall.name, args: activeCall.args)
            session.activeToolName = activeCall.name
            session.activeToolId = activeCall.callId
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
        } else if turnAborted {
            session.status = .idle
        } else if hasAgentReply {
            session.status = .completed
        } else if age <= options.recentActivityWindow {
            session.status = .running
        } else {
            session.status = session.lastReplyPreview != nil ? .completed : .idle
        }

        return session
    }

    private func extractMessageText(from raw: Any?) -> String? {
        if let str = JSONHelpers.unwrapString(raw) {
            return str
        }
        if let blocks = raw as? [[String: Any]] {
            let parts = blocks.compactMap { JSONHelpers.unwrapString($0["text"]) }
            if !parts.isEmpty {
                return parts.joined(separator: "\n")
            }
        }
        return nil
    }
}

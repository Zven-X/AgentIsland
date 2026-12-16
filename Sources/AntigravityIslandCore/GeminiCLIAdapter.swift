import Foundation

public struct GeminiCLIAdapter: AgentTranscriptAdapter, Sendable {
    public let kind: AgentKind = .geminiCLI
    public let rootDirectory: URL

    public init(rootDirectory: URL = SharedPaths.geminiTmpDirectory) {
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
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var discovered: [AgentDiscoveredFile] = []

        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                let chatsDir = entry.appendingPathComponent("chats", isDirectory: true)
                let searchDir = fm.fileExists(atPath: chatsDir.path) ? chatsDir : entry
                guard let files = try? fm.contentsOfDirectory(
                    at: searchDir,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) else {
                    continue
                }
                for fileURL in files {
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
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        guard name.hasPrefix("session-"), (ext == "json" || ext == "jsonl") else {
            return nil
        }
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let mtime = attrs[.modificationDate] as? Date,
              now.timeIntervalSince(mtime) <= maxAge else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let rawId = peekSessionId(at: url) ?? url.deletingPathExtension().lastPathComponent
        let canonicalId = AgentKind.geminiCLI.canonicalSessionId(rawId: rawId)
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
        guard let head = try? handle.read(upToCount: 1024), !head.isEmpty else {
            return nil
        }
        let str = String(decoding: head, as: UTF8.self)
        // Fast scan for `"sessionId": "..."` near the top of session-*.json or first line of .jsonl
        if let keyRange = str.range(of: "\"sessionId\"") {
            let afterKey = str[keyRange.upperBound...]
            if let colon = afterKey.firstIndex(of: ":") {
                let afterColon = afterKey[afterKey.index(after: colon)...]
                    .drop(while: { $0.isWhitespace })
                if afterColon.first == "\"" {
                    let valueStart = afterColon.index(after: afterColon.startIndex)
                    if let valueEnd = afterColon[valueStart...].firstIndex(of: "\"") {
                        let candidate = String(afterColon[valueStart..<valueEnd])
                        if !candidate.isEmpty {
                            return candidate
                        }
                    }
                }
            }
        }
        return nil
    }

    public func parse(
        data: Data,
        sessionId: String,
        sourcePath: String,
        fileModifiedAt: Date,
        options: TranscriptParser.ParseOptions,
        now: Date
    ) -> SessionState? {
        var resolvedId = sessionId.isEmpty ? "" : AgentKind.geminiCLI.canonicalSessionId(rawId: sessionId)
        var rootCwd: String?
        var rootStartedAt: Date?
        var rootLastUpdated: Date?
        var messages: [[String: Any]] = []

        let isLikelyJSONObject: Bool = {
            let text = String(decoding: data.prefix(64), as: UTF8.self)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("{") && (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
        }()

        if isLikelyJSONObject,
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rootMessages = root["messages"] as? [[String: Any]] {
            if resolvedId.isEmpty,
               let sid = JSONHelpers.unwrapString(root["sessionId"]), !sid.isEmpty {
                resolvedId = AgentKind.geminiCLI.canonicalSessionId(rawId: sid)
            }
            rootCwd = JSONHelpers.unwrapString(root["cwd"]) ?? JSONHelpers.unwrapString(root["workspacePath"])
            rootStartedAt = JSONHelpers.parseISO8601(JSONHelpers.unwrapString(root["startTime"]))
            rootLastUpdated = JSONHelpers.parseISO8601(JSONHelpers.unwrapString(root["lastUpdated"]))
            messages = rootMessages
        } else if !data.isEmpty {
            let content = String(decoding: data, as: UTF8.self)
            for lineSub in content.split(separator: "\n", omittingEmptySubsequences: true) {
                guard let lineData = String(lineSub).data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    continue
                }
                if resolvedId.isEmpty,
                   let sid = JSONHelpers.unwrapString(obj["sessionId"]), !sid.isEmpty {
                    resolvedId = AgentKind.geminiCLI.canonicalSessionId(rawId: sid)
                }
                if rootCwd == nil {
                    rootCwd = JSONHelpers.unwrapString(obj["cwd"]) ?? JSONHelpers.unwrapString(obj["workspacePath"])
                }
                if let nestedMessages = obj["messages"] as? [[String: Any]] {
                    if rootStartedAt == nil {
                        rootStartedAt = JSONHelpers.parseISO8601(JSONHelpers.unwrapString(obj["startTime"]))
                    }
                    if let updated = JSONHelpers.parseISO8601(JSONHelpers.unwrapString(obj["lastUpdated"])) {
                        rootLastUpdated = updated
                    }
                    messages.append(contentsOf: nestedMessages)
                } else {
                    messages.append(obj)
                }
            }
        }

        guard !messages.isEmpty, !resolvedId.isEmpty else { return nil }

        var session = SessionState(
            id: resolvedId,
            title: AgentKind.geminiCLI.defaultSessionTitle,
            status: .idle,
            transcriptPath: sourcePath,
            source: .transcript,
            updatedAt: fileModifiedAt,
            agentKind: .geminiCLI
        )

        if let rootCwd, !rootCwd.isEmpty {
            session.workspacePath = rootCwd
            session.workspaceName = JSONHelpers.workspaceDisplayName(from: rootCwd)
        } else if let hintedName = nonHashProjectHint(from: sourcePath) {
            session.workspaceName = hintedName
        }

        struct ToolCallEntry {
            let id: String
            let name: String
            let args: [String: Any]
            let status: String
            let timestamp: Date
        }

        var firstTimestamp: Date? = rootStartedAt
        var lastTimestamp: Date? = rootLastUpdated
        var totalIn = 0
        var totalOut = 0
        var totalCached = 0
        var totalAll = 0
        var sawTokens = false
        var lastMessageType: String?
        var awaitingTool: ToolCallEntry?
        var activeTool: ToolCallEntry?

        for msg in messages {
            let msgType = (JSONHelpers.unwrapString(msg["type"]) ?? "").lowercased()
            let msgDate = JSONHelpers.parseISO8601(JSONHelpers.unwrapString(msg["timestamp"]))
            if let msgDate {
                if firstTimestamp == nil {
                    firstTimestamp = msgDate
                }
                lastTimestamp = msgDate
            }

            if session.workspacePath == nil,
               let msgCwd = JSONHelpers.unwrapString(msg["cwd"]), !msgCwd.isEmpty {
                session.workspacePath = msgCwd
                session.workspaceName = JSONHelpers.workspaceDisplayName(from: msgCwd)
            }

            if let model = JSONHelpers.friendlyModelName(JSONHelpers.unwrapString(msg["model"])) {
                session.modelName = model
            }

            switch msgType {
            case "user":
                lastMessageType = "user"
                awaitingTool = nil
                activeTool = nil
                session.pendingAction = nil
                session.lastError = nil
                session.thinkingSummary = nil
                session.focus = nil
                if let text = extractContentText(from: msg["content"]),
                   let cleaned = JSONHelpers.cleanUserPrompt(JSONHelpers.stripControlContextTags(text)),
                   !cleaned.isEmpty {
                    session.currentCommand = cleaned
                    if SessionState.isGenericTitle(session.title) {
                        session.title = cleaned
                    }
                }

            case "gemini", "model":
                lastMessageType = "gemini"
                awaitingTool = nil
                activeTool = nil

                if let thoughts = msg["thoughts"] as? [[String: Any]], let lastThought = thoughts.last {
                    let thoughtText = JSONHelpers.unwrapString(lastThought["subject"])
                        ?? JSONHelpers.unwrapString(lastThought["description"])
                    if let thoughtText, !thoughtText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        session.thinkingSummary = JSONHelpers.truncate(thoughtText, maxLength: 90)
                    }
                } else if let thoughts = msg["thoughts"] as? [String], let lastThought = thoughts.last,
                          !lastThought.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    session.thinkingSummary = JSONHelpers.truncate(lastThought, maxLength: 90)
                }

                if let tokens = msg["tokens"] as? [String: Any] {
                    let inp = JSONHelpers.unwrapInt(tokens["input"]) ?? 0
                    let out = JSONHelpers.unwrapInt(tokens["output"]) ?? 0
                    let cached = JSONHelpers.unwrapInt(tokens["cached"]) ?? 0
                    let thoughtsTok = JSONHelpers.unwrapInt(tokens["thoughts"]) ?? 0
                    let toolTok = JSONHelpers.unwrapInt(tokens["tool"]) ?? 0
                    let msgTotal = JSONHelpers.unwrapInt(tokens["total"]) ?? (inp + out + cached + thoughtsTok + toolTok)
                    if inp > 0 || out > 0 || cached > 0 || msgTotal > 0 {
                        sawTokens = true
                        totalIn += inp
                        totalOut += out + thoughtsTok + toolTok
                        totalCached += cached
                        totalAll += msgTotal
                    }
                }

                if let text = extractContentText(from: msg["content"]) {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        session.lastReplyPreview = JSONHelpers.truncate(trimmed, maxLength: 100)
                    }
                }

                if let toolCalls = msg["toolCalls"] as? [[String: Any]] {
                    for (idx, tc) in toolCalls.enumerated() {
                        let tcName = JSONHelpers.unwrapString(tc["name"]) ?? "tool"
                        let tcId = JSONHelpers.unwrapString(tc["id"]) ?? "tc-\(idx)"
                        let tcArgs = (tc["args"] as? [String: Any])
                            ?? (JSONHelpers.unwrapJSONObject(tc["args"]) as? [String: Any])
                            ?? [:]
                        let tcStatus = (JSONHelpers.unwrapString(tc["status"]) ?? "").lowercased()
                        let hasResult = tc["result"] != nil && !(tc["result"] is NSNull)
                        let tcTime = msgDate ?? fileModifiedAt

                        if tcStatus == "awaiting_approval" {
                            awaitingTool = ToolCallEntry(id: tcId, name: tcName, args: tcArgs, status: tcStatus, timestamp: tcTime)
                        } else if !hasResult && (tcStatus.isEmpty || tcStatus == "executing" || tcStatus == "scheduled" || tcStatus == "validating") {
                            activeTool = ToolCallEntry(id: tcId, name: tcName, args: tcArgs, status: tcStatus, timestamp: tcTime)
                        }
                    }
                }

            case "error":
                lastMessageType = "error"
                awaitingTool = nil
                activeTool = nil
                if let errText = extractContentText(from: msg["content"]) ?? JSONHelpers.unwrapString(msg["message"]),
                   !errText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    session.lastError = JSONHelpers.truncate(errText, maxLength: 100)
                }

            case "info":
                break

            default:
                break
            }
        }

        session.startedAt = firstTimestamp
        session.updatedAt = max(fileModifiedAt, lastTimestamp ?? fileModifiedAt)

        if sawTokens {
            session.tokenUsage = TokenUsage(
                inputTokens: totalIn,
                outputTokens: totalOut,
                cachedTokens: totalCached,
                totalTokens: totalAll
            )
        }

        let age = now.timeIntervalSince(session.updatedAt)

        if let awaiting = awaitingTool {
            let (summary, _) = JSONHelpers.summarizeToolCall(name: awaiting.name, args: awaiting.args)
            session.activeToolName = awaiting.name
            session.activeToolId = awaiting.id
            session.activeToolSummary = summary
            session.activeToolStartedAt = awaiting.timestamp
            session.activeToolLikelyNeedsApproval = true

            if awaiting.name.lowercased() == "ask_user" {
                session.status = .waitingForInput
                session.pendingAction = PendingAction(
                    kind: .question,
                    title: "Gemini 等待你回答",
                    detail: summary,
                    toolName: awaiting.name,
                    since: awaiting.timestamp
                )
            } else {
                session.status = .needsApproval
                session.pendingAction = PendingAction(
                    kind: .toolApproval,
                    title: "需要授权执行",
                    detail: summary,
                    toolName: awaiting.name,
                    since: awaiting.timestamp
                )
            }
        } else if let runningTool = activeTool {
            let (summary, likelyApproval) = JSONHelpers.summarizeToolCall(name: runningTool.name, args: runningTool.args)
            session.activeToolName = runningTool.name
            session.activeToolId = runningTool.id
            session.activeToolSummary = summary
            session.activeToolStartedAt = runningTool.timestamp
            session.activeToolLikelyNeedsApproval = likelyApproval

            if runningTool.name.lowercased() == "ask_user" {
                session.status = .waitingForInput
                session.pendingAction = PendingAction(
                    kind: .question,
                    title: "Gemini 等待你回答",
                    detail: summary,
                    toolName: runningTool.name,
                    since: runningTool.timestamp
                )
            } else if age <= options.recentActivityWindow {
                session.status = .running
            } else {
                session.status = .idle
            }
        } else if lastMessageType == "error" {
            let detail = session.lastError ?? "Gemini CLI 会话执行出错"
            session.status = .error
            session.pendingAction = PendingAction(
                kind: .error,
                title: "执行出错",
                detail: detail,
                since: session.updatedAt
            )
        } else if lastMessageType == "gemini" && session.lastReplyPreview != nil {
            session.status = .completed
        } else if age <= options.recentActivityWindow {
            session.status = .running
        } else {
            session.status = session.lastReplyPreview != nil ? .completed : .idle
        }

        return session
    }

    private func extractContentText(from raw: Any?) -> String? {
        if let str = JSONHelpers.unwrapString(raw) {
            return str
        }
        if let parts = raw as? [[String: Any]] {
            let texts = parts.compactMap { JSONHelpers.unwrapString($0["text"]) }
            if !texts.isEmpty {
                return texts.joined(separator: " ")
            }
        }
        return nil
    }

    private func nonHashProjectHint(from sourcePath: String) -> String? {
        guard !sourcePath.isEmpty else { return nil }
        let fileURL = URL(fileURLWithPath: sourcePath)
        let parent = fileURL.deletingLastPathComponent()
        let candidateDir = parent.lastPathComponent == "chats"
            ? parent.deletingLastPathComponent().lastPathComponent
            : parent.lastPathComponent
        guard !candidateDir.isEmpty,
              candidateDir != "tmp",
              !Self.looksLikeHexHash(candidateDir) else {
            return nil
        }
        return candidateDir
    }

    private static func looksLikeHexHash(_ value: String) -> Bool {
        guard value.count >= 32 else { return false }
        return value.allSatisfy { $0.isHexDigit }
    }
}

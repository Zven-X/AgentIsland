import Foundation

public enum JSONHelpers {
    /// Decodes a value that may either be a native String OR a JSON-encoded string (e.g. `"\"hello\""` from transcript.jsonl).
    public static func unwrapString(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""),
               let data = trimmed.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(String.self, from: data) {
                return decoded
            }
            return str
        }
        return nil
    }

    /// Decodes a value that may either be a native Bool OR a string `"true"` / `"false"`.
    public static func unwrapBool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let b = value as? Bool {
            return b
        }
        if let n = value as? NSNumber {
            return n.boolValue
        }
        if let s = unwrapString(value)?.lowercased() {
            if s == "true" { return true }
            if s == "false" { return false }
        }
        return nil
    }

    /// Decodes a value that may either be a native number OR a numeric string (e.g. `"5000"`).
    public static func unwrapDouble(_ value: Any?) -> Double? {
        guard let value else { return nil }
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = unwrapString(value), let d = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return d
        }
        return nil
    }

    /// Decodes a value that may either be a native integer OR a numeric string (e.g. `"120"`).
    public static func unwrapInt(_ value: Any?) -> Int? {
        guard let value else { return nil }
        if value is NSNull { return nil }
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let d = value as? Double { return Int(d) }
        if let s = unwrapString(value), let i = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return i
        }
        return nil
    }

    /// Estimates normal synchronous run time before a tool backgrounds (e.g. `run_command`'s `WaitMsBeforeAsync`).
    public static func expectedRunSeconds(name: String, args: [String: Any]) -> Double? {
        guard name.lowercased() == "run_command" else { return nil }
        if let waitMs = unwrapDouble(args["WaitMsBeforeAsync"]), waitMs > 0 {
            return min(15.0, waitMs / 1000.0)
        }
        return nil
    }

    /// Decodes a value that may either be a native Array/Dictionary OR a JSON-encoded string containing JSON.
    public static func unwrapJSONObject(_ value: Any?) -> Any? {
        guard let value else { return nil }
        if value is [String: Any] || value is [Any] {
            return value
        }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) ||
                (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")),
               let data = trimmed.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) {
                return parsed
            }
        }
        return nil
    }

    /// Extracts clean prompt text from `<USER_REQUEST>...</USER_REQUEST>` wrappers.
    public static func cleanUserPrompt(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        var text = raw
        if let startRange = text.range(of: "<USER_REQUEST>"),
           let endRange = text.range(of: "</USER_REQUEST>", range: startRange.upperBound..<text.endIndex) {
            text = String(text[startRange.upperBound..<endRange.lowerBound])
        }
        let cleaned = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !cleaned.isEmpty else { return nil }
        return truncate(cleaned, maxLength: 56)
    }

    public static func truncate(_ text: String, maxLength: Int) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard singleLine.count > maxLength else { return singleLine }
        let idx = singleLine.index(singleLine.startIndex, offsetBy: maxLength)
        return String(singleLine[..<idx]) + "…"
    }

    public static func workspaceDisplayName(from path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        return name.isEmpty ? nil : name
    }

    /// Extracts the real conversation title from a `ConversationService/GetConversation` JSON response.
    /// Prefers user-edited `annotations.title`, falling back to auto-generated `state.summary`.
    public static func extractConversationTitle(from responseData: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
            return nil
        }
        let conv = (root["conversation"] as? [String: Any]) ?? root
        if let annotations = conv["annotations"] as? [String: Any],
           let title = unwrapString(annotations["title"])?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            return truncate(title, maxLength: 56)
        }
        if let state = conv["state"] as? [String: Any],
           let summary = unwrapString(state["summary"])?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summary.isEmpty {
            return truncate(summary, maxLength: 56)
        }
        return nil
    }

    public static func friendlyModelName(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.lowercased() != "auto" else { return nil }
        let lower = raw.lowercased()
        if lower.contains("gemini") {
            let parts = raw
                .replacingOccurrences(of: "models/", with: "")
                .split(separator: "-")
                .map { token -> String in
                    let s = String(token)
                    if s.allSatisfy({ $0.isNumber || $0 == "." }) { return s }
                    return s.prefix(1).uppercased() + s.dropFirst()
                }
            return parts.joined(separator: " ")
        }
        return raw
    }

    /// Strips wrapper tags commonly injected by CLIs/IDEs (e.g. `<system-reminder>`, `<ide_opened_file>`, `<environment_context>`).
    public static func stripControlContextTags(_ raw: String) -> String {
        var text = raw
        let tagNames = [
            "system-reminder",
            "ide_opened_file",
            "ide_selection",
            "environment_context",
            "local-command-stdout",
            "local-command-caveat",
            "command-name",
            "command-message",
            "command-args",
            "INSTRUCTIONS",
            "AGENTS.md"
        ]
        for tag in tagNames {
            while let startRange = text.range(of: "<\(tag)", options: .caseInsensitive) {
                if let closeTagRange = text.range(of: "</\(tag)>", options: .caseInsensitive, range: startRange.lowerBound..<text.endIndex) {
                    text.removeSubrange(startRange.lowerBound..<closeTagRange.upperBound)
                } else {
                    break
                }
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    public static func parseSteps(from raw: Any?) -> [StepItem]? {
        guard let array = unwrapJSONObject(raw) as? [[String: Any]] else { return nil }
        var items: [StepItem] = []
        for (idx, dict) in array.enumerated() {
            guard let title = unwrapString(dict["title"]), !title.isEmpty else { continue }
            let statusRaw = unwrapString(dict["status"]) ?? "pending"
            let status = StepStatus(rawValue: statusRaw) ?? .pending
            items.append(StepItem(index: idx, title: title, status: status))
        }
        return items.isEmpty ? nil : items
    }

    public static func parseTodoSteps(from raw: Any?) -> [StepItem]? {
        guard let array = unwrapJSONObject(raw) as? [[String: Any]] else { return nil }
        var items: [StepItem] = []
        for (idx, dict) in array.enumerated() {
            guard let title = unwrapString(dict["content"]) ?? unwrapString(dict["title"]), !title.isEmpty else {
                continue
            }
            let statusRaw = (unwrapString(dict["status"]) ?? "pending").lowercased()
            let status: StepStatus
            switch statusRaw {
            case "completed", "done": status = .done
            case "in_progress", "inprogress": status = .inProgress
            case "skipped", "cancelled", "canceled": status = .skipped
            case "failed", "error": status = .failed
            default: status = .pending
            }
            items.append(StepItem(index: idx, title: truncate(title, maxLength: 64), status: status))
        }
        return items.isEmpty ? nil : items
    }

    public static func extractFirstQuestion(from raw: Any?) -> String? {
        guard let array = unwrapJSONObject(raw) as? [[String: Any]] else { return nil }
        for dict in array {
            if let q = unwrapString(dict["question"]), !q.isEmpty {
                return truncate(q, maxLength: 90)
            }
        }
        return nil
    }

    public static func extractArtifactRequestFeedback(from args: [String: Any]) -> String? {
        guard let meta = unwrapJSONObject(args["ArtifactMetadata"]) as? [String: Any] else { return nil }
        guard unwrapBool(meta["RequestFeedback"]) == true else { return nil }
        if let summary = unwrapString(meta["Summary"]), !summary.isEmpty {
            return truncate(summary, maxLength: 90)
        }
        if let path = unwrapString(args["Path"]) {
            return "等待确认文档：\(URL(fileURLWithPath: path).lastPathComponent)"
        }
        return "方案/文档已生成，等待你确认继续"
    }

    public static func summarizeToolCall(name: String, args: [String: Any]) -> (summary: String, likelyNeedsApproval: Bool) {
        let lower = name.lowercased()
        if let toolSummary = unwrapString(args["toolSummary"]), !toolSummary.isEmpty {
            let bypass = unwrapBool(args["BypassSandbox"]) == true
            return (truncate(toolSummary, maxLength: 72), bypass)
        }
        switch lower {
        case "run_command", "bash", "run_shell_command", "shell", "shell_command", "exec_command", "local_shell_call":
            let bypass = unwrapBool(args["BypassSandbox"]) == true
            if let desc = unwrapString(args["description"]), !desc.isEmpty, lower != "run_command" {
                return ("运行命令：\(truncate(desc, maxLength: 54))", bypass)
            }
            if let cmd = unwrapString(args["CommandLine"])
                ?? unwrapString(args["command"])
                ?? unwrapString(args["cmd"]),
               !cmd.isEmpty {
                return ("运行命令：\(truncate(cmd, maxLength: 54))", bypass)
            }
            if let cmdArray = unwrapJSONObject(args["command"]) as? [Any] {
                let joined = cmdArray.compactMap { unwrapString($0) }.joined(separator: " ")
                if !joined.isEmpty {
                    return ("运行命令：\(truncate(joined, maxLength: 54))", bypass)
                }
            }
            return ("运行终端命令", bypass)
        case "write_file", "write":
            if let path = unwrapString(args["Path"]) ?? unwrapString(args["file_path"]) ?? unwrapString(args["path"]) {
                return ("写入文件：\(URL(fileURLWithPath: path).lastPathComponent)", false)
            }
            return ("写入文件", false)
        case "edit_file", "edit", "multiedit", "replace", "apply_patch":
            if let path = unwrapString(args["Path"]) ?? unwrapString(args["file_path"]) ?? unwrapString(args["path"]) {
                return ("编辑文件：\(URL(fileURLWithPath: path).lastPathComponent)", false)
            }
            return (lower == "apply_patch" ? "应用代码补丁" : "编辑文件", false)
        case "read_file", "read", "view_image":
            if let path = unwrapString(args["Path"]) ?? unwrapString(args["file_path"]) ?? unwrapString(args["path"]) {
                return ("读取文件：\(URL(fileURLWithPath: path).lastPathComponent)", false)
            }
            return ("读取文件", false)
        case "glob", "list_directory":
            if let pattern = unwrapString(args["pattern"]) ?? unwrapString(args["path"]) {
                return ("查找文件：\(truncate(pattern, maxLength: 50))", false)
            }
            return ("查找文件", false)
        case "grep", "search_file_content":
            if let pattern = unwrapString(args["pattern"]) ?? unwrapString(args["query"]) {
                return ("搜索代码：\(truncate(pattern, maxLength: 50))", false)
            }
            return ("搜索代码", false)
        case "update_focus":
            if let focus = unwrapString(args["focus"]), !focus.isEmpty {
                return (truncate(focus, maxLength: 72), false)
            }
            return ("更新当前焦点", false)
        case "update_steps", "todowrite":
            return ("更新任务步骤清单", false)
        case "ask_question", "askuserquestion", "ask_user", "request_user_input":
            if let q = extractFirstQuestion(from: args["questions"]) ?? unwrapString(args["question"]), !q.isEmpty {
                return ("等待回答：\(truncate(q, maxLength: 72))", true)
            }
            return ("等待你的选择", true)
        case "exitplanmode":
            return ("方案待你确认", true)
        case "invoke_subagent", "agent", "task":
            if let role = unwrapString(args["Role"]) ?? unwrapString(args["description"]) ?? unwrapString(args["subagent_type"]),
               !role.isEmpty {
                return ("委派子代理：\(truncate(role, maxLength: 50))", false)
            }
            return ("启动子代理", false)
        case "search_web", "websearch", "google_web_search", "webfetch", "web_fetch":
            if let query = unwrapString(args["query"]) ?? unwrapString(args["url"]), !query.isEmpty {
                return ("联网搜索：\(truncate(query, maxLength: 50))", false)
            }
            return ("联网搜索", false)
        default:
            return ("执行工具 \(name)", false)
        }
    }

    public static func parseISO8601(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: string) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: string)
    }

    public static func relativeTimeString(from date: Date, now: Date = Date()) -> String {
        let delta = max(0, Int(now.timeIntervalSince(date)))
        if delta < 5 { return "刚刚" }
        if delta < 60 { return "\(delta)秒前" }
        let mins = delta / 60
        if mins < 60 { return "\(mins)分钟前" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)小时前" }
        return "\(hours / 24)天前"
    }

    public static func durationString(since date: Date, now: Date = Date()) -> String {
        let delta = max(0, Int(now.timeIntervalSince(date)))
        if delta < 60 { return "\(delta)s" }
        let mins = delta / 60
        let secs = delta % 60
        return "\(mins)m \(secs)s"
    }
}

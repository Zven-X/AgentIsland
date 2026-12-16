import Foundation
import Testing
@testable import AntigravityIslandCore

@Suite("Multi-Agent Adapters, Reconciler & Backward Compatibility Tests")
struct MultiAgentAdaptersTests {

    private static func isoDate(_ string: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = formatter.date(from: string) {
            return d
        }
        let plain = ISO8601DateFormatter()
        return plain.date(from: string)!
    }

    private static func makeTempDir(prefix: String = "agy-multiagent-test") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. Backward Compatibility

    @Test("Legacy SessionState and AppSettings JSON decode with multi-agent defaults")
    func legacyCodableBackwardCompatibility() throws {
        // Legacy SessionState written before agentKind, startedAt, tokenUsage, hostAppName existed
        let legacySessionJSON = """
        {
          "id": "legacy-conv-42",
          "title": "重构支付网关",
          "workspacePath": "/Users/zven/Projects/payments",
          "workspaceName": "payments",
          "modelName": "Gemini 4 Neon High",
          "status": "running",
          "focus": "更新签名验证",
          "activeToolLikelyNeedsApproval": false,
          "steps": [
            {"index": 0, "title": "阅读源码", "status": "done"},
            {"index": 1, "title": "编写测试", "status": "in_progress"}
          ],
          "source": "hook",
          "updatedAt": "2026-12-10T10:00:00Z",
          "unreadAlert": true
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedSession = try decoder.decode(SessionState.self, from: Data(legacySessionJSON.utf8))

        #expect(decodedSession.id == "legacy-conv-42")
        #expect(decodedSession.title == "重构支付网关")
        #expect(decodedSession.status == .running)
        #expect(decodedSession.steps.count == 2)
        #expect(decodedSession.agentKind == .antigravity)
        #expect(decodedSession.startedAt == nil)
        #expect(decodedSession.tokenUsage == nil)
        #expect(decodedSession.hostAppName == nil)

        // Legacy AppSettings JSON missing enabledAgents, hoverToExpand, showElapsedInCompact
        let legacySettingsJSON = """
        {
          "displayMode": "popupOnAlert",
          "screenPreference": "activeCursor",
          "menuBarWidthMode": "wide",
          "notifyPending": true,
          "notifyStalledTools": true,
          "notifyCompleted": false,
          "notifyError": true,
          "notifyProgress": false,
          "playSound": false,
          "soundName": "Ping",
          "approvalWaitSeconds": 10.0,
          "autoCollapseSeconds": 6.0,
          "multiTaskRotateSeconds": 4.0,
          "showSystemNotifications": false
        }
        """
        let decodedSettings = try JSONDecoder().decode(AppSettings.self, from: Data(legacySettingsJSON.utf8))

        #expect(decodedSettings.displayMode == .popupOnAlert)
        #expect(decodedSettings.screenPreference == .activeCursor)
        #expect(decodedSettings.menuBarWidthMode == .wide)
        #expect(decodedSettings.enabledAgents == Set(AgentKind.allCases))
        #expect(decodedSettings.hoverToExpand == true)
        #expect(decodedSettings.showElapsedInCompact == true)
    }

    // MARK: - 2. Claude Code Adapter & Hooks

    @Test("ClaudeCodeAdapter parses transcript JSONL with tool_use, tool_result, summary, and usage")
    func claudeCodeTranscriptParsing() throws {
        let lines = [
            #"{"type":"summary","summary":"Auth Middleware Hardening","sessionId":"cc-sess-01"}"#,
            #"{"type":"user","sessionId":"cc-sess-01","cwd":"/Users/zven/Projects/api-gateway","timestamp":"2026-12-16T08:00:00Z","message":{"role":"user","content":"Audit JWT verification and add tests"}}"#,
            #"{"type":"assistant","sessionId":"cc-sess-01","timestamp":"2026-12-16T08:00:05Z","message":{"id":"msg_1","model":"claude-sonnet-4-5","stop_reason":"tool_use","usage":{"input_tokens":1200,"output_tokens":350,"cache_read_input_tokens":400,"cache_creation_input_tokens":100},"content":[{"type":"thinking","thinking":"Checking JWT signing algorithm constraints"},{"type":"tool_use","id":"tu_edit","name":"Edit","input":{"file_path":"/Users/zven/Projects/api-gateway/src/jwt.ts"}}]}}"#,
            #"{"type":"user","sessionId":"cc-sess-01","timestamp":"2026-12-16T08:00:08Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu_edit","content":"Updated jwt.ts"}]}}"#,
            #"{"type":"assistant","sessionId":"cc-sess-01","timestamp":"2026-12-16T08:00:12Z","message":{"id":"msg_2","model":"claude-sonnet-4-5","stop_reason":"tool_use","usage":{"input_tokens":800,"output_tokens":150},"content":[{"type":"tool_use","id":"tu_bash","name":"Bash","input":{"command":"npm test"}}]}}"#,
            #"{"type":"user","sessionId":"cc-sess-01","timestamp":"2026-12-16T08:00:16Z","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu_bash","content":"All 14 tests passed"}]}}"#,
            #"{"type":"assistant","sessionId":"cc-sess-01","timestamp":"2026-12-16T08:00:20Z","message":{"id":"msg_3","model":"claude-sonnet-4-5","stop_reason":"tool_use","usage":{"input_tokens":500,"output_tokens":100},"content":[{"type":"tool_use","id":"tu_ask","name":"AskUserQuestion","input":{"questions":[{"question":"Enforce strict issuer claim check?","options":["Yes","No"]}]}}]}}"#
        ]
        let fileModifiedAt = Self.isoDate("2026-12-16T08:00:21Z")
        let now = Self.isoDate("2026-12-16T08:00:25Z")

        let adapter = ClaudeCodeAdapter()
        let session = try #require(
            adapter.parse(
                data: Data(lines.joined(separator: "\n").utf8),
                sessionId: "",
                sourcePath: "/Users/zven/.claude/projects/api-gateway/cc-sess-01.jsonl",
                fileModifiedAt: fileModifiedAt,
                options: .init(),
                now: now
            )
        )

        #expect(session.id == "claude:cc-sess-01")
        #expect(session.agentKind == .claudeCode)
        #expect(session.sessionName == "Auth Middleware Hardening")
        #expect(session.workspaceName == "api-gateway")
        #expect(session.modelName == "claude-sonnet-4-5")
        #expect(session.thinkingSummary == "Checking JWT signing algorithm constraints")
        #expect(session.currentCommand == "Audit JWT verification and add tests")
        #expect(session.status == .waitingForInput)
        #expect(session.pendingAction?.kind == .question)
        #expect(session.pendingAction?.detail == "Enforce strict issuer claim check?")
        #expect(session.activeToolName == "AskUserQuestion")
        #expect(session.startedAt == Self.isoDate("2026-12-16T08:00:00Z"))

        let usage = try #require(session.tokenUsage)
        #expect(usage.inputTokens == 2500)
        #expect(usage.outputTokens == 600)
        #expect(usage.cachedTokens == 500)
        #expect(usage.totalTokens == 3600)
    }

    @Test("ClaudeCodeAdapter ignores isSidechain records and skips agent-*.jsonl files during discovery")
    func claudeCodeSidechainIsolation() throws {
        let rootDir = try Self.makeTempDir(prefix: "claude-sidechain")
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let projectDir = rootDir.appendingPathComponent("demo-project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let mainFile = projectDir.appendingPathComponent("main-sess-99.jsonl")
        let sidechainFile = projectDir.appendingPathComponent("agent-helper-01.jsonl")

        let mainContent = [
            #"{"type":"user","sessionId":"main-sess-99","cwd":"/tmp/demo","timestamp":"2026-12-16T08:10:00Z","message":{"role":"user","content":"Implement billing webhook"}}"#,
            #"{"type":"user","isSidechain":true,"sessionId":"main-sess-99","timestamp":"2026-12-16T08:10:03Z","message":{"role":"user","content":"Subagent search task that must be ignored"}}"#,
            #"{"type":"assistant","isSidechain":true,"sessionId":"main-sess-99","timestamp":"2026-12-16T08:10:04Z","message":{"id":"sub_1","stop_reason":"tool_use","content":[{"type":"tool_use","id":"sub_ask","name":"AskUserQuestion","input":{"questions":[{"question":"Subagent question should be ignored"}]}}]}}"#,
            #"{"type":"assistant","sessionId":"main-sess-99","timestamp":"2026-12-16T08:10:06Z","message":{"id":"main_1","stop_reason":"end_turn","content":[{"type":"text","text":"Implemented billing webhook handler."}]}}"#
        ].joined(separator: "\n")

        try Data(mainContent.utf8).write(to: mainFile)
        try Data(#"{"type":"user","sessionId":"agent-helper-01","message":{"role":"user","content":"Helper"}}"#.utf8).write(to: sidechainFile)

        let adapter = ClaudeCodeAdapter(rootDirectory: rootDir)
        let now = Date()
        let discovered = adapter.discoverFiles(now: now, maxAge: 3600)

        #expect(discovered.count == 1)
        #expect(discovered.first?.sessionId == "claude:main-sess-99")
        #expect(discovered.first?.url.lastPathComponent == "main-sess-99.jsonl")

        let parsed = try #require(
            adapter.parse(
                data: Data(mainContent.utf8),
                sessionId: "main-sess-99",
                sourcePath: mainFile.path,
                fileModifiedAt: now,
                options: .init(),
                now: now
            )
        )
        #expect(parsed.currentCommand == "Implement billing webhook")
        #expect(parsed.status == .completed)
        #expect(parsed.pendingAction == nil)
        #expect(parsed.lastReplyPreview == "Implemented billing webhook handler.")
    }

    @Test("HookPayloadParser tracks Claude Code PreToolUse -> PostToolUse -> Stop lifecycle")
    func claudeCodeHookLifecycle() throws {
        let t0 = Self.isoDate("2026-12-16T08:15:00Z")

        let preBash: [String: Any] = [
            "session_id": "cc-hook-1",
            "hook_event_name": "PreToolUse",
            "transcript_path": "/Users/zven/.claude/projects/app/cc-hook-1.jsonl",
            "cwd": "/Users/zven/Projects/app",
            "tool_name": "Bash",
            "tool_use_id": "tu_1",
            "tool_input": ["command": "swift test"]
        ]
        let r1 = try #require(HookPayloadParser.apply(payload: preBash, to: nil, now: t0))
        #expect(r1.session.id == "claude:cc-hook-1")
        #expect(r1.session.agentKind == .claudeCode)
        #expect(r1.session.status == .running)
        #expect(r1.session.activeToolName == "Bash")

        let preAsk: [String: Any] = [
            "session_id": "cc-hook-1",
            "hook_event_name": "PreToolUse",
            "tool_name": "AskUserQuestion",
            "tool_use_id": "tu_2",
            "tool_input": ["questions": [["question": "Proceed with deployment?"]]]
        ]
        let r2 = try #require(HookPayloadParser.apply(payload: preAsk, to: r1.session, now: t0.addingTimeInterval(2)))
        #expect(r2.session.agentKind == .claudeCode)
        #expect(r2.session.status == .waitingForInput)
        #expect(r2.session.pendingAction?.kind == .question)
        #expect(r2.emittedAlertKind == .pendingAction)

        let postAsk: [String: Any] = [
            "session_id": "cc-hook-1",
            "hook_event_name": "PostToolUse",
            "tool_name": "AskUserQuestion",
            "tool_use_id": "tu_2"
        ]
        let r3 = try #require(HookPayloadParser.apply(payload: postAsk, to: r2.session, now: t0.addingTimeInterval(5)))
        #expect(r3.session.status == .running)
        #expect(r3.session.pendingAction == nil)

        let stop: [String: Any] = [
            "session_id": "cc-hook-1",
            "hook_event_name": "Stop",
            "transcript_path": "/Users/zven/.claude/projects/app/cc-hook-1.jsonl"
        ]
        let r4 = try #require(HookPayloadParser.apply(payload: stop, to: r3.session, now: t0.addingTimeInterval(10)))
        #expect(r4.session.agentKind == .claudeCode)
        #expect(r4.session.status == .completed)
        #expect(r4.emittedAlertKind == .completed)
    }

    // MARK: - 3. Codex CLI Adapter & Notify

    @Test("CodexAdapter parses rollout JSONL with JSON-string arguments, null/valid token_count, and prunes old YYYY/MM/DD folders")
    func codexTranscriptAndDatePruning() throws {
        let rootDir = try Self.makeTempDir(prefix: "codex-sessions")
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let now = Self.isoDate("2026-12-16T08:20:00Z")

        // Recent day folder: 2026/12/16
        let recentDayDir = rootDir
            .appendingPathComponent("2026", isDirectory: true)
            .appendingPathComponent("12", isDirectory: true)
            .appendingPathComponent("16", isDirectory: true)
        try FileManager.default.createDirectory(at: recentDayDir, withIntermediateDirectories: true)

        // Old day folder: 2020/01/01 (even with fresh file mtime, directory date pruning skips it)
        let oldDayDir = rootDir
            .appendingPathComponent("2020", isDirectory: true)
            .appendingPathComponent("01", isDirectory: true)
            .appendingPathComponent("01", isDirectory: true)
        try FileManager.default.createDirectory(at: oldDayDir, withIntermediateDirectories: true)

        let recentLines = [
            #"{"timestamp":"2026-12-16T08:18:00Z","type":"session_meta","payload":{"id":"cdx-thread-77","cwd":"/Users/zven/Projects/indexer"}}"#,
            #"{"timestamp":"2026-12-16T08:18:01Z","type":"turn_context","payload":{"model":"gpt-5.3-codex"}}"#,
            #"{"timestamp":"2026-12-16T08:18:02Z","type":"event_msg","payload":{"type":"user_message","message":"Optimize vector search batching"}}"#,
            #"{"timestamp":"2026-12-16T08:18:03Z","type":"event_msg","payload":{"type":"token_count","info":null}}"#,
            #"{"timestamp":"2026-12-16T08:18:05Z","type":"response_item","payload":{"type":"function_call","name":"shell","call_id":"call_1","arguments":"{\"command\":\"swift test\"}"}}"#,
            #"{"timestamp":"2026-12-16T08:18:08Z","type":"response_item","payload":{"type":"function_call_output","call_id":"call_1","output":"ok"}}"#,
            #"{"timestamp":"2026-12-16T08:18:10Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":3000,"cached_input_tokens":1200,"output_tokens":450,"total_tokens":4650}}}}"#,
            #"{"timestamp":"2026-12-16T08:18:12Z","type":"event_msg","payload":{"type":"agent_message","message":"Batching latency reduced by 40%."}}"#
        ].joined(separator: "\n")

        let recentURL = recentDayDir.appendingPathComponent("rollout-2026-12-16T08-18-00-cdx-thread-77.jsonl")
        let oldURL = oldDayDir.appendingPathComponent("rollout-2020-01-01T00-00-00-old-thread.jsonl")
        try Data(recentLines.utf8).write(to: recentURL)
        try Data(#"{"timestamp":"2020-01-01T00:00:00Z","type":"session_meta","payload":{"id":"old-thread"}}"#.utf8).write(to: oldURL)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: recentURL.path)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: oldURL.path)

        let adapter = CodexAdapter(rootDirectory: rootDir, archivedDirectory: nil)
        let discovered = adapter.discoverFiles(now: now, maxAge: 24 * 3600)
        #expect(discovered.count == 1)
        #expect(discovered.first?.sessionId == "codex:cdx-thread-77")

        let parsed = try #require(
            adapter.parse(
                data: Data(recentLines.utf8),
                sessionId: "",
                sourcePath: recentURL.path,
                fileModifiedAt: now,
                options: .init(),
                now: now
            )
        )
        #expect(parsed.id == "codex:cdx-thread-77")
        #expect(parsed.agentKind == .codex)
        #expect(parsed.workspaceName == "indexer")
        #expect(parsed.modelName == "gpt-5.3-codex")
        #expect(parsed.currentCommand == "Optimize vector search batching")
        #expect(parsed.status == .completed)
        #expect(parsed.lastReplyPreview == "Batching latency reduced by 40%.")

        let usage = try #require(parsed.tokenUsage)
        #expect(usage.inputTokens == 3000)
        #expect(usage.cachedTokens == 1200)
        #expect(usage.outputTokens == 450)
        #expect(usage.totalTokens == 4650)

        // Also check active function_call with JSON-string arguments stays running while pending
        let activeLines = [
            #"{"timestamp":"2026-12-16T08:19:50Z","type":"session_meta","payload":{"id":"cdx-active","cwd":"/tmp/app"}}"#,
            #"{"timestamp":"2026-12-16T08:19:55Z","type":"response_item","payload":{"type":"function_call","name":"exec_command","call_id":"c_run","arguments":"{\"cmd\":\"cargo build --release\"}"}}"#
        ].joined(separator: "\n")
        let activeParsed = try #require(
            adapter.parse(
                data: Data(activeLines.utf8),
                sessionId: "cdx-active",
                sourcePath: recentURL.path,
                fileModifiedAt: now,
                options: .init(),
                now: now
            )
        )
        #expect(activeParsed.status == .running)
        #expect(activeParsed.activeToolName == "exec_command")
        #expect(activeParsed.activeToolSummary?.contains("cargo build") == true)
    }

    @Test("HookPayloadParser handles Codex notify agent-turn-complete")
    func codexNotifyHook() throws {
        let now = Self.isoDate("2026-12-16T08:22:00Z")
        let payload: [String: Any] = [
            "type": "agent-turn-complete",
            "thread-id": "th-8899",
            "turn-id": "turn-4",
            "cwd": "/Users/zven/Projects/cli-tool",
            "input-messages": ["Add dry-run flag"],
            "last-assistant-message": "Added --dry-run and updated CLI help."
        ]

        let result = try #require(HookPayloadParser.apply(payload: payload, to: nil, now: now))
        #expect(result.session.id == "codex:th-8899")
        #expect(result.session.agentKind == .codex)
        #expect(result.session.status == .completed)
        #expect(result.session.workspaceName == "cli-tool")
        #expect(result.session.currentCommand == "Add dry-run flag")
        #expect(result.session.lastReplyPreview == "Added --dry-run and updated CLI help.")
        #expect(result.emittedAlertKind == .completed)
    }

    // MARK: - 4. Gemini CLI Adapter & Hooks

    @Test("GeminiCLIAdapter parses session-*.json and .jsonl including missing cwd fallback and errors")
    func geminiCLITranscriptParsing() throws {
        let now = Self.isoDate("2026-12-16T08:25:00Z")
        let adapter = GeminiCLIAdapter()

        // 1. Single-object session-*.json with thoughts, completed + awaiting toolCalls, tokens
        let jsonObjectFixture = """
        {
          "sessionId": "gem-json-1",
          "cwd": "/Users/zven/Projects/web-console",
          "startTime": "2026-12-16T08:20:00Z",
          "lastUpdated": "2026-12-16T08:24:50Z",
          "messages": [
            {
              "id": "m1",
              "timestamp": "2026-12-16T08:20:00Z",
              "type": "user",
              "content": "Fix SSR hydration mismatch"
            },
            {
              "id": "m2",
              "timestamp": "2026-12-16T08:24:50Z",
              "type": "gemini",
              "model": "gemini-2.5-pro",
              "thoughts": [
                {"subject": "Inspecting date formatting on server vs client"}
              ],
              "tokens": {
                "input": 1000,
                "output": 200,
                "cached": 300,
                "thoughts": 50,
                "tool": 25,
                "total": 1575
              },
              "toolCalls": [
                {"id": "tc1", "name": "read_file", "args": {"path": "src/App.tsx"}, "status": "success", "result": "ok"},
                {"id": "tc2", "name": "run_shell_command", "args": {"command": "rm -rf .next"}, "status": "awaiting_approval"}
              ]
            }
          ]
        }
        """
        let parsedJson = try #require(
            adapter.parse(
                data: Data(jsonObjectFixture.utf8),
                sessionId: "",
                sourcePath: "/Users/zven/.gemini/tmp/abcdef1234567890abcdef1234567890/chats/session-1.json",
                fileModifiedAt: now,
                options: .init(),
                now: now
            )
        )
        #expect(parsedJson.id == "gemini:gem-json-1")
        #expect(parsedJson.agentKind == .geminiCLI)
        #expect(parsedJson.workspaceName == "web-console")
        #expect(parsedJson.currentCommand == "Fix SSR hydration mismatch")
        #expect(parsedJson.thinkingSummary == "Inspecting date formatting on server vs client")
        #expect(parsedJson.status == .needsApproval)
        #expect(parsedJson.pendingAction?.kind == .toolApproval)
        let tokens = try #require(parsedJson.tokenUsage)
        #expect(tokens.inputTokens == 1000)
        #expect(tokens.outputTokens == 275)
        #expect(tokens.cachedTokens == 300)
        #expect(tokens.totalTokens == 1575)

        // 2. JSONL fixture WITHOUT cwd (fallback to non-hash dir or generic title) and trailing error record
        let jsonlMissingCwd = [
            #"{"sessionId":"gem-jsonl-2","timestamp":"2026-12-16T08:23:00Z","type":"user","content":"Run schema migration"}"#,
            #"{"timestamp":"2026-12-16T08:23:05Z","type":"error","content":"Connection refused on port 5432"}"#
        ].joined(separator: "\n")

        // Hash parent directory -> workspaceName remains nil, title falls back cleanly to prompt
        let parsedHashDir = try #require(
            adapter.parse(
                data: Data(jsonlMissingCwd.utf8),
                sessionId: "",
                sourcePath: "/Users/zven/.gemini/tmp/0123456789abcdef0123456789abcdef/chats/session-2.jsonl",
                fileModifiedAt: now,
                options: .init(),
                now: now
            )
        )
        #expect(parsedHashDir.id == "gemini:gem-jsonl-2")
        #expect(parsedHashDir.workspacePath == nil)
        #expect(parsedHashDir.workspaceName == nil)
        #expect(parsedHashDir.title == "Run schema migration")
        #expect(parsedHashDir.status == .error)
        #expect(parsedHashDir.lastError == "Connection refused on port 5432")
        #expect(parsedHashDir.pendingAction?.kind == .error)

        // Named project parent directory -> extracts project hint as workspaceName
        let parsedNamedDir = try #require(
            adapter.parse(
                data: Data(jsonlMissingCwd.utf8),
                sessionId: "",
                sourcePath: "/Users/zven/.gemini/tmp/billing-service/chats/session-2.jsonl",
                fileModifiedAt: now,
                options: .init(),
                now: now
            )
        )
        #expect(parsedNamedDir.workspaceName == "billing-service")

        // 3. File discovery under ~/.gemini/tmp/<proj>/chats/session-*.json*
        let gemTmp = try Self.makeTempDir(prefix: "gemini-discover")
        defer { try? FileManager.default.removeItem(at: gemTmp) }
        let chatsDir = gemTmp.appendingPathComponent("proj-alpha/chats", isDirectory: true)
        try FileManager.default.createDirectory(at: chatsDir, withIntermediateDirectories: true)
        let sJson = chatsDir.appendingPathComponent("session-2026-12-16.json")
        let sJsonl = chatsDir.appendingPathComponent("session-2026-12-16-b.jsonl")
        let ignored = chatsDir.appendingPathComponent("notes.json")
        try Data(jsonObjectFixture.utf8).write(to: sJson)
        try Data(jsonlMissingCwd.utf8).write(to: sJsonl)
        try Data("{}".utf8).write(to: ignored)

        let discovered = GeminiCLIAdapter(rootDirectory: gemTmp).discoverFiles(now: now, maxAge: 3600)
        #expect(discovered.count == 2)
        let ids = Set(discovered.map(\.sessionId))
        #expect(ids == ["gemini:gem-json-1", "gemini:gem-jsonl-2"])
    }

    @Test("HookPayloadParser disambiguates Gemini CLI hooks from Claude Code and tracks transitions")
    func geminiCLIHookLifecycleAndDisambiguation() throws {
        let t0 = Self.isoDate("2026-12-16T08:28:00Z")

        // SessionStart uses `/.gemini/` transcript_path to disambiguate from Claude Code
        let start: [String: Any] = [
            "session_id": "gem-hook-7",
            "hook_event_name": "SessionStart",
            "transcript_path": "/Users/zven/.gemini/tmp/proj/chats/session-7.json",
            "cwd": "/Users/zven/Projects/proj"
        ]
        let r1 = try #require(HookPayloadParser.apply(payload: start, to: nil, now: t0))
        #expect(r1.session.agentKind == .geminiCLI)
        #expect(r1.session.id == "gemini:gem-hook-7")
        #expect(r1.session.status == .running)

        // BeforeTool without transcript_path still resolves to .geminiCLI via Gemini event name
        let beforeTool: [String: Any] = [
            "session_id": "gem-hook-7",
            "hook_event_name": "BeforeTool",
            "tool_name": "write_file",
            "tool_use_id": "gtc_1",
            "tool_input": ["file_path": "README.md"]
        ]
        let r2 = try #require(HookPayloadParser.apply(payload: beforeTool, to: r1.session, now: t0.addingTimeInterval(1)))
        #expect(r2.session.agentKind == .geminiCLI)
        #expect(r2.session.id == "gemini:gem-hook-7")
        #expect(r2.session.status == .running)
        #expect(r2.session.activeToolName == "write_file")

        // Notification -> needsApproval
        let notification: [String: Any] = [
            "session_id": "gem-hook-7",
            "hook_event_name": "Notification",
            "tool_name": "run_shell_command",
            "message": "Allow running git push?"
        ]
        let r3 = try #require(HookPayloadParser.apply(payload: notification, to: r2.session, now: t0.addingTimeInterval(2)))
        #expect(r3.session.status == .needsApproval)
        #expect(r3.session.pendingAction?.kind == .toolApproval)
        #expect(r3.emittedAlertKind == .pendingAction)

        // AfterTool -> back to running
        let afterTool: [String: Any] = [
            "session_id": "gem-hook-7",
            "hook_event_name": "AfterTool",
            "tool_name": "run_shell_command",
            "tool_use_id": "gtc_1"
        ]
        let r4 = try #require(HookPayloadParser.apply(payload: afterTool, to: r3.session, now: t0.addingTimeInterval(4)))
        #expect(r4.session.status == .running)
        #expect(r4.session.pendingAction == nil)

        // AfterAgent -> completed
        let afterAgent: [String: Any] = [
            "session_id": "gem-hook-7",
            "hook_event_name": "AfterAgent",
            "prompt_response": "Updated documentation and pushed."
        ]
        let r5 = try #require(HookPayloadParser.apply(payload: afterAgent, to: r4.session, now: t0.addingTimeInterval(8)))
        #expect(r5.session.agentKind == .geminiCLI)
        #expect(r5.session.status == .completed)
        #expect(r5.emittedAlertKind == .completed)
    }

    // MARK: - 5. SessionReconciler & SessionFileStore Safety

    @Test("SessionReconciler enforces enabledAgents filtering (preserving demo), priority merge, 180s stale cleanup, and watermarks")
    func reconcilerFilteringMergeExpirationAndWatermarks() throws {
        let now = Self.isoDate("2026-12-16T08:30:00Z")

        let agyHook = SessionState(
            id: "agy-1",
            title: "Antigravity 会话",
            status: .running,
            lastHookEvent: "SessionStart",
            source: .hook,
            updatedAt: now.addingTimeInterval(-10),
            agentKind: .antigravity
        )
        let agyTranscript = SessionState(
            id: "agy-1",
            title: "Build Multi-Agent Island",
            thinkingSummary: "Checking reconciler edge cases",
            workspacePath: "/Users/zven/Projects/AgentIsland",
            workspaceName: "AgentIsland",
            modelName: "Gemini 4",
            status: .running,
            source: .transcript,
            updatedAt: now.addingTimeInterval(-5),
            agentKind: .antigravity,
            tokenUsage: TokenUsage(inputTokens: 100, outputTokens: 50, totalTokens: 150)
        )
        let claudeStale = SessionState(
            id: "claude:stale-1",
            title: "Long running build",
            status: .running,
            lastReplyPreview: "Finished compiling core",
            source: .transcript,
            updatedAt: now.addingTimeInterval(-(SessionReconciler.staleRunningTimeout + 15)),
            agentKind: .claudeCode
        )
        let codexFilteredOut = SessionState(
            id: "codex:hidden-1",
            title: "Disabled codex session",
            status: .running,
            source: .transcript,
            updatedAt: now,
            agentKind: .codex
        )
        // Demo session for disabled agent kind MUST still be preserved
        let codexDemo = SessionState(
            id: "demo-codex",
            title: "Demo Codex",
            status: .running,
            source: .demo,
            updatedAt: now.addingTimeInterval(-300),
            agentKind: .codex
        )
        let dismissedSession = SessionState(
            id: "gemini:dismissed-1",
            title: "Dismissed Gemini",
            status: .completed,
            source: .transcript,
            updatedAt: now.addingTimeInterval(-60),
            agentKind: .geminiCLI
        )

        var settings = AppSettings.default
        settings.enabledAgents = [.antigravity, .claudeCode, .geminiCLI] // codex disabled

        let out1 = SessionReconciler.reconcile(
            input: ReconcileInput(
                hookSessions: ["agy-1": agyHook],
                transcriptSessions: [
                    "agy-1": agyTranscript,
                    "claude:stale-1": claudeStale,
                    "codex:hidden-1": codexFilteredOut,
                    "gemini:dismissed-1": dismissedSession
                ],
                demoSessions: ["demo-codex": codexDemo],
                dismissedWatermarks: ["gemini:dismissed-1": now.addingTimeInterval(-30)],
                settings: settings,
                now: now
            )
        )

        let byId = Dictionary(uniqueKeysWithValues: out1.sessions.map { ($0.id, $0) })
        // Priority merge: hook + transcript enrichment
        let mergedAgy = try #require(byId["agy-1"])
        #expect(mergedAgy.title == "Build Multi-Agent Island")
        #expect(mergedAgy.workspaceName == "AgentIsland")
        #expect(mergedAgy.thinkingSummary == "Checking reconciler edge cases")
        #expect(mergedAgy.tokenUsage?.totalTokens == 150)

        // 180s stale .running cleanup transitions non-demo to .completed (has lastReplyPreview)
        let expiredClaude = try #require(byId["claude:stale-1"])
        #expect(expiredClaude.status == .completed)

        // Disabled non-demo agent is filtered out
        #expect(byId["codex:hidden-1"] == nil)

        // Demo session preserved despite disabled agentKind and >180s age
        let preservedDemo = try #require(byId["demo-codex"])
        #expect(preservedDemo.status == .running)

        // Dismissed watermark suppresses session with older updatedAt
        #expect(byId["gemini:dismissed-1"] == nil)
        #expect(out1.watermarksChanged == false)

        // Newer updatedAt > watermark reactivates dismissed session and removes watermark
        var reactivatedGemini = dismissedSession
        reactivatedGemini.updatedAt = now
        let out2 = SessionReconciler.reconcile(
            input: ReconcileInput(
                transcriptSessions: ["gemini:dismissed-1": reactivatedGemini],
                dismissedWatermarks: out1.remainingDismissedWatermarks,
                settings: settings,
                now: now
            )
        )
        #expect(out2.sessions.contains(where: { $0.id == "gemini:dismissed-1" }))
        #expect(out2.remainingDismissedWatermarks["gemini:dismissed-1"] == nil)
        #expect(out2.watermarksChanged == true)
    }

    @Test("SessionReconciler bounds alert fingerprint history to 512 entries FIFO")
    func reconcilerBoundedAlertFingerprints() throws {
        let now = Self.isoDate("2026-12-16T08:35:00Z")
        var fingerprints: [String] = []

        // Seed 520 distinct fingerprints across reconciles
        for i in 0..<520 {
            let s = SessionState(
                id: "s-\(i)",
                title: "Session \(i)",
                status: .completed,
                source: .hook,
                updatedAt: now,
                lastAlertFingerprint: "completed:fp-\(i)",
                agentKind: .claudeCode
            )
            let out = SessionReconciler.reconcile(
                input: ReconcileInput(
                    hookSessions: ["s-\(i)": s],
                    seenFingerprints: fingerprints,
                    now: now
                )
            )
            #expect(out.emittedAlerts.count == 1)
            fingerprints = out.updatedFingerprints
            #expect(fingerprints.count <= SessionReconciler.maxFingerprintCount)
        }

        #expect(fingerprints.count == SessionReconciler.maxFingerprintCount)
        #expect(fingerprints.first == "completed:fp-8")
        #expect(fingerprints.last == "completed:fp-519")

        // Newest fingerprint (519) is suppressed; evicted oldest (0) can emit again
        let recentDup = SessionState(
            id: "s-519",
            title: "Session 519",
            status: .completed,
            source: .hook,
            updatedAt: now,
            lastAlertFingerprint: "completed:fp-519",
            agentKind: .claudeCode
        )
        let dupOut = SessionReconciler.reconcile(
            input: ReconcileInput(
                hookSessions: ["s-519": recentDup],
                seenFingerprints: fingerprints,
                now: now
            )
        )
        #expect(dupOut.emittedAlerts.isEmpty)

        let evictedOld = SessionState(
            id: "s-0",
            title: "Session 0",
            status: .completed,
            source: .hook,
            updatedAt: now,
            lastAlertFingerprint: "completed:fp-0",
            agentKind: .claudeCode
        )
        let oldOut = SessionReconciler.reconcile(
            input: ReconcileInput(
                hookSessions: ["s-0": evictedOld],
                seenFingerprints: fingerprints,
                now: now
            )
        )
        #expect(oldOut.emittedAlerts.count == 1)
    }

    @Test("SessionFileStore safely saves and loads session IDs containing colons or slashes")
    func sessionFileStoreSanitizesSpecialIds() throws {
        let baseDir = try Self.makeTempDir(prefix: "filestore-safe-id")
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let sessionsDir = baseDir.appendingPathComponent("sessions", isDirectory: true)
        let lockDir = baseDir.appendingPathComponent("locks", isDirectory: true)
        let now = Self.isoDate("2026-12-16T08:40:00Z")

        let colonSession = SessionState(
            id: "claude:uuid-1234-5678",
            title: "Colon ID Session",
            status: .running,
            source: .hook,
            updatedAt: now,
            agentKind: .claudeCode
        )
        let slashSession = SessionState(
            id: "codex:org/sub/thread-99",
            title: "Slash ID Session",
            status: .completed,
            source: .hook,
            updatedAt: now,
            agentKind: .codex
        )

        try SessionFileStore.saveSession(colonSession, sessionsDir: sessionsDir, lockDir: lockDir)
        try SessionFileStore.saveSession(slashSession, sessionsDir: sessionsDir, lockDir: lockDir)

        let loadedColon = try #require(SessionFileStore.loadSession(id: colonSession.id, sessionsDir: sessionsDir))
        let loadedSlash = try #require(SessionFileStore.loadSession(id: slashSession.id, sessionsDir: sessionsDir))
        #expect(loadedColon.id == colonSession.id)
        #expect(loadedColon.agentKind == .claudeCode)
        #expect(loadedSlash.id == slashSession.id)
        #expect(loadedSlash.agentKind == .codex)

        let all = SessionFileStore.loadAllSessions(sessionsDir: sessionsDir, maxAge: 3600, now: now)
        #expect(all.count == 2)
    }

    // MARK: - 6. Regression Probes (UTF-8 Boundary Handling)

    @Test("GeminiCLIAdapter parses pretty-printed session-*.json even when multibyte UTF-8 crosses byte 64")
    func geminiPrettyJSONMultibyteAcrossByte64() throws {
        let now = Self.isoDate("2026-12-16T08:45:00Z")
        // Pretty-printed single-object JSON where a 3-byte Chinese UTF-8 character straddles byte offset 64
        let json = """
        {
          "cwd": "/Users/dev/项目工作区测试目录名称稍微长一点点点点/app",
          "sessionId": "gem-utf8-64",
          "messages": [
            {
              "id": "1",
              "timestamp": "2026-12-16T08:44:00Z",
              "type": "user",
              "content": "Fix UTF-8 boundary"
            },
            {
              "id": "2",
              "timestamp": "2026-12-16T08:44:50Z",
              "type": "gemini",
              "content": "Fixed cleanly"
            }
          ]
        }
        """
        let data = Data(json.utf8)
        // Confirm byte 64 actually cuts a multibyte UTF-8 sequence in this fixture
        #expect(String(data: data.prefix(64), encoding: .utf8) == nil)

        let parsed = try #require(
            GeminiCLIAdapter().parse(
                data: data,
                sessionId: "gem-utf8-64",
                sourcePath: "/Users/dev/.gemini/tmp/abcdef1234567890abcdef1234567890/chats/session-1.json",
                fileModifiedAt: now,
                options: .init(),
                now: now
            )
        )
        #expect(parsed.id == "gemini:gem-utf8-64")
        #expect(parsed.status == .completed)
        #expect(parsed.lastReplyPreview == "Fixed cleanly")
    }

    @Test("JSONL adapters tolerate truncated multibyte UTF-8 on an oversized line 0 without dropping the tail")
    func jsonlAdaptersTolerateTruncatedLine0UTF8() throws {
        let now = Self.isoDate("2026-12-16T08:46:00Z")
        // Simulates SessionScannerActor.readTranscriptData slicing line 0 at 512KB mid-UTF-8 before `\n` + valid tail
        var combined = Data(#"{"type":"user","sessionId":"cc-trunc-utf8","message":{"content":"中文"#.utf8)
        combined.append(contentsOf: [0xE4, 0xB8]) // incomplete 3-byte UTF-8 prefix from 512KB byte cap
        combined.append(0x0A) // `\n` separator inserted before aligned tail
        let tailLine = #"{"type":"assistant","sessionId":"cc-trunc-utf8","cwd":"/tmp/proj","timestamp":"2026-12-16T08:45:55Z","message":{"id":"m1","stop_reason":"end_turn","content":[{"type":"text","text":"Tail survived"}]}}"# + "\n"
        combined.append(Data(tailLine.utf8))

        let parsed = try #require(
            ClaudeCodeAdapter().parse(
                data: combined,
                sessionId: "cc-trunc-utf8",
                sourcePath: "/Users/dev/.claude/projects/proj/cc-trunc-utf8.jsonl",
                fileModifiedAt: now,
                options: .init(),
                now: now
            )
        )
        #expect(parsed.id == "claude:cc-trunc-utf8")
        #expect(parsed.status == .completed)
        #expect(parsed.lastReplyPreview == "Tail survived")
    }
}

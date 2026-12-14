import Foundation
import Testing
@testable import AntigravityIslandCore

@Suite("AntigravityIslandCore Tests")
struct AntigravityIslandCoreTests {

    @Test("HookPayloadParser tracks full session lifecycle from start to stop")
    func hookLifecycleFlow() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 1. SessionStart
        let startPayload: [String: Any] = [
            "conversationId": "conv-123",
            "hookEventName": "SessionStart",
            "workspacePaths": ["/Users/zven/Projects/demo-app"],
            "modelName": "gemini-4-neon-high",
            "lastUserInput": "Refactor the auth middleware"
        ]
        let r1 = try #require(HookPayloadParser.apply(payload: startPayload, to: nil, now: t0))
        #expect(r1.session.status == .running)
        #expect(r1.session.workspaceName == "demo-app")
        #expect(r1.session.title == "Refactor the auth middleware")
        #expect(r1.session.modelName == "Gemini 4 Neon High")

        // 2. PostToolUse: update_steps
        let stepsPayload: [String: Any] = [
            "conversationId": "conv-123",
            "hookEventName": "PostToolUse",
            "toolCall": [
                "id": "call-steps",
                "name": "update_steps",
                "args": [
                    "steps": [
                        ["title": "Inspect middleware", "status": "done"],
                        ["title": "Update JWT validation", "status": "in_progress"],
                        ["title": "Run test suite", "status": "pending"]
                    ]
                ]
            ]
        ]
        let r2 = try #require(HookPayloadParser.apply(payload: stepsPayload, to: r1.session, now: t0.addingTimeInterval(2)))
        #expect(r2.session.steps.count == 3)
        #expect(r2.session.completedStepsCount == 1)
        #expect(r2.emittedAlertKind == .progress)

        // 3. PostToolUse: update_focus
        let focusPayload: [String: Any] = [
            "conversationId": "conv-123",
            "hookEventName": "PostToolUse",
            "toolCall": [
                "id": "call-focus",
                "name": "update_focus",
                "args": ["focus": "Updating token refresh logic"]
            ]
        ]
        let r3 = try #require(HookPayloadParser.apply(payload: focusPayload, to: r2.session, now: t0.addingTimeInterval(4)))
        #expect(r3.session.focus == "Updating token refresh logic")
        #expect(r3.emittedAlertKind == .progress)

        // 4. PreToolUse: ask_question -> pendingAction
        let askPayload: [String: Any] = [
            "conversationId": "conv-123",
            "hookEventName": "PreToolUse",
            "toolCall": [
                "id": "call-ask",
                "name": "ask_question",
                "args": [
                    "questions": [
                        ["question": "Use RS256 or HS256 for signing?", "options": ["RS256", "HS256"]]
                    ]
                ]
            ]
        ]
        let r4 = try #require(HookPayloadParser.apply(payload: askPayload, to: r3.session, now: t0.addingTimeInterval(6)))
        #expect(r4.session.status == .waitingForInput)
        #expect(r4.session.pendingAction?.kind == .question)
        #expect(r4.session.pendingAction?.detail.contains("RS256") == true)
        #expect(r4.emittedAlertKind == .pendingAction)

        // 5. PostToolUse: ask_question answered -> back to running
        let postAskPayload: [String: Any] = [
            "conversationId": "conv-123",
            "hookEventName": "PostToolUse",
            "toolCall": ["id": "call-ask", "name": "ask_question", "args": [:]]
        ]
        let r5 = try #require(HookPayloadParser.apply(payload: postAskPayload, to: r4.session, now: t0.addingTimeInterval(12)))
        #expect(r5.session.status == .running)
        #expect(r5.session.pendingAction == nil)

        // 6. PreToolUse: run_command with BypassSandbox stays .running initially (no instant false approval popup)
        let cmdPayload: [String: Any] = [
            "conversationId": "conv-123",
            "hookEventName": "PreToolUse",
            "toolCall": [
                "id": "call-cmd",
                "name": "run_command",
                "args": [
                    "CommandLine": "curl https://example.com",
                    "BypassSandbox": true,
                    "WaitMsBeforeAsync": 10000,
                    "toolSummary": "Fetch remote schema"
                ]
            ]
        ]
        let r6 = try #require(HookPayloadParser.apply(payload: cmdPayload, to: r5.session, now: t0.addingTimeInterval(15)))
        #expect(r6.session.status == .running)
        #expect(r6.session.activeToolLikelyNeedsApproval == true)
        #expect(r6.session.activeToolExpectedRunSeconds == 10.0)
        #expect(r6.session.pendingAction == nil)
        #expect(r6.emittedAlertKind == nil)

        // 7. Stop with NO_TOOL_CALL -> completed
        let stopPayload: [String: Any] = [
            "conversationId": "conv-123",
            "hookEventName": "Stop",
            "terminationReason": "NO_TOOL_CALL",
            "fullyIdle": true
        ]
        let r7 = try #require(HookPayloadParser.apply(payload: stopPayload, to: r5.session, now: t0.addingTimeInterval(25)))
        #expect(r7.session.status == .completed)
        #expect(r7.emittedAlertKind == .completed)
    }

    @Test("HookPayloadParser detects plan review RequestFeedback and Stop ERROR")
    func planReviewAndErrorHandling() throws {
        let now = Date()
        let writePlanPayload: [String: Any] = [
            "conversationId": "conv-plan",
            "hookEventName": "PreToolUse",
            "toolCall": [
                "id": "call-plan",
                "name": "write_file",
                "args": [
                    "Path": "/tmp/implementation_plan.md",
                    "ArtifactMetadata": [
                        "RequestFeedback": true,
                        "Summary": "Database migration plan ready for review",
                        "UserFacing": true
                    ]
                ]
            ]
        ]
        let r1 = try #require(HookPayloadParser.apply(payload: writePlanPayload, to: nil, now: now))
        #expect(r1.session.status == .waitingForInput)
        #expect(r1.session.pendingAction?.kind == .planReview)

        // Stop after RequestFeedback should preserve waitingForInput!
        let stopAfterPlan: [String: Any] = [
            "conversationId": "conv-plan",
            "hookEventName": "Stop",
            "terminationReason": "NO_TOOL_CALL"
        ]
        let r2 = try #require(HookPayloadParser.apply(payload: stopAfterPlan, to: r1.session, now: now.addingTimeInterval(1)))
        #expect(r2.session.status == .waitingForInput)
        #expect(r2.emittedAlertKind == .pendingAction)

        // Error stop
        let errStop: [String: Any] = [
            "conversationId": "conv-err",
            "hookEventName": "Stop",
            "terminationReason": "ERROR",
            "error": "Model API rate limit exceeded"
        ]
        let r3 = try #require(HookPayloadParser.apply(payload: errStop, to: nil, now: now))
        #expect(r3.session.status == .error)
        #expect(r3.emittedAlertKind == .error)
        #expect(r3.session.lastError?.contains("rate limit") == true)
    }

    @Test("TranscriptParser handles Antigravity transcript.jsonl double-encoded tool args")
    func transcriptParsing() throws {
        let lines = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-11T06:38:22Z","content":"<USER_REQUEST>\n开发一个 mac 端灵动岛程序\n</USER_REQUEST>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T06:38:25Z","model":"gemini-4-neon-high","tool_calls":[{"name":"update_focus","args":{"focus":"\"Building Dynamic Island UI\""}},{"name":"update_steps","args":{"steps":"[{\"status\":\"done\",\"title\":\"Scaffold\"},{\"status\":\"in_progress\",\"title\":\"Build UI\"}]"}}]}"#,
            #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-11T06:38:26Z","content":"OK"}"#,
            #"{"step_index":3,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-11T06:38:26Z","content":"OK"}"#,
            #"{"step_index":4,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T06:38:30Z","model":"gemini-4-neon-high","content":"请问你更偏好哪种模式？","tool_calls":[{"name":"ask_question","args":{"questions":"[{\"question\":\"灵动岛显示形态偏好？\",\"options\":[\"常驻\",\"仅通知\"]}]"}}]}"#
        ]
        let data = Data(lines.joined(separator: "\n").utf8)
        let refNow = ISO8601DateFormatter().date(from: "2026-12-11T06:38:35Z")!

        let parsed = try #require(
            TranscriptParser.parse(
                data: data,
                conversationId: "conv-transcript",
                transcriptPath: "/tmp/transcript.jsonl",
                fileModifiedAt: refNow,
                now: refNow
            )
        )

        #expect(parsed.title == "开发一个 mac 端灵动岛程序")
        #expect(parsed.focus == "Building Dynamic Island UI")
        #expect(parsed.steps.count == 2)
        #expect(parsed.completedStepsCount == 1)
        #expect(parsed.status == .waitingForInput)
        #expect(parsed.pendingAction?.kind == .question)
        #expect(parsed.pendingAction?.detail == "灵动岛显示形态偏好？")
    }

    @Test("HookInstaller merges safely without clobbering existing hooks and uninstalls cleanly")
    func hookInstallerPreservesExistingHooks() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-island-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let hooksURL = tmpDir.appendingPathComponent("hooks.json")
        let fakeBin = tmpDir.appendingPathComponent("agy-island-hook")
        try Data("#!/bin/sh\necho '{}'\n".utf8).write(to: fakeBin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBin.path)

        // Seed an unrelated user hook
        let existing: [String: Any] = [
            "my-linter": [
                "PostToolUse": [
                    ["matcher": "edit_file", "hooks": [["type": "command", "command": "./lint.sh"]]]
                ]
            ]
        ]
        let existingData = try JSONSerialization.data(withJSONObject: existing, options: [.prettyPrinted])
        try existingData.write(to: hooksURL)

        // Install
        let installedPath = try HookInstaller.install(
            sourceBinaryURL: fakeBin,
            destinationBinaryURL: fakeBin,
            hooksConfigURL: hooksURL
        )
        #expect(installedPath == fakeBin.path)

        let statusAfterInstall = HookInstaller.status(
            hooksConfigURL: hooksURL,
            expectedBinaryPath: fakeBin.path
        )
        #expect(statusAfterInstall.isInstalled)

        // Verify both hooks coexist and PreToolUse is NOT registered (never blocks tool permissions)
        let mergedData = try Data(contentsOf: hooksURL)
        let merged = try #require(JSONSerialization.jsonObject(with: mergedData) as? [String: Any])
        #expect(merged["my-linter"] != nil)
        let islandSpec = try #require(merged[SharedPaths.hookNameKey] as? [String: Any])
        #expect(islandSpec["PreToolUse"] == nil)
        #expect(islandSpec["PostToolUse"] != nil)
        #expect(islandSpec["Stop"] != nil)

        // Uninstall
        try HookInstaller.uninstall(hooksConfigURL: hooksURL, removeBinaryAt: nil)
        let afterUninstallData = try Data(contentsOf: hooksURL)
        let afterUninstall = try #require(JSONSerialization.jsonObject(with: afterUninstallData) as? [String: Any])
        #expect(afterUninstall["my-linter"] != nil)
        #expect(afterUninstall[SharedPaths.hookNameKey] == nil)
    }

    @Test("MenuBarLayoutCalculator adapts compact pill to notch and non-notch menu bar geometry")
    func menuBarLayoutAdaptation() throws {
        // 1. Notch 14" MacBook Pro (1512x982, notch 184x37)
        let notchMetrics = ScreenMetrics(
            screenId: "display-1",
            localizedName: "Built-in Retina Display",
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945),
            hasNotch: true,
            notchWidth: 184,
            notchHeight: 37,
            leftMenuAreaWidth: 664,
            rightMenuAreaWidth: 664
        )
        let notchCompact = MenuBarLayoutCalculator.compactLayout(
            for: notchMetrics,
            hasActiveSessions: true,
            widthMode: .compact
        )
        let notchAdaptive = MenuBarLayoutCalculator.compactLayout(
            for: notchMetrics,
            hasActiveSessions: true,
            widthMode: .adaptive
        )
        let notchWide = MenuBarLayoutCalculator.compactLayout(
            for: notchMetrics,
            hasActiveSessions: true,
            widthMode: .wide
        )
        #expect(notchAdaptive.isFlushTop == true)
        #expect(notchAdaptive.topInset == 0)
        #expect(notchAdaptive.height == 37)
        #expect(notchCompact.width < notchAdaptive.width)
        #expect(notchAdaptive.width < notchWide.width)
        #expect(notchWide.notchWingWidth <= 118)

        // 2. Non-notch external 2K monitor (2560x1440, 25pt menu bar)
        let externalMetrics = ScreenMetrics(
            screenId: "display-2",
            localizedName: "Studio Display",
            frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415),
            hasNotch: false,
            notchWidth: 0,
            notchHeight: 0,
            leftMenuAreaWidth: 920,
            rightMenuAreaWidth: 716
        )
        let extAdaptive = MenuBarLayoutCalculator.compactLayout(
            for: externalMetrics,
            hasActiveSessions: true,
            widthMode: .adaptive
        )
        #expect(extAdaptive.isFlushTop == false)
        // Fits completely inside the 25pt menu bar height!
        #expect(extAdaptive.height + extAdaptive.topInset * 2 <= 25)
        #expect(extAdaptive.width <= 380)

        // 3. Backward-compatible AppSettings decoding from legacy JSON without new fields
        let legacyJSON = #"{"displayMode":"alwaysVisible","screenPreference":"builtInOrPrimary","notifyPending":true,"notifyCompleted":true,"notifyError":true,"notifyProgress":false,"playSound":true,"soundName":"Glass","approvalWaitSeconds":8,"autoCollapseSeconds":5,"showSystemNotifications":true}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.menuBarWidthMode == .adaptive)
        #expect(decoded.fixedScreenId == nil)
        #expect(decoded.notifyStalledTools == false)
        #expect(decoded.notifyProgress == false)
        #expect(decoded.multiTaskRotateSeconds == 5.0)
    }

    @Test("TranscriptParser does not falsely flag normal commands or long LLM thinking as waiting for approval")
    func noFalseApprovalAlerts() throws {
        // LLM started thinking 30s ago, just flushed a normal run_command 2s ago
        let line = #"{"step_index":10,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T09:14:00Z","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"ditto a b\"","toolSummary":"\"Update AntigravityIsland.app\""}}]}"#
        let fileWrittenAt = ISO8601DateFormatter().date(from: "2026-12-11T09:14:28Z")!
        let now = ISO8601DateFormatter().date(from: "2026-12-11T09:14:30Z")!

        let normal = try #require(
            TranscriptParser.parse(
                data: Data(line.utf8),
                conversationId: "conv-no-false",
                transcriptPath: "/tmp/t.jsonl",
                fileModifiedAt: fileWrittenAt,
                options: .init(recentActivityWindow: 45, approvalWaitSeconds: 8, notifyStalledTools: false),
                now: now
            )
        )
        #expect(normal.status == .running)
        #expect(normal.pendingAction == nil)

        // BypassSandbox command flushed 2s ago should still be running (not yet past 8s threshold)
        let bypassLine = #"{"step_index":11,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T09:14:00Z","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"ditto a b\"","BypassSandbox":"true","toolSummary":"\"Update Applications\""}}]}"#
        let bypassFresh = try #require(
            TranscriptParser.parse(
                data: Data(bypassLine.utf8),
                conversationId: "conv-bypass",
                transcriptPath: "/tmp/t.jsonl",
                fileModifiedAt: fileWrittenAt,
                options: .init(recentActivityWindow: 45, approvalWaitSeconds: 8, notifyStalledTools: false),
                now: now
            )
        )
        #expect(bypassFresh.status == .running)
        #expect(bypassFresh.pendingAction == nil)

        // Same BypassSandbox command still sitting untouched 10s AFTER fileModifiedAt -> real approval wait!
        let bypassStale = try #require(
            TranscriptParser.parse(
                data: Data(bypassLine.utf8),
                conversationId: "conv-bypass",
                transcriptPath: "/tmp/t.jsonl",
                fileModifiedAt: fileWrittenAt,
                options: .init(recentActivityWindow: 45, approvalWaitSeconds: 8, notifyStalledTools: false),
                now: fileWrittenAt.addingTimeInterval(10)
            )
        )
        #expect(bypassStale.status == .needsApproval)
        #expect(bypassStale.pendingAction?.kind == .toolApproval)

        // BypassSandbox command WITH WaitMsBeforeAsync=10000 must NOT falsely trigger at 11s while still in sync wait!
        let bypassWithWaitLine = #"{"step_index":12,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-11T09:14:00Z","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"git push\"","BypassSandbox":"true","WaitMsBeforeAsync":"10000","toolSummary":"\"Push README update\""}}]}"#
        let bypassStillRunning = try #require(
            TranscriptParser.parse(
                data: Data(bypassWithWaitLine.utf8),
                conversationId: "conv-bypass-wait",
                transcriptPath: "/tmp/t.jsonl",
                fileModifiedAt: fileWrittenAt,
                options: .init(recentActivityWindow: 45, approvalWaitSeconds: 8, notifyStalledTools: false),
                now: fileWrittenAt.addingTimeInterval(11)
            )
        )
        #expect(bypassStillRunning.status == .running)
        #expect(bypassStillRunning.pendingAction == nil)
        #expect(bypassStillRunning.activeToolExpectedRunSeconds == 10.0)

        // Past WaitMsBeforeAsync + 4s buffer (15s) -> genuinely waiting for approval
        let bypassActuallyBlocked = try #require(
            TranscriptParser.parse(
                data: Data(bypassWithWaitLine.utf8),
                conversationId: "conv-bypass-wait",
                transcriptPath: "/tmp/t.jsonl",
                fileModifiedAt: fileWrittenAt,
                options: .init(recentActivityWindow: 45, approvalWaitSeconds: 8, notifyStalledTools: false),
                now: fileWrittenAt.addingTimeInterval(15)
            )
        )
        #expect(bypassActuallyBlocked.status == .needsApproval)
        #expect(bypassActuallyBlocked.pendingAction?.kind == .toolApproval)
    }

    @Test("SessionState.displayStepNumber reflects 1-based active step rather than completed count")
    func displayStepNumberAccuracy() throws {
        let now = Date()
        // Running step 4 of 5 (steps 1-3 done, step 4 in_progress, step 5 pending)
        let payload: [String: Any] = [
            "conversationId": "conv-steps",
            "hookEventName": "PostToolUse",
            "toolCall": [
                "id": "call-steps-4",
                "name": "update_steps",
                "args": [
                    "steps": [
                        ["title": "Step 1", "status": "done"],
                        ["title": "Step 2", "status": "done"],
                        ["title": "Step 3", "status": "done"],
                        ["title": "Step 4", "status": "in_progress"],
                        ["title": "Step 5", "status": "pending"]
                    ]
                ]
            ]
        ]
        let result = try #require(HookPayloadParser.apply(payload: payload, to: nil, now: now))
        #expect(result.session.completedStepsCount == 3)
        #expect(result.session.displayStepNumber == 4)
        #expect(result.alertHeadline == "步骤进度 (4/5)")

        // Running step 1 of 3 (0 done, step 1 in_progress)
        var s1 = SessionState(id: "s1")
        s1.steps = [
            StepItem(index: 0, title: "First", status: .inProgress),
            StepItem(index: 1, title: "Second", status: .pending),
            StepItem(index: 2, title: "Third", status: .pending)
        ]
        #expect(s1.completedStepsCount == 0)
        #expect(s1.displayStepNumber == 1)

        // All 5 done -> displays 5
        var sDone = result.session
        sDone.steps = sDone.steps.map { StepItem(index: $0.index, title: $0.title, status: .done) }
        #expect(sDone.displayStepNumber == 5)
    }

    @Test("SessionState.compactTickerText includes session name, current command, and thinking/progress")
    func compactTickerAndThinking() throws {
        // 1. TranscriptParser captures thinking + multi-turn currentCommand
        let lines = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-14T06:00:00Z","content":"<USER_REQUEST>\n开发灵动岛应用\n</USER_REQUEST>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-14T06:00:05Z","content":"已完成初版"}"#,
            #"{"step_index":2,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-14T06:10:00Z","content":"<USER_REQUEST>\n修复关闭按钮和滚动显示\n</USER_REQUEST>"}"#,
            #"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-14T06:10:02Z","thinking":"Inspecting session dismissal logic and marquee layout.","tool_calls":[{"name":"read_file","args":{"Path":"\"/Users/zven/Projects/AgentIsland/Sources/SessionMonitor.swift\""}}]}"#
        ]
        let refNow = ISO8601DateFormatter().date(from: "2026-12-14T06:10:05Z")!
        let parsed = try #require(
            TranscriptParser.parse(
                data: Data(lines.joined(separator: "\n").utf8),
                conversationId: "conv-ticker",
                transcriptPath: "/tmp/transcript.jsonl",
                fileModifiedAt: refNow,
                now: refNow
            )
        )
        #expect(parsed.displaySessionName == "开发灵动岛应用")
        #expect(parsed.displayCurrentCommand == "修复关闭按钮和滚动显示")
        #expect(parsed.thinkingSummary == "Inspecting session dismissal logic and marquee layout.")
        #expect(parsed.compactTickerText.contains("开发灵动岛应用"))
        #expect(parsed.compactTickerText.contains("修复关闭按钮和滚动显示"))
        #expect(parsed.compactTickerText.contains("读取文件：SessionMonitor.swift"))

        // 2. When no focus/activeTool is set, compactTickerText falls back to thinking summary
        var thinkingOnly = parsed
        thinkingOnly.activeToolName = nil
        thinkingOnly.activeToolSummary = nil
        thinkingOnly.focus = nil
        #expect(thinkingOnly.compactTickerText == "开发灵动岛应用 · 修复关闭按钮和滚动显示 · 思考：Inspecting session dismissal logic and marquee layout.")

        // 3. Explicit sessionName from hook payload + Turn 1 command avoids duplication
        let hookPayload: [String: Any] = [
            "conversationId": "conv-hook-name",
            "hookEventName": "SessionStart",
            "conversationTitle": "支付网关重构",
            "workspacePaths": ["/Users/zven/Projects/checkout-service"],
            "lastUserInput": "补充集成测试"
        ]
        let hookResult = try #require(HookPayloadParser.apply(payload: hookPayload, to: nil, now: refNow))
        #expect(hookResult.session.displaySessionName == "支付网关重构")
        #expect(hookResult.session.displayCurrentCommand == "补充集成测试")
        #expect(hookResult.session.compactTickerText == "支付网关重构 · 补充集成测试 · 思考中…")

        // 4. Low-signal follow-up titles fall back to workspaceName instead of "再提交一个 commit"
        let noisySession = SessionState(
            id: "conv-noisy",
            title: "再提交一个 commit",
            currentCommand: "将更新提交一个 commit",
            workspaceName: "unloq-agent-platform",
            status: .completed
        )
        #expect(SessionState.isLowSignalFollowUpTitle("再提交一个 commit") == true)
        #expect(noisySession.displaySessionName == "unloq-agent-platform")
        #expect(noisySession.displayCurrentCommand == "将更新提交一个 commit")

        // 5. ConversationService/GetConversation response parsing (annotations.title > state.summary)
        let customTitleJSON = #"{"conversation":{"id":"c1","annotations":{"title":"IM 渠道双轨架构设计"},"state":{"summary":"Auto summary"}}}"#
        #expect(JSONHelpers.extractConversationTitle(from: Data(customTitleJSON.utf8)) == "IM 渠道双轨架构设计")

        let autoSummaryJSON = #"{"conversation":{"id":"c2","annotations":{"title":""},"state":{"summary":"AgentIsland Bug Fixes"}}}"#
        #expect(JSONHelpers.extractConversationTitle(from: Data(autoSummaryJSON.utf8)) == "AgentIsland Bug Fixes")
    }
}

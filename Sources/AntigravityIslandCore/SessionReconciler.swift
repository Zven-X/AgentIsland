import Foundation

public struct ReconcileInput: Sendable {
    public var hookSessions: [String: SessionState]
    public var transcriptSessions: [String: SessionState]
    public var demoSessions: [String: SessionState]
    public var dismissedWatermarks: [String: Date]
    public var previousSnapshots: [String: SessionState]
    public var seenFingerprints: [String]
    public var settings: AppSettings
    public var suppressAlerts: Bool
    public var now: Date

    public init(
        hookSessions: [String: SessionState] = [:],
        transcriptSessions: [String: SessionState] = [:],
        demoSessions: [String: SessionState] = [:],
        dismissedWatermarks: [String: Date] = [:],
        previousSnapshots: [String: SessionState] = [:],
        seenFingerprints: [String] = [],
        settings: AppSettings = .default,
        suppressAlerts: Bool = false,
        now: Date = Date()
    ) {
        self.hookSessions = hookSessions
        self.transcriptSessions = transcriptSessions
        self.demoSessions = demoSessions
        self.dismissedWatermarks = dismissedWatermarks
        self.previousSnapshots = previousSnapshots
        self.seenFingerprints = seenFingerprints
        self.settings = settings
        self.suppressAlerts = suppressAlerts
        self.now = now
    }
}

public struct ReconcileOutput: Sendable {
    public var sessions: [SessionState]
    public var emittedAlerts: [IslandAlert]
    public var updatedFingerprints: [String]
    public var remainingDismissedWatermarks: [String: Date]
    public var watermarksChanged: Bool

    public init(
        sessions: [SessionState],
        emittedAlerts: [IslandAlert],
        updatedFingerprints: [String],
        remainingDismissedWatermarks: [String: Date],
        watermarksChanged: Bool
    ) {
        self.sessions = sessions
        self.emittedAlerts = emittedAlerts
        self.updatedFingerprints = updatedFingerprints
        self.remainingDismissedWatermarks = remainingDismissedWatermarks
        self.watermarksChanged = watermarksChanged
    }
}

public enum SessionReconciler {
    /// Fallback timeout when a Stop hook was missed (e.g. user canceled/closed conversation).
    public static let staleRunningTimeout: TimeInterval = 180
    public static let maxFingerprintCount: Int = 512

    public static func reconcile(input: ReconcileInput) -> ReconcileOutput {
        let enabled = input.settings.enabledAgents
        let filteredHooks = input.hookSessions.filter { enabled.contains($0.value.agentKind) }
        let filteredTranscripts = input.transcriptSessions.filter { enabled.contains($0.value.agentKind) }
        // Never filter demoSessions by enabledAgents so interactive Demo mode always works.
        let demoSessions = input.demoSessions

        let allIds = Set(filteredHooks.keys)
            .union(filteredTranscripts.keys)
            .union(demoSessions.keys)

        var watermarks = input.dismissedWatermarks
        var watermarksChanged = false
        var mergedList: [SessionState] = []

        for id in allIds {
            if let watermark = watermarks[id] {
                let latestUpdate = max(
                    filteredHooks[id]?.updatedAt ?? .distantPast,
                    max(
                        filteredTranscripts[id]?.updatedAt ?? .distantPast,
                        demoSessions[id]?.updatedAt ?? .distantPast
                    )
                )
                if latestUpdate <= watermark {
                    continue
                }
                watermarks.removeValue(forKey: id)
                watermarksChanged = true
            }

            var merged: SessionState
            if let demo = demoSessions[id] {
                merged = demo
            } else if let hook = filteredHooks[id], let transcript = filteredTranscripts[id] {
                merged = merge(hook: hook, transcript: transcript, now: input.now)
            } else if let hook = filteredHooks[id] {
                merged = hook
            } else if let transcript = filteredTranscripts[id] {
                merged = transcript
            } else {
                continue
            }

            // Expire zombie `.running` sessions if Stop hook was missed
            if merged.source != .demo,
               merged.status == .running,
               input.now.timeIntervalSince(merged.updatedAt) > staleRunningTimeout {
                merged.status = merged.lastReplyPreview != nil ? .completed : .idle
                merged.activeToolName = nil
                merged.activeToolId = nil
                merged.activeToolSummary = nil
                merged.activeToolStartedAt = nil
                merged.activeToolLikelyNeedsApproval = false
                merged.activeToolExpectedRunSeconds = nil
                merged.pendingAction = nil
            }

            // Preserve user-cleared unreadAlert flags when nothing changed
            if let prev = input.previousSnapshots[id],
               merged.updatedAt == prev.updatedAt,
               merged.status == prev.status {
                merged.unreadAlert = prev.unreadAlert
            }

            mergedList.append(merged)
        }

        // Deterministic sort before alert detection
        mergedList.sort { lhs, rhs in
            if lhs.status.sortPriority != rhs.status.sortPriority {
                return lhs.status.sortPriority < rhs.status.sortPriority
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id < rhs.id
        }

        // Normalize bounded fingerprint cache (max 512, preserving order)
        var fingerprints: [String] = []
        var seenSet: Set<String> = []
        for fp in input.seenFingerprints {
            if seenSet.insert(fp).inserted {
                fingerprints.append(fp)
            }
        }
        trimFingerprints(&fingerprints, seenSet: &seenSet)

        var emittedAlerts: [IslandAlert] = []

        if input.suppressAlerts {
            for current in mergedList {
                if let fp = current.lastAlertFingerprint {
                    recordFingerprint(fp, into: &fingerprints, seenSet: &seenSet)
                }
            }
        } else {
            for current in mergedList {
                if let alert = detectAlert(
                    previous: input.previousSnapshots[current.id],
                    current: current,
                    settings: input.settings,
                    now: input.now,
                    fingerprints: &fingerprints,
                    seenSet: &seenSet
                ) {
                    emittedAlerts.append(alert)
                }
            }
        }

        return ReconcileOutput(
            sessions: mergedList,
            emittedAlerts: emittedAlerts,
            updatedFingerprints: fingerprints,
            remainingDismissedWatermarks: watermarks,
            watermarksChanged: watermarksChanged
        )
    }

    public static func merge(hook: SessionState, transcript: SessionState, now: Date = Date()) -> SessionState {
        var result = hook

        if !SessionState.isGenericTitle(transcript.title) && !transcript.title.isEmpty {
            result.title = transcript.title
        }
        if result.sessionName == nil, let name = transcript.sessionName {
            result.sessionName = name
        }
        if result.startedAt == nil {
            result.startedAt = transcript.startedAt
        }
        if result.hostAppName == nil {
            result.hostAppName = transcript.hostAppName
        }
        if result.tokenUsage == nil || (transcript.updatedAt >= hook.updatedAt && transcript.tokenUsage != nil) {
            result.tokenUsage = transcript.tokenUsage
        }
        if result.currentCommand == nil || (transcript.updatedAt >= hook.updatedAt && transcript.currentCommand != nil) {
            result.currentCommand = transcript.currentCommand
        }
        if result.thinkingSummary == nil || (transcript.updatedAt >= hook.updatedAt && transcript.thinkingSummary != nil) {
            result.thinkingSummary = transcript.thinkingSummary
        }
        if result.lastReplyPreview == nil || (transcript.updatedAt >= hook.updatedAt && transcript.lastReplyPreview != nil) {
            result.lastReplyPreview = transcript.lastReplyPreview
        }
        if result.modelName == nil {
            result.modelName = transcript.modelName
        }
        if result.workspacePath == nil {
            result.workspacePath = transcript.workspacePath
            result.workspaceName = transcript.workspaceName
        }
        if !transcript.steps.isEmpty && (result.steps.isEmpty || transcript.updatedAt > hook.updatedAt) {
            result.steps = transcript.steps
        }
        if transcript.focus != nil && (result.focus == nil || transcript.updatedAt > hook.updatedAt) {
            result.focus = transcript.focus
        }
        if result.transcriptPath == nil {
            result.transcriptPath = transcript.transcriptPath
        }

        let hookJustFinishedTool = ["PostToolUse", "PostInvocation", "AfterTool", "PostToolUseFailure"]
            .contains(hook.lastHookEvent ?? "")
        let transcriptIsFreshForInFlight = hookJustFinishedTool
            ? (transcript.updatedAt > hook.updatedAt.addingTimeInterval(1.0))
            : (transcript.updatedAt >= hook.updatedAt.addingTimeInterval(-1.0))

        if (transcript.status == .waitingForInput || transcript.status == .needsApproval),
           hook.status == .running,
           transcriptIsFreshForInFlight {
            result.status = transcript.status
            result.pendingAction = transcript.pendingAction
            result.activeToolName = transcript.activeToolName
            result.activeToolSummary = transcript.activeToolSummary
            result.activeToolStartedAt = transcript.activeToolStartedAt
            result.activeToolLikelyNeedsApproval = transcript.activeToolLikelyNeedsApproval
            result.activeToolExpectedRunSeconds = transcript.activeToolExpectedRunSeconds
            result.unreadAlert = true
            result.updatedAt = max(hook.updatedAt, transcript.updatedAt)
        } else if transcript.status == .running,
                  hook.status == .running,
                  result.activeToolName == nil,
                  transcript.activeToolName != nil,
                  transcriptIsFreshForInFlight {
            result.activeToolName = transcript.activeToolName
            result.activeToolSummary = transcript.activeToolSummary
            result.activeToolStartedAt = transcript.activeToolStartedAt
            result.activeToolLikelyNeedsApproval = transcript.activeToolLikelyNeedsApproval
            result.activeToolExpectedRunSeconds = transcript.activeToolExpectedRunSeconds
        } else if hook.status == .running,
                  (transcript.status == .completed || transcript.status == .idle),
                  now.timeIntervalSince(max(hook.updatedAt, transcript.updatedAt)) >= (transcript.status == .completed ? 5 : 120),
                  transcript.updatedAt >= hook.updatedAt.addingTimeInterval(-2) {
            result.status = transcript.status
            result.activeToolName = nil
            result.activeToolId = nil
            result.activeToolSummary = nil
            result.activeToolStartedAt = nil
            result.activeToolLikelyNeedsApproval = false
            result.activeToolExpectedRunSeconds = nil
            result.pendingAction = nil
            result.updatedAt = max(hook.updatedAt, transcript.updatedAt)
        } else if transcript.updatedAt.timeIntervalSince(hook.updatedAt) > 10 {
            result.status = transcript.status
            result.pendingAction = transcript.pendingAction ?? result.pendingAction
            result.updatedAt = transcript.updatedAt
        }

        return result
    }

    private static func recordFingerprint(
        _ fp: String,
        into fingerprints: inout [String],
        seenSet: inout Set<String>
    ) {
        if seenSet.insert(fp).inserted {
            fingerprints.append(fp)
            trimFingerprints(&fingerprints, seenSet: &seenSet)
        }
    }

    private static func trimFingerprints(
        _ fingerprints: inout [String],
        seenSet: inout Set<String>
    ) {
        if fingerprints.count > maxFingerprintCount {
            let overflow = fingerprints.count - maxFingerprintCount
            for i in 0..<overflow {
                seenSet.remove(fingerprints[i])
            }
            fingerprints.removeFirst(overflow)
        }
    }

    private static func detectAlert(
        previous: SessionState?,
        current: SessionState,
        settings: AppSettings,
        now: Date,
        fingerprints: inout [String],
        seenSet: inout Set<String>
    ) -> IslandAlert? {
        // 1. Check explicit fingerprint from hook / demo first
        if let fp = current.lastAlertFingerprint, !seenSet.contains(fp) {
            recordFingerprint(fp, into: &fingerprints, seenSet: &seenSet)

            if fp.hasPrefix("pending:") && settings.notifyPending {
                return IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .pendingAction,
                    headline: current.pendingAction?.title ?? "待处理事项",
                    detail: current.pendingAction?.detail ?? current.liveSubtitle,
                    timestamp: now,
                    agentKind: current.agentKind
                )
            }
            if fp.hasPrefix("error:") && settings.notifyError {
                return IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .error,
                    headline: "会话执行异常",
                    detail: current.lastError ?? current.liveSubtitle,
                    timestamp: now,
                    agentKind: current.agentKind
                )
            }
            if fp.hasPrefix("completed:") && settings.notifyCompleted {
                return IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .completed,
                    headline: "任务已完成",
                    detail: current.lastReplyPreview ?? current.focus ?? "有新回复等待查看",
                    timestamp: now,
                    agentKind: current.agentKind
                )
            }
            if fp.hasPrefix("progress:") && settings.notifyProgress {
                let detail = current.focus ?? current.currentInProgressStep?.title ?? "阶段进展已更新"
                let headline = !current.steps.isEmpty
                    ? "进展更新 (\(current.displayStepNumber)/\(current.steps.count))"
                    : "进展更新"
                return IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .progress,
                    headline: headline,
                    detail: detail,
                    timestamp: now,
                    agentKind: current.agentKind
                )
            }
        }

        // 2. Fallback transition detection (e.g. transcript-only mode)
        guard let previous else { return nil }

        if current.status != previous.status {
            if (current.status == .waitingForInput || current.status == .needsApproval) && settings.notifyPending {
                return IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .pendingAction,
                    headline: current.pendingAction?.title ?? "待处理事项",
                    detail: current.pendingAction?.detail ?? current.liveSubtitle,
                    timestamp: now,
                    agentKind: current.agentKind
                )
            } else if current.status == .completed && previous.status == .running && settings.notifyCompleted && now.timeIntervalSince(current.updatedAt) <= 60 {
                return IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .completed,
                    headline: "任务已完成",
                    detail: current.lastReplyPreview ?? current.focus ?? "回合已结束，可查看回复",
                    timestamp: now,
                    agentKind: current.agentKind
                )
            } else if current.status == .error && settings.notifyError {
                return IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .error,
                    headline: "执行出错",
                    detail: current.lastError ?? "会话中断，请检查详情",
                    timestamp: now,
                    agentKind: current.agentKind
                )
            }
        } else if settings.notifyProgress && current.status == .running {
            let focusChanged = current.focus != previous.focus && current.focus != nil
            let stepsAdvanced = current.displayStepNumber != previous.displayStepNumber
                || current.completedStepsCount != previous.completedStepsCount
            if focusChanged || stepsAdvanced {
                return IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .progress,
                    headline: stepsAdvanced && !current.steps.isEmpty
                        ? "步骤推进 (\(current.displayStepNumber)/\(current.steps.count))"
                        : "进展更新",
                    detail: current.focus ?? current.currentInProgressStep?.title ?? "状态已更新",
                    timestamp: now,
                    agentKind: current.agentKind
                )
            }
        }

        return nil
    }
}

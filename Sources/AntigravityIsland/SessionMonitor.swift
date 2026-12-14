import Foundation
import Observation
import Darwin
import AntigravityIslandCore

@MainActor
@Observable
final class SessionMonitor {
    var sessions: [SessionState] = []
    var activeToast: IslandAlert?
    var hookStatus: HookInstallStatus = .notInstalled
    var hookActionMessage: String?
    var lastRefreshAt: Date = Date()
    var tickCounter: Int = 0

    let settingsStore: SettingsStore

    private var hookSessionsById: [String: SessionState] = [:]
    private var transcriptSessionsById: [String: SessionState] = [:]
    private var demoSessionsById: [String: SessionState] = [:]
    private var dismissedWatermarks: [String: Date] = [:]
    private var seenAlertFingerprints: Set<String> = []
    private var previousSnapshotById: [String: SessionState] = [:]
    private var transcriptFileCache: [String: (mtime: Date, size: UInt64, session: SessionState)] = [:]
    private var hasCompletedInitialLoad = false

    private static let dismissedDefaultsKey = "com.antigravity.island.dismissedWatermarks"

    private var socketFD: Int32 = -1
    private var socketSource: DispatchSourceRead?
    private var dirFD: Int32 = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var distributedObserver: NSObjectProtocol?
    private var transcriptTimer: Timer?
    private var heartbeatTimer: Timer?
    private var toastDismissTask: Task<Void, Never>?
    private var demoTask: Task<Void, Never>?

    var onUrgentAlert: ((IslandAlert) -> Void)?
    var onToastChanged: ((IslandAlert?) -> Void)?
    var onSessionsChanged: (() -> Void)?

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
        try? SharedPaths.ensureDirectoriesExist()
        loadDismissedWatermarks()
        refreshHookStatus()
    }

    // MARK: - Computed Summaries

    var urgentSessions: [SessionState] {
        sessions.filter { $0.status.isUrgent }
    }

    var runningSessions: [SessionState] {
        sessions.filter { $0.status == .running }
    }

    var activeSessions: [SessionState] {
        sessions.filter { $0.status.isActive }
    }

    var unreadCount: Int {
        sessions.filter { $0.unreadAlert || $0.status.isUrgent }.count
    }

    /// All active or urgent sessions eligible for compact pill display & multi-task rotation.
    var compactActiveSessions: [SessionState] {
        sessions.filter { $0.status.isActive || $0.status.isUrgent }
    }

    /// Top priority active/urgent session to represent in compact pill mode.
    /// Returns nil when no task is running, waiting, or in error so the island returns to standby.
    var primarySession: SessionState? {
        compactActiveSessions.first
    }

    // MARK: - Lifecycle

    func start() {
        reloadHookSessions(suppressAlerts: true)
        scanTranscripts(suppressAlerts: true)
        rebuildMergedSessions(suppressAlerts: true)
        hasCompletedInitialLoad = true

        setupUnixSocketListener()
        setupDirectoryWatcher()
        setupDistributedNotificationListener()

        transcriptTimer?.invalidate()
        transcriptTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.scanTranscripts(suppressAlerts: false)
                self?.reloadHookSessions(suppressAlerts: false)
                self?.rebuildMergedSessions(suppressAlerts: false)
            }
        }

        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickHeartbeat()
            }
        }
    }

    func stop() {
        transcriptTimer?.invalidate()
        heartbeatTimer?.invalidate()
        toastDismissTask?.cancel()
        demoTask?.cancel()

        if let observer = distributedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            distributedObserver = nil
        }
        socketSource?.cancel()
        socketSource = nil
        if socketFD >= 0 {
            close(socketFD)
            socketFD = -1
            unlink(SharedPaths.notifySocketPath)
        }
        dirSource?.cancel()
        dirSource = nil
        if dirFD >= 0 {
            close(dirFD)
            dirFD = -1
        }
    }

    // MARK: - Instant IPC Listeners

    private func setupUnixSocketListener() {
        let path = SharedPaths.notifySocketPath
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }

        var flags = fcntl(fd, F_GETFL, 0)
        flags |= O_NONBLOCK
        _ = fcntl(fd, F_SETFL, flags)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard bytes.count <= maxLen else {
            close(fd)
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxLen + 1) { dest in
                for i in 0..<bytes.count { dest[i] = bytes[i] }
                dest[bytes.count] = 0
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            return
        }

        self.socketFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 512)
            while recv(fd, &buffer, buffer.count, 0) > 0 {}
            Task { @MainActor in
                self?.handleInstantHookWakeup()
            }
        }
        source.resume()
        self.socketSource = source
    }

    private func setupDirectoryWatcher() {
        try? SharedPaths.ensureDirectoriesExist()
        let fd = open(SharedPaths.sessionsDirectory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        self.dirFD = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.handleInstantHookWakeup()
            }
        }
        source.resume()
        self.dirSource = source
    }

    private func setupDistributedNotificationListener() {
        distributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: SharedPaths.distributedNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleInstantHookWakeup()
            }
        }
    }

    private func handleInstantHookWakeup() {
        reloadHookSessions(suppressAlerts: !hasCompletedInitialLoad)
        rebuildMergedSessions(suppressAlerts: !hasCompletedInitialLoad)
    }

    // MARK: - Loading & Scanning

    private func reloadHookSessions(suppressAlerts: Bool) {
        let loaded = SessionFileStore.loadAllSessions(maxAge: 12 * 3600)
        var nextMap: [String: SessionState] = [:]
        for session in loaded {
            nextMap[session.id] = session
        }
        self.hookSessionsById = nextMap
    }

    private func scanTranscripts(suppressAlerts: Bool) {
        let fm = FileManager.default
        let now = Date()
        let maxAge: TimeInterval = 8 * 3600
        let options = TranscriptParser.ParseOptions(
            recentActivityWindow: 45,
            approvalWaitSeconds: settingsStore.settings.approvalWaitSeconds,
            notifyStalledTools: settingsStore.settings.notifyStalledTools
        )

        var discovered: [String: SessionState] = [:]

        for brainDir in SharedPaths.brainDirectories {
            guard fm.fileExists(atPath: brainDir.path),
                  let subdirs = try? fm.contentsOfDirectory(
                      at: brainDir,
                      includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for convDir in subdirs {
                let transcriptURL = convDir
                    .appendingPathComponent(".system_generated", isDirectory: true)
                    .appendingPathComponent("logs", isDirectory: true)
                    .appendingPathComponent("transcript.jsonl")

                guard let attrs = try? fm.attributesOfItem(atPath: transcriptURL.path),
                      let mtime = attrs[.modificationDate] as? Date,
                      now.timeIntervalSince(mtime) <= maxAge else {
                    continue
                }

                let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                let convId = convDir.lastPathComponent
                let cacheKey = transcriptURL.path

                if let cached = transcriptFileCache[cacheKey],
                   cached.mtime == mtime,
                   cached.size == size {
                    // Re-evaluate time-based status if it was running/in-flight
                    var reused = cached.session
                    let elapsed = now.timeIntervalSince(reused.updatedAt)
                    let needsApprovalRecheck = (reused.activeToolLikelyNeedsApproval || options.notifyStalledTools)
                        && elapsed >= reused.effectiveApprovalWaitSeconds(baseThreshold: options.approvalWaitSeconds)
                    if reused.status == .running && (elapsed > options.recentActivityWindow || needsApprovalRecheck) {
                        if let reparsed = TranscriptParser.parse(
                            transcriptURL: transcriptURL,
                            conversationId: convId,
                            options: options,
                            now: now
                        ) {
                            reused = reparsed
                            transcriptFileCache[cacheKey] = (mtime, size, reparsed)
                        }
                    }
                    discovered[convId] = reused
                } else if let parsed = TranscriptParser.parse(
                    transcriptURL: transcriptURL,
                    conversationId: convId,
                    options: options,
                    now: now
                ) {
                    transcriptFileCache[cacheKey] = (mtime, size, parsed)
                    discovered[convId] = parsed
                }
            }
        }

        self.transcriptSessionsById = discovered
    }

    private func tickHeartbeat() {
        tickCounter &+= 1
        let now = Date()
        let threshold = settingsStore.settings.approvalWaitSeconds
        var mutated = false

        // Only promote permission-gated tools (or normal tools when user explicitly opts in to stalled alerts)
        for idx in sessions.indices {
            var s = sessions[idx]
            let eligible = s.activeToolLikelyNeedsApproval || settingsStore.settings.notifyStalledTools
            let requiredWait = s.activeToolLikelyNeedsApproval
                ? s.effectiveApprovalWaitSeconds(baseThreshold: threshold)
                : max(threshold, 15)
            if eligible,
               s.status == .running,
               let toolStarted = s.activeToolStartedAt,
               let toolName = s.activeToolName,
               now.timeIntervalSince(toolStarted) >= requiredWait,
               now.timeIntervalSince(toolStarted) < 600,
               !Self.nonApprovalTools.contains(toolName.lowercased()) {
                s.status = .needsApproval
                let detail = s.activeToolSummary ?? "正在等待 \(toolName) 执行确认"
                s.pendingAction = PendingAction(
                    kind: .toolApproval,
                    title: s.activeToolLikelyNeedsApproval ? "需要授权执行" : "工具执行耗时较长",
                    detail: detail,
                    toolName: toolName,
                    since: toolStarted
                )
                s.unreadAlert = true
                let fp = "pending:wait:\(s.id):\(s.activeToolId ?? toolName):\(Int(toolStarted.timeIntervalSince1970))"
                s.lastAlertFingerprint = fp
                sessions[idx] = s
                mutated = true

                if settingsStore.settings.notifyPending, !seenAlertFingerprints.contains(fp) {
                    seenAlertFingerprints.insert(fp)
                    let alert = IslandAlert(
                        sessionId: s.id,
                        sessionTitle: s.displaySessionName,
                        workspaceName: s.workspaceName,
                        kind: .pendingAction,
                        headline: "待审批 · \(toolName)",
                        detail: detail,
                        timestamp: now
                    )
                    dispatchAlert(alert)
                }
            }
        }

        if mutated {
            sortSessionsInPlace()
        }
    }

    private static let nonApprovalTools: Set<String> = [
        "update_focus", "update_steps", "read_file", "search_web",
        "invoke_subagent", "send_message", "schedule"
    ]

    /// Fallback timeout when a Stop hook was missed (e.g. user canceled/closed conversation).
    private static let staleRunningTimeout: TimeInterval = 180

    // MARK: - Merging & Change Detection

    private func rebuildMergedSessions(suppressAlerts: Bool) {
        let now = Date()
        let allIds = Set(hookSessionsById.keys)
            .union(transcriptSessionsById.keys)
            .union(demoSessionsById.keys)

        var mergedList: [SessionState] = []
        var watermarksChanged = false

        for id in allIds {
            if let watermark = dismissedWatermarks[id] {
                // Re-show only if genuinely updated after dismissal (new activity!)
                let latestUpdate = max(
                    hookSessionsById[id]?.updatedAt ?? .distantPast,
                    max(transcriptSessionsById[id]?.updatedAt ?? .distantPast, demoSessionsById[id]?.updatedAt ?? .distantPast)
                )
                if latestUpdate <= watermark {
                    continue
                }
                dismissedWatermarks.removeValue(forKey: id)
                watermarksChanged = true
            }

            var merged: SessionState
            if let demo = demoSessionsById[id] {
                merged = demo
            } else if let hook = hookSessionsById[id], let transcript = transcriptSessionsById[id] {
                merged = merge(hook: hook, transcript: transcript, now: now)
            } else if let hook = hookSessionsById[id] {
                merged = hook
            } else if let transcript = transcriptSessionsById[id] {
                merged = transcript
            } else {
                continue
            }

            // Expire zombie `.running` hook sessions if Stop hook was missed (e.g. user canceled or closed chat)
            if merged.source != .demo,
               merged.status == .running,
               now.timeIntervalSince(merged.updatedAt) > Self.staleRunningTimeout {
                merged.status = merged.lastReplyPreview != nil ? .completed : .idle
                merged.activeToolName = nil
                merged.activeToolId = nil
                merged.activeToolSummary = nil
                merged.activeToolStartedAt = nil
                merged.activeToolLikelyNeedsApproval = false
                merged.activeToolExpectedRunSeconds = nil
                merged.pendingAction = nil
            }

            mergedList.append(merged)
        }

        // Preserve user-cleared unreadAlert flags when nothing changed
        for idx in mergedList.indices {
            let id = mergedList[idx].id
            if let prev = previousSnapshotById[id] {
                if mergedList[idx].updatedAt == prev.updatedAt && mergedList[idx].status == prev.status {
                    mergedList[idx].unreadAlert = prev.unreadAlert
                }
            }
        }

        // Detect state transitions and emit alerts
        if !suppressAlerts {
            for current in mergedList {
                detectAndEmitAlert(previous: previousSnapshotById[current.id], current: current)
            }
        } else {
            // Seed seen fingerprints on initial boot so we don't spam historical sessions
            for current in mergedList {
                if let fp = current.lastAlertFingerprint {
                    seenAlertFingerprints.insert(fp)
                }
            }
        }

        let previousPrimaryId = primarySession?.id
        let previousCount = sessions.count

        if watermarksChanged {
            saveDismissedWatermarks()
        }

        self.sessions = mergedList
        sortSessionsInPlace()
        self.lastRefreshAt = Date()

        if primarySession?.id != previousPrimaryId || sessions.count != previousCount {
            onSessionsChanged?()
        }

        // Auto-dismiss pending-action toast if the underlying session is no longer waiting/needsApproval
        if let toast = activeToast, toast.kind == .pendingAction,
           let updated = self.sessions.first(where: { $0.id == toast.sessionId }),
           !updated.status.isUrgent {
            dismissToast()
        }

        var nextPrev: [String: SessionState] = [:]
        for s in self.sessions {
            nextPrev[s.id] = s
        }
        self.previousSnapshotById = nextPrev
    }

    private func merge(hook: SessionState, transcript: SessionState, now: Date = Date()) -> SessionState {
        // Hook is authoritative for realtime lifecycle state; transcript enriches title, reply preview, steps, focus.
        var result = hook
        // transcript.jsonl starts at step 0, so its title is always the true initial conversation topic,
        // whereas hook.title may come from a mid-conversation turn after dismissal/restart.
        if transcript.title != "Antigravity 会话", !transcript.title.isEmpty {
            result.title = transcript.title
        }
        if result.sessionName == nil, let name = transcript.sessionName {
            result.sessionName = name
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
        // Promote in-flight pending/approval states detected from transcript.jsonl (since PreToolUse is not hooked).
        // Never let a stale transcript resurrect an already-finished tool after PostToolUse / PostInvocation!
        let hookJustFinishedTool = (hook.lastHookEvent == "PostToolUse" || hook.lastHookEvent == "PostInvocation")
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
            // Transcript already settled (completed reply or prolonged inactivity) while Stop hook was missed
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

    private func sortSessionsInPlace() {
        sessions.sort { lhs, rhs in
            if lhs.status.sortPriority != rhs.status.sortPriority {
                return lhs.status.sortPriority < rhs.status.sortPriority
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func detectAndEmitAlert(previous: SessionState?, current: SessionState) {
        let cfg = settingsStore.settings

        // 1. Check explicit fingerprint from hook first
        if let fp = current.lastAlertFingerprint, !seenAlertFingerprints.contains(fp) {
            seenAlertFingerprints.insert(fp)

            if fp.hasPrefix("pending:") && cfg.notifyPending {
                let alert = IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .pendingAction,
                    headline: current.pendingAction?.title ?? "待处理事项",
                    detail: current.pendingAction?.detail ?? current.liveSubtitle
                )
                dispatchAlert(alert)
                return
            }
            if fp.hasPrefix("error:") && cfg.notifyError {
                let alert = IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .error,
                    headline: "会话执行异常",
                    detail: current.lastError ?? current.liveSubtitle
                )
                dispatchAlert(alert)
                return
            }
            if fp.hasPrefix("completed:") && cfg.notifyCompleted {
                let alert = IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .completed,
                    headline: "任务已完成",
                    detail: current.lastReplyPreview ?? current.focus ?? "有新回复等待查看"
                )
                dispatchAlert(alert)
                return
            }
            if fp.hasPrefix("progress:") && cfg.notifyProgress {
                let detail = current.focus ?? current.currentInProgressStep?.title ?? "阶段进展已更新"
                let headline: String
                if !current.steps.isEmpty {
                    headline = "进展更新 (\(current.displayStepNumber)/\(current.steps.count))"
                } else {
                    headline = "进展更新"
                }
                let alert = IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .progress,
                    headline: headline,
                    detail: detail
                )
                dispatchAlert(alert)
                return
            }
        }

        // 2. Fallback transition detection (e.g. transcript-only mode)
        guard let previous else { return }

        if current.status != previous.status {
            if (current.status == .waitingForInput || current.status == .needsApproval) && cfg.notifyPending {
                let alert = IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .pendingAction,
                    headline: current.pendingAction?.title ?? "待处理事项",
                    detail: current.pendingAction?.detail ?? current.liveSubtitle
                )
                dispatchAlert(alert)
            } else if current.status == .completed && previous.status == .running && cfg.notifyCompleted && Date().timeIntervalSince(current.updatedAt) <= 60 {
                let alert = IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .completed,
                    headline: "任务已完成",
                    detail: current.lastReplyPreview ?? current.focus ?? "回合已结束，可查看回复"
                )
                dispatchAlert(alert)
            } else if current.status == .error && cfg.notifyError {
                let alert = IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .error,
                    headline: "执行出错",
                    detail: current.lastError ?? "会话中断，请检查详情"
                )
                dispatchAlert(alert)
            }
        } else if cfg.notifyProgress && current.status == .running {
            let focusChanged = current.focus != previous.focus && current.focus != nil
            let stepsAdvanced = current.displayStepNumber != previous.displayStepNumber
                || current.completedStepsCount != previous.completedStepsCount
            if focusChanged || stepsAdvanced {
                let alert = IslandAlert(
                    sessionId: current.id,
                    sessionTitle: current.displaySessionName,
                    workspaceName: current.workspaceName,
                    kind: .progress,
                    headline: stepsAdvanced && !current.steps.isEmpty
                        ? "步骤推进 (\(current.displayStepNumber)/\(current.steps.count))"
                        : "进展更新",
                    detail: current.focus ?? current.currentInProgressStep?.title ?? "状态已更新"
                )
                dispatchAlert(alert)
            }
        }
    }

    func dispatchAlert(_ alert: IslandAlert) {
        activeToast = alert
        onToastChanged?(alert)
        onUrgentAlert?(alert)
        NotificationManager.shared.deliver(alert: alert, settings: settingsStore.settings)

        toastDismissTask?.cancel()
        let collapseDelay: Double
        switch alert.kind {
        case .progress:
            collapseDelay = max(3.0, settingsStore.settings.autoCollapseSeconds - 1.0)
        case .completed:
            collapseDelay = max(4.0, settingsStore.settings.autoCollapseSeconds)
        case .pendingAction, .error:
            // Keep urgent alerts visible longer before folding into compact amber/red badge
            collapseDelay = max(8.0, settingsStore.settings.autoCollapseSeconds + 4.0)
        }

        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(collapseDelay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self?.activeToast?.id == alert.id {
                    self?.activeToast = nil
                    self?.onToastChanged?(nil)
                }
            }
        }
    }

    // MARK: - User Actions

    func dismissToast() {
        toastDismissTask?.cancel()
        activeToast = nil
        onToastChanged?(nil)
    }

    func markRead(sessionId: String) {
        if let idx = sessions.firstIndex(where: { $0.id == sessionId }) {
            sessions[idx].unreadAlert = false
            previousSnapshotById[sessionId] = sessions[idx]
        }
        if var hook = hookSessionsById[sessionId] {
            hook.unreadAlert = false
            hookSessionsById[sessionId] = hook
            try? SessionFileStore.saveSession(hook)
        }
        if var demo = demoSessionsById[sessionId] {
            demo.unreadAlert = false
            demoSessionsById[sessionId] = demo
        }
        if activeToast?.sessionId == sessionId {
            dismissToast()
        }
    }

    func dismissSession(sessionId: String) {
        let existing = sessions.first(where: { $0.id == sessionId })
        let watermark = max(
            Date(),
            max(
                existing?.updatedAt ?? .distantPast,
                max(
                    hookSessionsById[sessionId]?.updatedAt ?? .distantPast,
                    max(transcriptSessionsById[sessionId]?.updatedAt ?? .distantPast, demoSessionsById[sessionId]?.updatedAt ?? .distantPast)
                )
            )
        )
        dismissedWatermarks[sessionId] = watermark
        saveDismissedWatermarks()

        demoSessionsById.removeValue(forKey: sessionId)
        if existing == nil || existing?.status == .completed || existing?.status == .idle {
            hookSessionsById.removeValue(forKey: sessionId)
            SessionFileStore.removeSessionFile(id: sessionId)
        }
        if activeToast?.sessionId == sessionId {
            dismissToast()
        }
        sessions.removeAll { $0.id == sessionId }
        onSessionsChanged?()
    }

    func clearCompletedSessions() {
        let now = Date()
        let toClear = sessions.filter { $0.status == .completed || $0.status == .idle }
        guard !toClear.isEmpty else { return }

        let clearedIds = Set(toClear.map(\.id))
        for s in toClear {
            let watermark = max(
                now,
                max(
                    s.updatedAt,
                    max(
                        hookSessionsById[s.id]?.updatedAt ?? .distantPast,
                        max(transcriptSessionsById[s.id]?.updatedAt ?? .distantPast, demoSessionsById[s.id]?.updatedAt ?? .distantPast)
                    )
                )
            )
            dismissedWatermarks[s.id] = watermark
            demoSessionsById.removeValue(forKey: s.id)
            hookSessionsById.removeValue(forKey: s.id)
            SessionFileStore.removeSessionFile(id: s.id)
        }
        saveDismissedWatermarks()

        if let toast = activeToast, clearedIds.contains(toast.sessionId) {
            dismissToast()
        }
        sessions.removeAll { clearedIds.contains($0.id) }
        onSessionsChanged?()
    }

    private func loadDismissedWatermarks() {
        guard let stored = UserDefaults.standard.dictionary(forKey: Self.dismissedDefaultsKey) as? [String: Double] else {
            return
        }
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        var restored: [String: Date] = [:]
        for (id, ts) in stored {
            let date = Date(timeIntervalSince1970: ts)
            if date > cutoff {
                restored[id] = date
            }
        }
        dismissedWatermarks = restored
    }

    private func saveDismissedWatermarks() {
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        var serialized: [String: Double] = [:]
        for (id, date) in dismissedWatermarks where date > cutoff {
            serialized[id] = date.timeIntervalSince1970
        }
        UserDefaults.standard.set(serialized, forKey: Self.dismissedDefaultsKey)
    }

    // MARK: - Hook Installation Management

    func refreshHookStatus() {
        hookStatus = HookInstaller.status()
    }

    func installHook() {
        do {
            let installedPath = try HookInstaller.install()
            refreshHookStatus()
            hookActionMessage = "已安装到 ~/.gemini/config/hooks.json (\(URL(fileURLWithPath: installedPath).lastPathComponent))"
        } catch {
            hookActionMessage = "安装失败：\(error.localizedDescription)"
            refreshHookStatus()
        }
    }

    func uninstallHook() {
        do {
            try HookInstaller.uninstall()
            refreshHookStatus()
            hookActionMessage = "已从 ~/.gemini/config/hooks.json 移除灵动岛 Hook"
        } catch {
            hookActionMessage = "卸载失败：\(error.localizedDescription)"
            refreshHookStatus()
        }
    }

    // MARK: - Interactive Demo Simulation

    func runDemoSimulation() {
        demoTask?.cancel()
        let demoId = "demo-session-preview"
        dismissedWatermarks.removeValue(forKey: demoId)
        saveDismissedWatermarks()

        demoTask = Task { [weak self] in
            guard let self else { return }
            let now = Date()

            // Stage 1: Running with steps
            let s1 = SessionState(
                id: demoId,
                title: "重构支付网关并补充集成测试",
                sessionName: "支付网关重构",
                currentCommand: "重构支付网关并补充集成测试",
                thinkingSummary: "梳理现有 Webhook 验签逻辑并设计幂等重试队列",
                workspacePath: "/Users/zven/Projects/checkout-service",
                workspaceName: "checkout-service",
                modelName: "Gemini 4",
                status: .running,
                focus: "正在分析现有 Stripe Webhook 验签逻辑",
                activeToolName: "read_file",
                activeToolSummary: "读取文件：WebhookHandler.swift",
                activeToolStartedAt: now,
                steps: [
                    StepItem(index: 0, title: "梳理 Webhook 验签代码", status: .done),
                    StepItem(index: 1, title: "重构幂等重试队列", status: .inProgress),
                    StepItem(index: 2, title: "运行全量单元测试", status: .pending)
                ],
                source: .demo,
                updatedAt: now,
                unreadAlert: false,
                lastAlertFingerprint: "progress:demo-1:\(Int(now.timeIntervalSince1970))"
            )
            demoSessionsById[demoId] = s1
            rebuildMergedSessions(suppressAlerts: false)

            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }

            // Stage 2: Pending Question
            let t2 = Date()
            var s2 = s1
            s2.status = .waitingForInput
            s2.focus = "等待你确认重试退避策略"
            s2.activeToolName = "ask_question"
            s2.activeToolSummary = "等待回答：是否启用指数退避最大 5 次重试？"
            s2.pendingAction = PendingAction(
                kind: .question,
                title: "Agent 等待你回答",
                detail: "检测到两种重试队列方案，是否启用指数退避（最大 5 次）并写入死信队列？",
                toolName: "ask_question",
                since: t2
            )
            s2.updatedAt = t2
            s2.unreadAlert = true
            s2.lastAlertFingerprint = "pending:demo-2:\(Int(t2.timeIntervalSince1970))"
            demoSessionsById[demoId] = s2
            rebuildMergedSessions(suppressAlerts: false)

            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }

            // Stage 3: Completed
            let t3 = Date()
            var s3 = s2
            s3.status = .completed
            s3.pendingAction = nil
            s3.activeToolName = nil
            s3.activeToolSummary = nil
            s3.focus = "已完成重构并通过 42 项测试"
            s3.steps = [
                StepItem(index: 0, title: "梳理 Webhook 验签代码", status: .done),
                StepItem(index: 1, title: "重构幂等重试队列", status: .done),
                StepItem(index: 2, title: "运行全量单元测试", status: .done)
            ]
            s3.lastReplyPreview = "已完成 Webhook 幂等重试改造，42 项集成测试全部通过，可随时审阅 diff。"
            s3.updatedAt = t3
            s3.unreadAlert = true
            s3.lastAlertFingerprint = "completed:demo-3:\(Int(t3.timeIntervalSince1970))"
            demoSessionsById[demoId] = s3
            rebuildMergedSessions(suppressAlerts: false)
        }
    }
}

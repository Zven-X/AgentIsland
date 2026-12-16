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
    var providerDiagnostics: [ProviderDiagnostics] = []

    let settingsStore: SettingsStore

    private let scanner = SessionScannerActor()

    private var hookSessionsById: [String: SessionState] = [:]
    private var transcriptSessionsById: [String: SessionState] = [:]
    private var demoSessionsById: [String: SessionState] = [:]
    private var dismissedWatermarks: [String: Date] = [:]
    private var seenFingerprints: [String] = []
    private var previousSnapshotById: [String: SessionState] = [:]
    private var hasCompletedInitialLoad = false

    // Single-flight scan coordinator state (prevents overlapping/out-of-order updates)
    private var isScanning = false
    private var pendingRescan = false
    private var pendingIncludeTranscripts = false
    private var pendingSuppressAlerts = true
    private var scanGeneration: UInt64 = 0
    private var latestAppliedGeneration: UInt64 = 0
    private var scanTask: Task<Void, Never>?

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
        // Initial scan executes completely off @MainActor and suppresses historical alert spam.
        requestScan(includeTranscripts: true, suppressAlerts: true)

        setupUnixSocketListener()
        setupDirectoryWatcher()
        setupDistributedNotificationListener()

        transcriptTimer?.invalidate()
        transcriptTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.requestScan(includeTranscripts: true, suppressAlerts: false)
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
        transcriptTimer = nil
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        scanTask?.cancel()
        scanTask = nil
        toastDismissTask?.cancel()
        toastDismissTask = nil
        demoTask?.cancel()
        demoTask = nil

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
        requestScan(includeTranscripts: false, suppressAlerts: !hasCompletedInitialLoad)
    }

    // MARK: - Single-Flight Background Scanning

    func triggerImmediateScan() {
        requestScan(includeTranscripts: true, suppressAlerts: !hasCompletedInitialLoad)
    }

    private func requestScan(includeTranscripts: Bool, suppressAlerts: Bool) {
        if isScanning {
            pendingRescan = true
            pendingIncludeTranscripts = pendingIncludeTranscripts || includeTranscripts
            pendingSuppressAlerts = pendingSuppressAlerts && suppressAlerts
            return
        }

        isScanning = true
        scanGeneration &+= 1
        let generation = scanGeneration
        let enabledAgents = settingsStore.settings.enabledAgents
        let parseOptions = TranscriptParser.ParseOptions(
            recentActivityWindow: 45,
            approvalWaitSeconds: settingsStore.settings.approvalWaitSeconds,
            notifyStalledTools: settingsStore.settings.notifyStalledTools
        )
        let effectiveSuppress = suppressAlerts || !hasCompletedInitialLoad

        scanTask = Task { [weak self, scanner] in
            if includeTranscripts {
                let result = await scanner.scanAll(
                    enabledAgents: enabledAgents,
                    parseOptions: parseOptions,
                    hookMaxAge: 12 * 3600,
                    transcriptMaxAge: 8 * 3600,
                    now: Date()
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.completeScan(
                        generation: generation,
                        hookSessions: result.hookSessions,
                        transcriptSessions: result.transcriptSessions,
                        diagnostics: result.diagnostics,
                        suppressAlerts: effectiveSuppress
                    )
                }
            } else {
                let hookSessions = await scanner.loadHookSessionsOnly(
                    maxAge: 12 * 3600,
                    now: Date()
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self?.completeScan(
                        generation: generation,
                        hookSessions: hookSessions,
                        transcriptSessions: nil,
                        diagnostics: nil,
                        suppressAlerts: effectiveSuppress
                    )
                }
            }
        }
    }

    private func completeScan(
        generation: UInt64,
        hookSessions: [String: SessionState],
        transcriptSessions: [String: SessionState]?,
        diagnostics: [ProviderDiagnostics]?,
        suppressAlerts: Bool
    ) {
        if generation > latestAppliedGeneration {
            latestAppliedGeneration = generation
            hookSessionsById = hookSessions
            if let transcriptSessions {
                transcriptSessionsById = transcriptSessions
            }
            if let diagnostics {
                providerDiagnostics = diagnostics
            }
            reconcileAndPublish(suppressAlerts: suppressAlerts)
            if transcriptSessions != nil {
                hasCompletedInitialLoad = true
            }
        }

        isScanning = false
        if pendingRescan {
            let nextInclude = pendingIncludeTranscripts
            let nextSuppress = pendingSuppressAlerts
            pendingRescan = false
            pendingIncludeTranscripts = false
            pendingSuppressAlerts = true
            requestScan(includeTranscripts: nextInclude, suppressAlerts: nextSuppress)
        }
    }

    // MARK: - Heartbeat & Reconciliation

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
                previousSnapshotById[s.id] = s
                mutated = true

                if settingsStore.settings.notifyPending, !seenFingerprints.contains(fp) {
                    recordFingerprint(fp)
                    let alert = IslandAlert(
                        sessionId: s.id,
                        sessionTitle: s.displaySessionName,
                        workspaceName: s.workspaceName,
                        kind: .pendingAction,
                        headline: "待审批 · \(toolName)",
                        detail: detail,
                        timestamp: now,
                        agentKind: s.agentKind
                    )
                    dispatchAlert(alert)
                }
            }
        }

        if mutated {
            sortSessionsInPlace()
            onSessionsChanged?()
        }
    }

    private static let nonApprovalTools: Set<String> = [
        "update_focus", "update_steps", "read_file", "search_web",
        "invoke_subagent", "send_message", "schedule"
    ]

    private func recordFingerprint(_ fp: String) {
        if !seenFingerprints.contains(fp) {
            seenFingerprints.append(fp)
            if seenFingerprints.count > SessionReconciler.maxFingerprintCount {
                seenFingerprints.removeFirst(seenFingerprints.count - SessionReconciler.maxFingerprintCount)
            }
        }
    }

    private func reconcileAndPublish(suppressAlerts: Bool) {
        let now = Date()
        let input = ReconcileInput(
            hookSessions: hookSessionsById,
            transcriptSessions: transcriptSessionsById,
            demoSessions: demoSessionsById,
            dismissedWatermarks: dismissedWatermarks,
            previousSnapshots: previousSnapshotById,
            seenFingerprints: seenFingerprints,
            settings: settingsStore.settings,
            suppressAlerts: suppressAlerts,
            now: now
        )
        let output = SessionReconciler.reconcile(input: input)

        seenFingerprints = output.updatedFingerprints
        if output.watermarksChanged {
            dismissedWatermarks = output.remainingDismissedWatermarks
            saveDismissedWatermarks()
        }

        let previousPrimaryId = primarySession?.id
        let previousCount = sessions.count
        let previousUrgentCount = urgentSessions.count
        let previousRunningCount = runningSessions.count

        self.sessions = output.sessions
        self.lastRefreshAt = now

        for alert in output.emittedAlerts {
            dispatchAlert(alert)
        }

        // Auto-dismiss pending-action toast if the underlying session is no longer urgent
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

        if primarySession?.id != previousPrimaryId
            || sessions.count != previousCount
            || urgentSessions.count != previousUrgentCount
            || runningSessions.count != previousRunningCount {
            onSessionsChanged?()
        }
    }

    private func sortSessionsInPlace() {
        sessions.sort { lhs, rhs in
            if lhs.status.sortPriority != rhs.status.sortPriority {
                return lhs.status.sortPriority < rhs.status.sortPriority
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id < rhs.id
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
            let hookSnapshot = hook
            Task { [scanner] in
                await scanner.saveHookSession(hookSnapshot)
            }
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
            Task { [scanner] in
                await scanner.removeHookSessionFile(id: sessionId)
            }
        }
        if activeToast?.sessionId == sessionId {
            dismissToast()
        }
        sessions.removeAll { $0.id == sessionId }
        previousSnapshotById.removeValue(forKey: sessionId)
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
            previousSnapshotById.removeValue(forKey: s.id)
        }
        saveDismissedWatermarks()

        Task { [scanner] in
            for id in clearedIds {
                await scanner.removeHookSessionFile(id: id)
            }
        }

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

    // MARK: - Multi-Agent Interactive Demo Simulation

    func runDemoSimulation() {
        demoTask?.cancel()

        let demoAgyId = "demo-antigravity-preview"
        let demoClaudeId = "demo-claude-preview"
        let demoCodexId = "demo-codex-preview"
        let demoIds = [demoAgyId, demoClaudeId, demoCodexId]

        for id in demoIds {
            dismissedWatermarks.removeValue(forKey: id)
            demoSessionsById.removeValue(forKey: id)
        }
        saveDismissedWatermarks()

        demoTask = Task { [weak self] in
            guard let self else { return }
            let t1 = Date()
            let stamp = Int(t1.timeIntervalSince1970)

            // Stage 1: Three concurrent agents active (Antigravity running with steps + Claude Code + Codex CLI)
            let agy1 = SessionState(
                id: demoAgyId,
                title: "重构支付网关并补充集成测试",
                sessionName: "支付网关重构",
                currentCommand: "重构支付网关并补充集成测试",
                thinkingSummary: "梳理现有 Webhook 验签逻辑并设计幂等重试队列",
                workspacePath: "/Users/zven/Projects/checkout-service",
                workspaceName: "checkout-service",
                modelName: "Gemini 4",
                status: .running,
                focus: "正在重构 Webhook 幂等重试队列",
                activeToolName: "edit_file",
                activeToolSummary: "编辑文件：WebhookHandler.swift",
                activeToolStartedAt: t1,
                steps: [
                    StepItem(index: 0, title: "梳理 Webhook 验签代码", status: .done),
                    StepItem(index: 1, title: "重构幂等重试队列", status: .inProgress),
                    StepItem(index: 2, title: "运行全量单元测试", status: .pending)
                ],
                source: .demo,
                updatedAt: t1,
                unreadAlert: false,
                lastAlertFingerprint: "progress:demo-agy-1:\(stamp)",
                agentKind: .antigravity,
                startedAt: t1.addingTimeInterval(-24),
                hostAppName: "Antigravity"
            )

            let claude1 = SessionState(
                id: demoClaudeId,
                title: "排查 OAuth2 Token 刷新竞态",
                sessionName: "auth-gateway",
                currentCommand: "检查并发刷新导致的 401 失效问题",
                thinkingSummary: "对比单飞锁与 Redis 黑名单策略",
                workspacePath: "/Users/zven/Projects/auth-gateway",
                workspaceName: "auth-gateway",
                modelName: "Claude Sonnet 4",
                status: .running,
                focus: "正在分析 TokenRefreshCoordinator.ts",
                activeToolName: "Read",
                activeToolSummary: "读取 TokenRefreshCoordinator.ts",
                activeToolStartedAt: t1.addingTimeInterval(-6),
                steps: [
                    StepItem(index: 0, title: "定位并发刷新竞态", status: .done),
                    StepItem(index: 1, title: "制定滑动过期保护方案", status: .inProgress)
                ],
                source: .demo,
                updatedAt: t1.addingTimeInterval(-1),
                unreadAlert: false,
                agentKind: .claudeCode,
                startedAt: t1.addingTimeInterval(-42),
                tokenUsage: TokenUsage(inputTokens: 8400, outputTokens: 1650, cachedTokens: 3200, totalTokens: 13250),
                hostAppName: "Ghostty"
            )

            let codex1 = SessionState(
                id: demoCodexId,
                title: "修复账单对账任务并发冲突",
                sessionName: "billing-worker",
                currentCommand: "运行集成测试并生成 Token 统计报告",
                thinkingSummary: "验证分布式锁与幂等键覆盖率",
                workspacePath: "/Users/zven/Projects/billing-worker",
                workspaceName: "billing-worker",
                modelName: "o3-codex",
                status: .running,
                focus: "正在执行 cargo test --workspace",
                activeToolName: "shell",
                activeToolSummary: "执行 cargo test --workspace",
                activeToolStartedAt: t1.addingTimeInterval(-10),
                source: .demo,
                updatedAt: t1.addingTimeInterval(-2),
                unreadAlert: false,
                agentKind: .codex,
                startedAt: t1.addingTimeInterval(-65),
                tokenUsage: TokenUsage(inputTokens: 11200, outputTokens: 2800, cachedTokens: 4500, totalTokens: 18500),
                hostAppName: "iTerm2"
            )

            demoSessionsById[demoAgyId] = agy1
            demoSessionsById[demoClaudeId] = claude1
            demoSessionsById[demoCodexId] = codex1
            reconcileAndPublish(suppressAlerts: false)

            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }

            // Stage 2: Claude Code asks a question (waitingForInput) while Antigravity advances steps
            let t2 = Date()
            var agy2 = agy1
            agy2.focus = "正在运行全量单元测试"
            agy2.activeToolName = "run_command"
            agy2.activeToolSummary = "执行 swift test"
            agy2.steps = [
                StepItem(index: 0, title: "梳理 Webhook 验签代码", status: .done),
                StepItem(index: 1, title: "重构幂等重试队列", status: .done),
                StepItem(index: 2, title: "运行全量单元测试", status: .inProgress)
            ]
            agy2.updatedAt = t2

            var claude2 = claude1
            claude2.status = .waitingForInput
            claude2.focus = "等待你确认 Token 刷新策略"
            claude2.activeToolName = "AskUserQuestion"
            claude2.activeToolSummary = "等待回答：是否启用滑动过期并写入 Redis 黑名单？"
            claude2.activeToolLikelyNeedsApproval = true
            claude2.pendingAction = PendingAction(
                kind: .question,
                title: "Claude 等待你回答",
                detail: "检测到两种刷新防重入策略，是否启用单飞锁 + Redis 黑名单双保险？",
                toolName: "AskUserQuestion",
                since: t2
            )
            claude2.updatedAt = t2
            claude2.unreadAlert = true
            claude2.lastAlertFingerprint = "pending:demo-claude-2:\(stamp)"

            demoSessionsById[demoAgyId] = agy2
            demoSessionsById[demoClaudeId] = claude2
            reconcileAndPublish(suppressAlerts: false)

            try? await Task.sleep(for: .seconds(3.6))
            guard !Task.isCancelled else { return }

            // Stage 3: Codex CLI completes with token telemetry while Antigravity & Claude remain visible
            let t3 = Date()
            var codex3 = codex1
            codex3.status = .completed
            codex3.pendingAction = nil
            codex3.activeToolName = nil
            codex3.activeToolSummary = nil
            codex3.focus = "已完成账单对账修复并通过 42 项测试"
            codex3.lastReplyPreview = "已修复分布式锁续期竞争问题，42 项集成测试全部通过（耗时 1m 12s）。"
            codex3.tokenUsage = TokenUsage(
                inputTokens: 14800,
                outputTokens: 4200,
                cachedTokens: 6100,
                totalTokens: 25100
            )
            codex3.updatedAt = t3
            codex3.unreadAlert = true
            codex3.lastAlertFingerprint = "completed:demo-codex-3:\(stamp)"

            demoSessionsById[demoCodexId] = codex3
            reconcileAndPublish(suppressAlerts: false)

            // Hold completed multi-agent showcase, then cleanly restore normal state
            try? await Task.sleep(for: .seconds(6.5))
            guard !Task.isCancelled else { return }

            for id in demoIds {
                demoSessionsById.removeValue(forKey: id)
                previousSnapshotById.removeValue(forKey: id)
                dismissedWatermarks.removeValue(forKey: id)
            }
            saveDismissedWatermarks()
            if let toast = activeToast, demoIds.contains(toast.sessionId) {
                dismissToast()
            }
            reconcileAndPublish(suppressAlerts: true)
        }
    }
}

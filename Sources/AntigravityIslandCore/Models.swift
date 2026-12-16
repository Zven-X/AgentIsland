import Foundation

public enum SessionStatus: String, Codable, Sendable, Equatable {
    case running
    case waitingForInput
    case needsApproval
    case completed
    case error
    case idle

    public var displayTitle: String {
        switch self {
        case .running: return "运行中"
        case .waitingForInput: return "待处理"
        case .needsApproval: return "待审批"
        case .completed: return "已完成"
        case .error: return "执行出错"
        case .idle: return "空闲"
        }
    }

    public var isUrgent: Bool {
        self == .waitingForInput || self == .needsApproval || self == .error
    }

    public var isActive: Bool {
        self == .running || self == .waitingForInput || self == .needsApproval
    }

    /// Lower rank sorts higher in the Dynamic Island list.
    public var sortPriority: Int {
        switch self {
        case .error: return 0
        case .waitingForInput: return 1
        case .needsApproval: return 2
        case .running: return 3
        case .completed: return 4
        case .idle: return 5
        }
    }
}

public enum PendingActionKind: String, Codable, Sendable, Equatable {
    case question
    case planReview
    case toolApproval
    case error
}

public struct PendingAction: Codable, Sendable, Equatable {
    public var kind: PendingActionKind
    public var title: String
    public var detail: String
    public var toolName: String?
    public var since: Date

    public init(
        kind: PendingActionKind,
        title: String,
        detail: String,
        toolName: String? = nil,
        since: Date = Date()
    ) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.toolName = toolName
        self.since = since
    }
}

public enum StepStatus: String, Codable, Sendable, Equatable {
    case pending
    case inProgress = "in_progress"
    case done
    case skipped
    case failed
}

public struct StepItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(index)-\(title)" }
    public var index: Int
    public var title: String
    public var status: StepStatus

    public init(index: Int, title: String, status: StepStatus) {
        self.index = index
        self.title = title
        self.status = status
    }
}

public enum EventSource: String, Codable, Sendable, Equatable {
    case hook
    case transcript
    case demo
}

public enum AlertEventKind: String, Codable, Sendable, Equatable {
    case pendingAction
    case completed
    case error
    case progress
}

public struct IslandAlert: Sendable, Equatable, Identifiable {
    public var id: String
    public var sessionId: String
    public var sessionTitle: String
    public var workspaceName: String?
    public var kind: AlertEventKind
    public var headline: String
    public var detail: String
    public var timestamp: Date
    public var agentKind: AgentKind

    public init(
        id: String = UUID().uuidString,
        sessionId: String,
        sessionTitle: String,
        workspaceName: String? = nil,
        kind: AlertEventKind,
        headline: String,
        detail: String,
        timestamp: Date = Date(),
        agentKind: AgentKind = .antigravity
    ) {
        self.id = id
        self.sessionId = sessionId
        self.sessionTitle = sessionTitle
        self.workspaceName = workspaceName
        self.kind = kind
        self.headline = headline
        self.detail = detail
        self.timestamp = timestamp
        self.agentKind = agentKind
    }
}

public struct SessionState: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var sessionName: String?
    public var currentCommand: String?
    public var thinkingSummary: String?
    public var workspacePath: String?
    public var workspaceName: String?
    public var modelName: String?
    public var status: SessionStatus
    public var focus: String?
    public var activeToolName: String?
    public var activeToolId: String?
    public var activeToolSummary: String?
    public var activeToolStartedAt: Date?
    public var activeToolLikelyNeedsApproval: Bool
    public var activeToolExpectedRunSeconds: Double?
    public var steps: [StepItem]
    public var pendingAction: PendingAction?
    public var lastReplyPreview: String?
    public var lastError: String?
    public var lastHookEvent: String?
    public var terminationReason: String?
    public var transcriptPath: String?
    public var source: EventSource
    public var updatedAt: Date
    public var unreadAlert: Bool
    public var lastAlertFingerprint: String?
    public var agentKind: AgentKind
    public var startedAt: Date?
    public var tokenUsage: TokenUsage?
    public var hostAppName: String?

    public init(
        id: String,
        title: String = "Antigravity 会话",
        sessionName: String? = nil,
        currentCommand: String? = nil,
        thinkingSummary: String? = nil,
        workspacePath: String? = nil,
        workspaceName: String? = nil,
        modelName: String? = nil,
        status: SessionStatus = .idle,
        focus: String? = nil,
        activeToolName: String? = nil,
        activeToolId: String? = nil,
        activeToolSummary: String? = nil,
        activeToolStartedAt: Date? = nil,
        activeToolLikelyNeedsApproval: Bool = false,
        activeToolExpectedRunSeconds: Double? = nil,
        steps: [StepItem] = [],
        pendingAction: PendingAction? = nil,
        lastReplyPreview: String? = nil,
        lastError: String? = nil,
        lastHookEvent: String? = nil,
        terminationReason: String? = nil,
        transcriptPath: String? = nil,
        source: EventSource = .hook,
        updatedAt: Date = Date(),
        unreadAlert: Bool = false,
        lastAlertFingerprint: String? = nil,
        agentKind: AgentKind = .antigravity,
        startedAt: Date? = nil,
        tokenUsage: TokenUsage? = nil,
        hostAppName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sessionName = sessionName
        self.currentCommand = currentCommand
        self.thinkingSummary = thinkingSummary
        self.workspacePath = workspacePath
        self.workspaceName = workspaceName
        self.modelName = modelName
        self.status = status
        self.focus = focus
        self.activeToolName = activeToolName
        self.activeToolId = activeToolId
        self.activeToolSummary = activeToolSummary
        self.activeToolStartedAt = activeToolStartedAt
        self.activeToolLikelyNeedsApproval = activeToolLikelyNeedsApproval
        self.activeToolExpectedRunSeconds = activeToolExpectedRunSeconds
        self.steps = steps
        self.pendingAction = pendingAction
        self.lastReplyPreview = lastReplyPreview
        self.lastError = lastError
        self.lastHookEvent = lastHookEvent
        self.terminationReason = terminationReason
        self.transcriptPath = transcriptPath
        self.source = source
        self.updatedAt = updatedAt
        self.unreadAlert = unreadAlert
        self.lastAlertFingerprint = lastAlertFingerprint
        self.agentKind = agentKind
        self.startedAt = startedAt
        self.tokenUsage = tokenUsage
        self.hostAppName = hostAppName
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case sessionName
        case currentCommand
        case thinkingSummary
        case workspacePath
        case workspaceName
        case modelName
        case status
        case focus
        case activeToolName
        case activeToolId
        case activeToolSummary
        case activeToolStartedAt
        case activeToolLikelyNeedsApproval
        case activeToolExpectedRunSeconds
        case steps
        case pendingAction
        case lastReplyPreview
        case lastError
        case lastHookEvent
        case terminationReason
        case transcriptPath
        case source
        case updatedAt
        case unreadAlert
        case lastAlertFingerprint
        case agentKind
        case startedAt
        case tokenUsage
        case hostAppName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let agentKind = try c.decodeIfPresent(AgentKind.self, forKey: .agentKind) ?? .antigravity
        self.agentKind = agentKind
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? agentKind.defaultSessionTitle
        self.sessionName = try c.decodeIfPresent(String.self, forKey: .sessionName)
        self.currentCommand = try c.decodeIfPresent(String.self, forKey: .currentCommand)
        self.thinkingSummary = try c.decodeIfPresent(String.self, forKey: .thinkingSummary)
        self.workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        self.workspaceName = try c.decodeIfPresent(String.self, forKey: .workspaceName)
        self.modelName = try c.decodeIfPresent(String.self, forKey: .modelName)
        self.status = try c.decodeIfPresent(SessionStatus.self, forKey: .status) ?? .idle
        self.focus = try c.decodeIfPresent(String.self, forKey: .focus)
        self.activeToolName = try c.decodeIfPresent(String.self, forKey: .activeToolName)
        self.activeToolId = try c.decodeIfPresent(String.self, forKey: .activeToolId)
        self.activeToolSummary = try c.decodeIfPresent(String.self, forKey: .activeToolSummary)
        self.activeToolStartedAt = try c.decodeIfPresent(Date.self, forKey: .activeToolStartedAt)
        self.activeToolLikelyNeedsApproval = try c.decodeIfPresent(Bool.self, forKey: .activeToolLikelyNeedsApproval) ?? false
        self.activeToolExpectedRunSeconds = try c.decodeIfPresent(Double.self, forKey: .activeToolExpectedRunSeconds)
        self.steps = try c.decodeIfPresent([StepItem].self, forKey: .steps) ?? []
        self.pendingAction = try c.decodeIfPresent(PendingAction.self, forKey: .pendingAction)
        self.lastReplyPreview = try c.decodeIfPresent(String.self, forKey: .lastReplyPreview)
        self.lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        self.lastHookEvent = try c.decodeIfPresent(String.self, forKey: .lastHookEvent)
        self.terminationReason = try c.decodeIfPresent(String.self, forKey: .terminationReason)
        self.transcriptPath = try c.decodeIfPresent(String.self, forKey: .transcriptPath)
        self.source = try c.decodeIfPresent(EventSource.self, forKey: .source) ?? .hook
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.unreadAlert = try c.decodeIfPresent(Bool.self, forKey: .unreadAlert) ?? false
        self.lastAlertFingerprint = try c.decodeIfPresent(String.self, forKey: .lastAlertFingerprint)
        self.startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        self.tokenUsage = try c.decodeIfPresent(TokenUsage.self, forKey: .tokenUsage)
        self.hostAppName = try c.decodeIfPresent(String.self, forKey: .hostAppName)
    }

    public var completedStepsCount: Int {
        steps.filter { $0.status == .done }.count
    }

    /// 1-based step number currently being executed (e.g. step 4 when steps 1-3 are done and step 4 is in_progress).
    /// Falls back to finished steps count when no step is currently in progress.
    public var displayStepNumber: Int {
        if let current = currentInProgressStep {
            return current.index + 1
        }
        return steps.filter { $0.status == .done || $0.status == .skipped }.count
    }

    public func effectiveApprovalWaitSeconds(baseThreshold: TimeInterval) -> TimeInterval {
        if let expected = activeToolExpectedRunSeconds, expected > 0 {
            return max(baseThreshold, expected + 4.0)
        }
        return baseThreshold
    }

    public var progressFraction: Double? {
        guard !steps.isEmpty else { return nil }
        return Double(completedStepsCount) / Double(steps.count)
    }

    public var currentInProgressStep: StepItem? {
        steps.first(where: { $0.status == .inProgress })
    }

    public static func isGenericTitle(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "Antigravity 会话" || trimmed.hasSuffix("新会话") {
            return true
        }
        return AgentKind.allCases.contains { $0.defaultSessionTitle == trimmed }
    }

    /// Detects context-free short follow-up prompts (e.g. "继续", "再提交一个 commit") that make poor session titles
    /// when a workspace name is available as a cleaner identifier.
    public static func isLowSignalFollowUpTitle(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isGenericTitle(trimmed) { return true }
        let lower = trimmed.lowercased()
        let exactFollowUps: Set<String> = [
            "好", "好的", "可以", "行", "继续", "确认", "同意", "重试", "再来一次",
            "ok", "okay", "yes", "y", "go", "continue", "proceed", "retry",
            "commit", "push", "提交", "推送", "提交并推送"
        ]
        if exactFollowUps.contains(lower) { return true }

        // Short git/follow-up commands without feature context
        if trimmed.count <= 18 {
            let followUpSubstrings = [
                "提交一个 commit", "提交一下", "提交并推送", "推送一下", "再提交", "git push", "git commit"
            ]
            if followUpSubstrings.contains(where: { lower.contains($0) }) {
                return true
            }
        }
        return false
    }

    /// Displayable session name (会话名称): prefers explicit conversation title,
    /// then the initial topic title (when meaningful and different from the current turn command), then workspace name.
    public var displaySessionName: String {
        if let name = sessionName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCmd = currentCommand?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasWorkspace = workspaceName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false

        if !Self.isGenericTitle(cleanTitle),
           !(hasWorkspace && Self.isLowSignalFollowUpTitle(cleanTitle)),
           let cleanCmd, !cleanCmd.isEmpty, cleanTitle != cleanCmd {
            return cleanTitle
        }
        if let ws = workspaceName?.trimmingCharacters(in: .whitespacesAndNewlines), !ws.isEmpty {
            return ws
        }
        if !cleanTitle.isEmpty {
            return cleanTitle
        }
        return agentKind.defaultSessionTitle
    }

    /// Current user turn instruction (当前会话指令).
    public var displayCurrentCommand: String? {
        if let cmd = currentCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !cmd.isEmpty {
            return cmd
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !Self.isGenericTitle(cleanTitle) {
            return cleanTitle
        }
        return nil
    }

    /// Best one-line summary for thinking or task progress (思考 or 任务进程).
    public var liveProcessSummary: String {
        if let pending = pendingAction {
            if pending.detail.isEmpty {
                return pending.title
            }
            if pending.detail.contains(pending.title) {
                return pending.detail
            }
            return "\(pending.title)：\(pending.detail)"
        }
        if let focus, !focus.isEmpty {
            return focus
        }
        if let currentStep = currentInProgressStep {
            return currentStep.title
        }
        if let activeToolSummary, !activeToolSummary.isEmpty {
            return activeToolSummary
        }
        if let activeToolName, !activeToolName.isEmpty {
            return "正在执行 \(activeToolName)"
        }
        if let thinkingSummary, !thinkingSummary.isEmpty {
            return "思考：\(thinkingSummary)"
        }
        if status == .running {
            return "思考中…"
        }
        if let error = lastError, !error.isEmpty {
            return error
        }
        if let reply = lastReplyPreview, !reply.isEmpty {
            return reply
        }
        return status.displayTitle
    }

    /// Scrolling compact pill ticker: 会话名称 · 当前会话指令 · 思考 or 任务进程.
    public var compactTickerText: String {
        var parts: [String] = []
        let name = displaySessionName
        if !name.isEmpty {
            parts.append(name)
        }
        if let cmd = displayCurrentCommand, !cmd.isEmpty, cmd != name {
            parts.append(cmd)
        }
        let process = liveProcessSummary
        if !process.isEmpty, !parts.contains(process) {
            parts.append(process)
        }
        return parts.joined(separator: " · ")
    }

    /// Best one-line summary for compact/banner views.
    public var liveSubtitle: String {
        if let pending = pendingAction {
            return pending.detail.isEmpty ? pending.title : pending.detail
        }
        if let focus, !focus.isEmpty {
            return focus
        }
        if let currentStep = currentInProgressStep {
            return currentStep.title
        }
        if let activeToolSummary, !activeToolSummary.isEmpty {
            return activeToolSummary
        }
        if let activeToolName, !activeToolName.isEmpty {
            return "正在执行 \(activeToolName)"
        }
        if let thinkingSummary, !thinkingSummary.isEmpty {
            return "思考：\(thinkingSummary)"
        }
        if let error = lastError, !error.isEmpty {
            return error
        }
        if let reply = lastReplyPreview, !reply.isEmpty {
            return reply
        }
        return status.displayTitle
    }
}

public enum DisplayMode: String, Codable, CaseIterable, Sendable {
    case alwaysVisible = "alwaysVisible"
    case popupOnAlert = "popupOnAlert"

    public var title: String {
        switch self {
        case .alwaysVisible: return "常驻顶部药丸"
        case .popupOnAlert: return "仅进展/通知时弹出"
        }
    }

    public var shortTitle: String {
        switch self {
        case .alwaysVisible: return "常驻"
        case .popupOnAlert: return "仅通知"
        }
    }
}

public enum ScreenPreference: String, Codable, CaseIterable, Sendable {
    case builtInOrPrimary = "builtInOrPrimary"
    case activeCursor = "activeCursor"
    case fixedScreen = "fixedScreen"
    case allScreens = "allScreens"

    public var title: String {
        switch self {
        case .builtInOrPrimary: return "主屏 / 刘海屏"
        case .activeCursor: return "跟随鼠标屏幕"
        case .fixedScreen: return "固定指定屏幕"
        case .allScreens: return "所有屏幕同时停靠"
        }
    }

    public var shortTitle: String {
        switch self {
        case .builtInOrPrimary: return "主屏"
        case .activeCursor: return "跟随鼠标"
        case .fixedScreen: return "固定屏幕"
        case .allScreens: return "所有屏幕"
        }
    }
}

public enum MenuBarWidthMode: String, Codable, CaseIterable, Sendable {
    case compact = "compact"
    case adaptive = "adaptive"
    case wide = "wide"

    public var title: String {
        switch self {
        case .compact: return "紧凑"
        case .adaptive: return "自动适配"
        case .wide: return "宽松"
        }
    }

    /// Fraction of safe available menu bar space used in compact mode.
    public var widthScale: Double {
        switch self {
        case .compact: return 0.78
        case .adaptive: return 1.0
        case .wide: return 1.22
        }
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var displayMode: DisplayMode
    public var screenPreference: ScreenPreference
    public var fixedScreenId: String?
    public var fixedScreenName: String?
    public var menuBarWidthMode: MenuBarWidthMode
    public var notifyPending: Bool
    public var notifyStalledTools: Bool
    public var notifyCompleted: Bool
    public var notifyError: Bool
    public var notifyProgress: Bool
    public var playSound: Bool
    public var soundName: String
    public var approvalWaitSeconds: Double
    public var autoCollapseSeconds: Double
    public var multiTaskRotateSeconds: Double
    public var showSystemNotifications: Bool
    public var enabledAgents: Set<AgentKind>
    public var hoverToExpand: Bool
    public var showElapsedInCompact: Bool

    public static let availableSounds: [String] = [
        "Glass", "Ping", "Pop", "Hero", "Submarine", "Tink", "Purr", "Funk"
    ]

    public static let `default` = AppSettings(
        displayMode: .alwaysVisible,
        screenPreference: .builtInOrPrimary,
        fixedScreenId: nil,
        fixedScreenName: nil,
        menuBarWidthMode: .adaptive,
        notifyPending: true,
        notifyStalledTools: false,
        notifyCompleted: true,
        notifyError: true,
        notifyProgress: true,
        playSound: true,
        soundName: "Glass",
        approvalWaitSeconds: 12.0,
        autoCollapseSeconds: 5.0,
        multiTaskRotateSeconds: 5.0,
        showSystemNotifications: true,
        enabledAgents: Set(AgentKind.allCases),
        hoverToExpand: true,
        showElapsedInCompact: true
    )

    public init(
        displayMode: DisplayMode = .alwaysVisible,
        screenPreference: ScreenPreference = .builtInOrPrimary,
        fixedScreenId: String? = nil,
        fixedScreenName: String? = nil,
        menuBarWidthMode: MenuBarWidthMode = .adaptive,
        notifyPending: Bool = true,
        notifyStalledTools: Bool = false,
        notifyCompleted: Bool = true,
        notifyError: Bool = true,
        notifyProgress: Bool = true,
        playSound: Bool = true,
        soundName: String = "Glass",
        approvalWaitSeconds: Double = 12.0,
        autoCollapseSeconds: Double = 5.0,
        multiTaskRotateSeconds: Double = 5.0,
        showSystemNotifications: Bool = true,
        enabledAgents: Set<AgentKind> = Set(AgentKind.allCases),
        hoverToExpand: Bool = true,
        showElapsedInCompact: Bool = true
    ) {
        self.displayMode = displayMode
        self.screenPreference = screenPreference
        self.fixedScreenId = fixedScreenId
        self.fixedScreenName = fixedScreenName
        self.menuBarWidthMode = menuBarWidthMode
        self.notifyPending = notifyPending
        self.notifyStalledTools = notifyStalledTools
        self.notifyCompleted = notifyCompleted
        self.notifyError = notifyError
        self.notifyProgress = notifyProgress
        self.playSound = playSound
        self.soundName = soundName
        self.approvalWaitSeconds = approvalWaitSeconds
        self.autoCollapseSeconds = autoCollapseSeconds
        self.multiTaskRotateSeconds = multiTaskRotateSeconds
        self.showSystemNotifications = showSystemNotifications
        self.enabledAgents = enabledAgents
        self.hoverToExpand = hoverToExpand
        self.showElapsedInCompact = showElapsedInCompact
    }

    enum CodingKeys: String, CodingKey {
        case displayMode, screenPreference, fixedScreenId, fixedScreenName, menuBarWidthMode
        case notifyPending, notifyStalledTools, notifyCompleted, notifyError, notifyProgress
        case playSound, soundName, approvalWaitSeconds, autoCollapseSeconds, multiTaskRotateSeconds, showSystemNotifications
        case enabledAgents, hoverToExpand, showElapsedInCompact
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings.default
        self.displayMode = try c.decodeIfPresent(DisplayMode.self, forKey: .displayMode) ?? d.displayMode
        self.screenPreference = try c.decodeIfPresent(ScreenPreference.self, forKey: .screenPreference) ?? d.screenPreference
        self.fixedScreenId = try c.decodeIfPresent(String.self, forKey: .fixedScreenId)
        self.fixedScreenName = try c.decodeIfPresent(String.self, forKey: .fixedScreenName)
        self.menuBarWidthMode = try c.decodeIfPresent(MenuBarWidthMode.self, forKey: .menuBarWidthMode) ?? d.menuBarWidthMode
        self.notifyPending = try c.decodeIfPresent(Bool.self, forKey: .notifyPending) ?? d.notifyPending
        self.notifyStalledTools = try c.decodeIfPresent(Bool.self, forKey: .notifyStalledTools) ?? d.notifyStalledTools
        self.notifyCompleted = try c.decodeIfPresent(Bool.self, forKey: .notifyCompleted) ?? d.notifyCompleted
        self.notifyError = try c.decodeIfPresent(Bool.self, forKey: .notifyError) ?? d.notifyError
        self.notifyProgress = try c.decodeIfPresent(Bool.self, forKey: .notifyProgress) ?? d.notifyProgress
        self.playSound = try c.decodeIfPresent(Bool.self, forKey: .playSound) ?? d.playSound
        self.soundName = try c.decodeIfPresent(String.self, forKey: .soundName) ?? d.soundName
        self.approvalWaitSeconds = try c.decodeIfPresent(Double.self, forKey: .approvalWaitSeconds) ?? d.approvalWaitSeconds
        self.autoCollapseSeconds = try c.decodeIfPresent(Double.self, forKey: .autoCollapseSeconds) ?? d.autoCollapseSeconds
        self.multiTaskRotateSeconds = try c.decodeIfPresent(Double.self, forKey: .multiTaskRotateSeconds) ?? d.multiTaskRotateSeconds
        self.showSystemNotifications = try c.decodeIfPresent(Bool.self, forKey: .showSystemNotifications) ?? d.showSystemNotifications
        self.enabledAgents = try c.decodeIfPresent(Set<AgentKind>.self, forKey: .enabledAgents) ?? d.enabledAgents
        self.hoverToExpand = try c.decodeIfPresent(Bool.self, forKey: .hoverToExpand) ?? d.hoverToExpand
        self.showElapsedInCompact = try c.decodeIfPresent(Bool.self, forKey: .showElapsedInCompact) ?? d.showElapsedInCompact
    }
}

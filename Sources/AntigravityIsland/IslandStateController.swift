import AppKit
import Foundation
import Observation
import AntigravityIslandCore

enum IslandPresentation: Equatable {
    case hidden
    case compact
    case toast
    case expanded
    case settings
}

enum SessionFilter: String, CaseIterable {
    case all = "全部"
    case urgent = "待处理"
    case running = "运行中"
    case completed = "已完成"
}

extension ScreenMetrics {
    @MainActor
    static func detect(for screen: NSScreen) -> ScreenMetrics {
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let screenId = displayID != 0 ? "display-\(displayID)" : "screen-\(screen.localizedName)-\(Int(screen.frame.width))x\(Int(screen.frame.height))"
        let frame = screen.frame
        let visibleFrame = screen.visibleFrame
        let safeTop = screen.safeAreaInsets.top

        if safeTop > 0,
           let leftArea = screen.auxiliaryTopLeftArea,
           let rightArea = screen.auxiliaryTopRightArea {
            let computedNotchWidth = max(160, frame.width - leftArea.width - rightArea.width)
            return ScreenMetrics(
                screenId: screenId,
                localizedName: screen.localizedName,
                frame: frame,
                visibleFrame: visibleFrame,
                hasNotch: true,
                notchWidth: computedNotchWidth,
                notchHeight: safeTop,
                leftMenuAreaWidth: leftArea.width,
                rightMenuAreaWidth: rightArea.width
            )
        }

        return ScreenMetrics(
            screenId: screenId,
            localizedName: screen.localizedName,
            frame: frame,
            visibleFrame: visibleFrame,
            hasNotch: false,
            notchWidth: 0,
            notchHeight: 0,
            leftMenuAreaWidth: frame.width * 0.36,
            rightMenuAreaWidth: frame.width * 0.28
        )
    }
}

@MainActor
@Observable
final class IslandStateController {
    var activeExpandedScreenId: String? = nil
    var isSettingsOpen: Bool = false
    var isPinnedOpen: Bool = false
    var hoveredScreenId: String? = nil
    var selectedFilter: SessionFilter = .all

    /// All currently connected displays, kept fresh on screen topology changes.
    var availableScreens: [ScreenMetrics] = []
    /// Metrics for every screen currently hosting an island panel.
    var metricsByScreenId: [String: ScreenMetrics] = [:]

    let monitor: SessionMonitor
    let settingsStore: SettingsStore

    private var hoverExpandTask: Task<Void, Never>?
    private var hoverCollapseTask: Task<Void, Never>?

    var onLayoutChange: (() -> Void)?

    init(monitor: SessionMonitor, settingsStore: SettingsStore) {
        self.monitor = monitor
        self.settingsStore = settingsStore

        monitor.onToastChanged = { [weak self] _ in
            self?.onLayoutChange?()
        }
        monitor.onSessionsChanged = { [weak self] in
            self?.onLayoutChange?()
        }
    }

    var isAnyExpanded: Bool {
        activeExpandedScreenId != nil
    }

    var filteredSessions: [SessionState] {
        switch selectedFilter {
        case .all:
            return monitor.sessions
        case .urgent:
            return monitor.sessions.filter { $0.status.isUrgent }
        case .running:
            return monitor.sessions.filter { $0.status == .running }
        case .completed:
            return monitor.sessions.filter { $0.status == .completed || $0.status == .idle }
        }
    }

    var restingPresentation: IslandPresentation {
        if settingsStore.settings.displayMode == .alwaysVisible {
            return .compact
        }
        if monitor.activeToast != nil {
            return .toast
        }
        if !monitor.urgentSessions.isEmpty {
            return .compact
        }
        return .hidden
    }

    func metrics(for screenId: String) -> ScreenMetrics {
        if let m = metricsByScreenId[screenId] {
            return m
        }
        if let first = availableScreens.first {
            return first
        }
        return ScreenMetrics(
            screenId: screenId,
            localizedName: "Display",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
            hasNotch: false,
            notchWidth: 0,
            notchHeight: 0,
            leftMenuAreaWidth: 518,
            rightMenuAreaWidth: 403
        )
    }

    func presentation(for screenId: String) -> IslandPresentation {
        if activeExpandedScreenId == screenId {
            return isSettingsOpen ? .settings : .expanded
        }
        if monitor.activeToast != nil {
            return .toast
        }
        return restingPresentation
    }

    func compactLayout(for screenId: String) -> CompactPillLayout {
        let m = metrics(for: screenId)
        return MenuBarLayoutCalculator.compactLayout(
            for: m,
            hasActiveSessions: monitor.primarySession != nil,
            widthMode: settingsStore.settings.menuBarWidthMode
        )
    }

    func targetIslandSize(for screenId: String) -> CGSize {
        let m = metrics(for: screenId)
        let state = presentation(for: screenId)

        switch state {
        case .hidden:
            let c = compactLayout(for: screenId)
            return CGSize(width: c.width, height: c.height)
        case .compact:
            let c = compactLayout(for: screenId)
            return CGSize(width: c.width, height: c.height)
        case .toast:
            return MenuBarLayoutCalculator.clampedOverlaySize(
                desiredWidth: 408,
                desiredContentHeight: 92,
                metrics: m
            )
        case .expanded:
            let count = filteredSessions.count
            let contentHeight: CGFloat = count == 0 ? 250 : min(468, CGFloat(count) * 144 + 126)
            return MenuBarLayoutCalculator.clampedOverlaySize(
                desiredWidth: 444,
                desiredContentHeight: contentHeight,
                metrics: m
            )
        case .settings:
            return MenuBarLayoutCalculator.clampedOverlaySize(
                desiredWidth: 444,
                desiredContentHeight: 540,
                metrics: m
            )
        }
    }

    func topInset(for screenId: String) -> CGFloat {
        let m = metrics(for: screenId)
        let state = presentation(for: screenId)
        if state == .compact || state == .hidden {
            return compactLayout(for: screenId).topInset
        }
        return m.hasNotch ? 0 : 4
    }

    func preferredInteractionScreenId() -> String? {
        if let active = activeExpandedScreenId, metricsByScreenId[active] != nil {
            return active
        }
        let mouse = NSEvent.mouseLocation
        if let hovered = metricsByScreenId.values.first(where: { $0.frame.contains(mouse) }) {
            return hovered.screenId
        }
        return metricsByScreenId.keys.sorted().first ?? availableScreens.first?.screenId
    }

    // MARK: - Actions

    func refreshRestingState() {
        onLayoutChange?()
    }

    func selectFixedScreen(_ screen: ScreenMetrics) {
        settingsStore.settings.screenPreference = .fixedScreen
        settingsStore.settings.fixedScreenId = screen.screenId
        settingsStore.settings.fixedScreenName = screen.localizedName
        onLayoutChange?()
    }

    func setScreenPreference(_ pref: ScreenPreference) {
        settingsStore.settings.screenPreference = pref
        if pref == .fixedScreen && settingsStore.settings.fixedScreenId == nil,
           let fallback = availableScreens.first {
            settingsStore.settings.fixedScreenId = fallback.screenId
            settingsStore.settings.fixedScreenName = fallback.localizedName
        }
        onLayoutChange?()
    }

    func toggleExpanded(on screenId: String? = nil) {
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        let targetId = screenId ?? preferredInteractionScreenId()
        guard let targetId else { return }

        if activeExpandedScreenId == targetId {
            isPinnedOpen = false
            isSettingsOpen = false
            activeExpandedScreenId = nil
        } else {
            isSettingsOpen = false
            activeExpandedScreenId = targetId
        }
        onLayoutChange?()
    }

    func openExpanded(on screenId: String? = nil, pin: Bool = false) {
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        guard let targetId = screenId ?? preferredInteractionScreenId() else { return }
        if pin { isPinnedOpen = true }
        isSettingsOpen = false
        activeExpandedScreenId = targetId
        onLayoutChange?()
    }

    func openSettings(on screenId: String? = nil) {
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        guard let targetId = screenId ?? preferredInteractionScreenId() else { return }
        isPinnedOpen = true
        activeExpandedScreenId = targetId
        isSettingsOpen = true
        onLayoutChange?()
    }

    func closeSettings() {
        isSettingsOpen = false
        onLayoutChange?()
    }

    func collapseNow() {
        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()
        isPinnedOpen = false
        isSettingsOpen = false
        hoveredScreenId = nil
        activeExpandedScreenId = nil
        onLayoutChange?()
    }

    func handleMouseEntered(screenId: String) {
        hoveredScreenId = screenId
        hoverCollapseTask?.cancel()

        let state = presentation(for: screenId)
        guard state == .compact else { return }

        hoverExpandTask?.cancel()
        hoverExpandTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.hoveredScreenId == screenId else { return }
                if self.presentation(for: screenId) == .compact {
                    self.isSettingsOpen = false
                    self.activeExpandedScreenId = screenId
                    self.onLayoutChange?()
                }
            }
        }
    }

    func handleMouseExited(screenId: String) {
        if hoveredScreenId == screenId {
            hoveredScreenId = nil
        }
        hoverExpandTask?.cancel()

        guard !isPinnedOpen, !isSettingsOpen else { return }
        hoverCollapseTask?.cancel()
        hoverCollapseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.hoveredScreenId == nil, !self.isPinnedOpen, !self.isSettingsOpen else { return }
                if self.activeExpandedScreenId == screenId {
                    self.activeExpandedScreenId = nil
                    self.onLayoutChange?()
                }
            }
        }
    }
}

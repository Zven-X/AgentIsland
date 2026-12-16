import AppKit
import SwiftUI
import AntigravityIslandCore

/// Hosting view that restricts hit-testing to the visible interactive island rect,
/// letting clicks in transparent shadow margins pass through to underlying menu-bar items and windows.
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    var interactiveRectProvider: (() -> CGRect?)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let rect = interactiveRectProvider?(), !rect.isEmpty else {
            return nil
        }
        let localPoint = convert(point, from: superview)
        guard rect.contains(localPoint) else {
            return nil
        }
        return super.hitTest(point)
    }
}

/// Non-activating borderless panel that floats smoothly at the notch / menu bar center across all Spaces.
final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = true
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        self.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isMovable = false
        self.hidesOnDeactivate = false
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.acceptsMouseMovedEvents = true
    }
}

@MainActor
final class DynamicIslandWindowController {
    private final class ScreenPanelEntry {
        let screenId: String
        let panel: IslandPanel
        let hostingView: PassthroughHostingView<DynamicIslandRootView>
        var shrinkTask: Task<Void, Never>?
        var lastTargetFrame: NSRect?
        var lastPresentation: IslandPresentation?

        init(
            screenId: String,
            panel: IslandPanel,
            hostingView: PassthroughHostingView<DynamicIslandRootView>
        ) {
            self.screenId = screenId
            self.panel = panel
            self.hostingView = hostingView
        }
    }

    let controller: IslandStateController

    private var entriesByScreenId: [String: ScreenPanelEntry] = [:]
    private var screenObserver: NSObjectProtocol?
    private var globalClickMonitor: Any?
    private var cursorCheckTimer: Timer?
    private var lastCursorScreenId: String?

    private let shadowHorizontalMargin: CGFloat = 24
    private let shadowBottomMargin: CGFloat = 28

    init(controller: IslandStateController) {
        self.controller = controller

        controller.onLayoutChange = { [weak self] in
            self?.syncAllPanels()
        }
        controller.onRequestKeyFocus = { [weak self] screenId in
            self?.focusPanelIfAllowed(screenId: screenId)
        }

        setupObservers()
        refreshScreensAndPanels(immediate: true)
    }

    func show() {
        refreshScreensAndPanels(immediate: true)
    }

    func cleanup() {
        cursorCheckTimer?.invalidate()
        controller.cleanup()
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        for entry in entriesByScreenId.values {
            entry.shrinkTask?.cancel()
            entry.panel.orderOut(nil)
        }
        entriesByScreenId.removeAll()
    }

    private func setupObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshScreensAndPanels(immediate: true)
            }
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.controller.isAnyExpanded else { return }
                let mouseLoc = NSEvent.mouseLocation
                let hitAny = self.entriesByScreenId.values.contains { entry in
                    guard entry.panel.isVisible,
                          let localRect = self.effectiveInteractiveRect(for: entry) else {
                        return false
                    }
                    let rectInWindow = entry.hostingView.convert(localRect, to: nil)
                    let rectInScreen = entry.panel.convertToScreen(rectInWindow)
                    return rectInScreen.contains(mouseLoc)
                }
                if !hitAny {
                    self.controller.collapseNow()
                }
            }
        }

        cursorCheckTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.controller.settingsStore.settings.screenPreference == .activeCursor {
                    let mouse = NSEvent.mouseLocation
                    if let hit = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
                        let id = ScreenMetrics.detect(for: hit).screenId
                        if id != self.lastCursorScreenId {
                            self.lastCursorScreenId = id
                            self.refreshScreensAndPanels(immediate: true)
                        }
                    }
                }
            }
        }
    }

    func refreshScreensAndPanels(immediate: Bool = false) {
        let screens = NSScreen.screens
        let allMetrics = screens.map { ScreenMetrics.detect(for: $0) }
        controller.availableScreens = allMetrics

        let targetMetrics = resolveTargetMetrics(from: allMetrics)
        var nextMetricsMap: [String: ScreenMetrics] = [:]
        for m in targetMetrics {
            nextMetricsMap[m.screenId] = m
        }
        controller.metricsByScreenId = nextMetricsMap

        let targetIds = Set(nextMetricsMap.keys)

        // If previously expanded screen disconnected/removed, transfer or collapse cleanly
        if let activeId = controller.activeExpandedScreenId, !targetIds.contains(activeId) {
            if controller.isSettingsOpen, let replacement = targetMetrics.first?.screenId {
                controller.activeExpandedScreenId = replacement
            } else {
                controller.activeExpandedScreenId = nil
                controller.isSettingsOpen = false
                controller.isPinnedOpen = false
                controller.isClickExpanded = false
            }
        }

        // Remove stale panels
        for (id, entry) in entriesByScreenId where !targetIds.contains(id) {
            entry.shrinkTask?.cancel()
            entry.panel.orderOut(nil)
            controller.updateInteractiveRect(nil, for: id)
            entriesByScreenId.removeValue(forKey: id)
        }

        // Create missing panels
        for m in targetMetrics where entriesByScreenId[m.screenId] == nil {
            let rootView = DynamicIslandRootView(controller: controller, screenId: m.screenId)
            let hosting = PassthroughHostingView(rootView: rootView)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor

            let panel = IslandPanel(contentRect: CGRect(x: 0, y: 0, width: 260, height: 48))
            panel.contentView = hosting

            let entry = ScreenPanelEntry(
                screenId: m.screenId,
                panel: panel,
                hostingView: hosting
            )
            hosting.interactiveRectProvider = { [weak self, weak entry] in
                guard let self, let entry else { return nil }
                return self.effectiveInteractiveRect(for: entry)
            }
            entriesByScreenId[m.screenId] = entry
        }

        syncAllPanels(immediate: immediate)
    }

    func syncAllPanels(immediate: Bool = false) {
        // Ensure target screens match current screenPreference
        let screens = NSScreen.screens
        let allMetrics = screens.map { ScreenMetrics.detect(for: $0) }
        if allMetrics != controller.availableScreens {
            controller.availableScreens = allMetrics
        }
        let targetMetrics = resolveTargetMetrics(from: allMetrics)
        let targetIds = Set(targetMetrics.map(\.screenId))
        let existingIds = Set(entriesByScreenId.keys)

        if targetIds != existingIds {
            refreshScreensAndPanels(immediate: true)
            return
        }

        for m in targetMetrics {
            if controller.metricsByScreenId[m.screenId] != m {
                controller.metricsByScreenId[m.screenId] = m
            }
            guard let entry = entriesByScreenId[m.screenId] else { continue }
            syncPanel(entry: entry, metrics: m, immediate: immediate)
        }
    }

    private func syncPanel(entry: ScreenPanelEntry, metrics: ScreenMetrics, immediate: Bool) {
        let state = controller.presentation(for: metrics.screenId)

        if state == .hidden {
            if entry.lastPresentation == .hidden && !entry.panel.isVisible && entry.shrinkTask == nil {
                return
            }
            entry.lastPresentation = .hidden
            entry.lastTargetFrame = nil
            entry.shrinkTask?.cancel()
            entry.shrinkTask = Task { [weak self, weak entry] in
                try? await Task.sleep(for: .milliseconds(immediate ? 0 : 260))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, let entry else { return }
                    entry.shrinkTask = nil
                    if self.controller.presentation(for: entry.screenId) == .hidden {
                        entry.panel.orderOut(nil)
                        self.controller.updateInteractiveRect(nil, for: entry.screenId)
                    }
                }
            }
            return
        }

        let desiredFrame = computePanelFrame(for: metrics)

        // Never allow WindowServer shadows in compact mode (prevents invisible click interception).
        if state == .compact && entry.panel.hasShadow {
            entry.panel.hasShadow = false
        }

        // Skip redundant frame/order updates when idle and unchanged.
        if entry.panel.isVisible,
           entry.lastPresentation == state,
           entry.lastTargetFrame == desiredFrame {
            if entry.panel.frame == desiredFrame && entry.shrinkTask == nil {
                return
            }
            if entry.shrinkTask != nil && !immediate {
                return
            }
        }

        let isExpanding = desiredFrame.width > entry.panel.frame.width || desiredFrame.height > entry.panel.frame.height
        entry.lastPresentation = state
        entry.lastTargetFrame = desiredFrame
        entry.shrinkTask?.cancel()
        entry.shrinkTask = nil

        if !entry.panel.isVisible {
            entry.panel.setFrame(desiredFrame, display: true)
            entry.panel.orderFrontRegardless()
            return
        }

        if immediate || isExpanding {
            entry.panel.setFrame(desiredFrame, display: true)
            entry.panel.orderFrontRegardless()
        } else {
            entry.shrinkTask = Task { [weak self, weak entry] in
                try? await Task.sleep(for: .milliseconds(360))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, let entry else { return }
                    entry.shrinkTask = nil
                    guard self.controller.presentation(for: entry.screenId) != .hidden,
                          let latestMetrics = self.controller.metricsByScreenId[entry.screenId] else {
                        return
                    }
                    let f = self.computePanelFrame(for: latestMetrics)
                    entry.lastTargetFrame = f
                    if entry.panel.frame != f {
                        entry.panel.setFrame(f, display: true)
                    }
                }
            }
        }
    }

    private func focusPanelIfAllowed(screenId: String) {
        let state = controller.presentation(for: screenId)
        guard (state == .expanded || state == .settings),
              controller.isClickExpanded,
              let entry = entriesByScreenId[screenId] else {
            return
        }
        if !entry.panel.isVisible {
            syncAllPanels(immediate: true)
        }
        entry.panel.makeKey()
    }

    private func effectiveInteractiveRect(for entry: ScreenPanelEntry) -> CGRect? {
        let state = controller.presentation(for: entry.screenId)
        guard state != .hidden else { return nil }

        let islandSize = controller.targetIslandSize(for: entry.screenId)
        let topInset = controller.topInset(for: entry.screenId)
        let viewBounds = entry.hostingView.bounds

        if let reported = controller.interactiveRect(for: entry.screenId),
           !reported.isEmpty,
           abs(reported.midX - viewBounds.midX) <= 6,
           reported.maxX <= viewBounds.width + 2 {
            return reported
        }

        let originX = max(0, (viewBounds.width - islandSize.width) / 2)
        return CGRect(x: originX, y: topInset, width: islandSize.width, height: islandSize.height)
    }

    private func computePanelFrame(for metrics: ScreenMetrics) -> NSRect {
        let islandSize = controller.targetIslandSize(for: metrics.screenId)
        let topInset = controller.topInset(for: metrics.screenId)
        let state = controller.presentation(for: metrics.screenId)

        // Suppress horizontal shadow margin and keep bottom margin ultra-tight in compact mode
        // so WindowServer never intercepts clicks on adjacent menu-bar icons.
        let hMargin: CGFloat = state == .compact ? 0 : shadowHorizontalMargin
        let bMargin: CGFloat = state == .compact ? 2 : shadowBottomMargin

        let panelWidth = islandSize.width + hMargin * 2
        let panelHeight = islandSize.height + topInset + bMargin

        let originX = round(metrics.frame.midX - panelWidth / 2)
        let originY = round(metrics.frame.maxY - panelHeight)
        return NSRect(x: originX, y: originY, width: panelWidth, height: panelHeight)
    }

    private func resolveTargetMetrics(from all: [ScreenMetrics]) -> [ScreenMetrics] {
        guard !all.isEmpty else { return [] }
        let settings = controller.settingsStore.settings

        switch settings.screenPreference {
        case .allScreens:
            return all

        case .fixedScreen:
            if let fixedId = settings.fixedScreenId,
               let exact = all.first(where: { $0.screenId == fixedId }) {
                return [exact]
            }
            if let fixedName = settings.fixedScreenName,
               let byName = all.first(where: { $0.localizedName == fixedName }) {
                return [byName]
            }
            // Fallback to built-in/primary when fixed screen is disconnected
            return [all.first(where: { $0.hasNotch }) ?? all[0]]

        case .activeCursor:
            let mouse = NSEvent.mouseLocation
            if let hit = all.first(where: { $0.frame.contains(mouse) }) {
                return [hit]
            }
            return [all.first(where: { $0.hasNotch }) ?? all[0]]

        case .builtInOrPrimary:
            if let notch = all.first(where: { $0.hasNotch }) {
                return [notch]
            }
            if let main = NSScreen.main {
                let mainId = ScreenMetrics.detect(for: main).screenId
                if let match = all.first(where: { $0.screenId == mainId }) {
                    return [match]
                }
            }
            return [all[0]]
        }
    }
}

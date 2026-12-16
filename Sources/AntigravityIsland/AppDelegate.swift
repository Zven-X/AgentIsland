import AppKit
import Foundation
import AntigravityIslandCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private struct StatusMenuSignature: Equatable {
        let urgentCount: Int
        let runningCount: Int
        let hookStatus: HookInstallStatus
        let screenPref: ScreenPreference
        let widthMode: MenuBarWidthMode
        let displayMode: DisplayMode
        let expanded: Bool
        let fixedScreenId: String?
        let availableScreenNames: [String]
    }

    private struct RestingStateSignature: Equatable {
        let displayMode: DisplayMode
        let hasUrgent: Bool
        let hasActiveToast: Bool
        let screenPref: ScreenPreference
        let fixedScreenId: String?
        let widthMode: MenuBarWidthMode
    }

    private var settingsStore: SettingsStore!
    private var monitor: SessionMonitor!
    private var stateController: IslandStateController!
    private var windowController: DynamicIslandWindowController!
    private var statusItem: NSStatusItem?
    private var statusRefreshTimer: Timer?
    private var lastStatusSignature: StatusMenuSignature?
    private var lastRestingSignature: RestingStateSignature?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        settingsStore = SettingsStore()
        monitor = SessionMonitor(settingsStore: settingsStore)
        stateController = IslandStateController(monitor: monitor, settingsStore: settingsStore)
        windowController = DynamicIslandWindowController(controller: stateController)

        setupStatusBarItem()
        monitor.start()
        refreshRestingStateIfNeeded(force: true)
        windowController.show()

        statusRefreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handlePeriodicStatusCheck()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusRefreshTimer?.invalidate()
        statusRefreshTimer = nil
        monitor?.stop()
        windowController?.cleanup()
    }

    // MARK: - Menu Bar Status Item

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = item
        updateStatusItemAppearance(forceMenuRebuild: true)
    }

    private func handlePeriodicStatusCheck() {
        updateStatusItemAppearance()
        refreshRestingStateIfNeeded(force: false)
    }

    private func currentStatusSignature() -> StatusMenuSignature {
        let cfg = settingsStore.settings
        return StatusMenuSignature(
            urgentCount: monitor.urgentSessions.count,
            runningCount: monitor.runningSessions.count,
            hookStatus: monitor.hookStatus,
            screenPref: cfg.screenPreference,
            widthMode: cfg.menuBarWidthMode,
            displayMode: cfg.displayMode,
            expanded: stateController.isAnyExpanded,
            fixedScreenId: cfg.fixedScreenId,
            availableScreenNames: stateController.availableScreens.map(\.displayLabel)
        )
    }

    private func currentRestingSignature() -> RestingStateSignature {
        let cfg = settingsStore.settings
        return RestingStateSignature(
            displayMode: cfg.displayMode,
            hasUrgent: !monitor.urgentSessions.isEmpty,
            hasActiveToast: monitor.activeToast != nil,
            screenPref: cfg.screenPreference,
            fixedScreenId: cfg.fixedScreenId,
            widthMode: cfg.menuBarWidthMode
        )
    }

    private func refreshRestingStateIfNeeded(force: Bool) {
        let signature = currentRestingSignature()
        guard force || signature != lastRestingSignature else { return }
        lastRestingSignature = signature
        stateController.refreshRestingState()
    }

    private func updateStatusItemAppearance(forceMenuRebuild: Bool = false) {
        guard let button = statusItem?.button else { return }
        let signature = currentStatusSignature()
        guard forceMenuRebuild || signature != lastStatusSignature else {
            return
        }
        lastStatusSignature = signature

        let urgent = signature.urgentCount
        let running = signature.runningCount

        let symbolName: String
        if urgent > 0 {
            symbolName = "bell.badge.circle.fill"
        } else if running > 0 {
            symbolName = "sparkles"
        } else {
            symbolName = "orbit"
        }

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Antigravity Island") {
            img.isTemplate = true
            button.image = img
        }

        if urgent > 0 {
            button.title = " \(urgent)"
        } else if running > 0 {
            button.title = " \(running)"
        } else {
            button.title = ""
        }

        statusItem?.menu = buildStatusMenu()
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()

        let header = NSMenuItem(
            title: "Antigravity Island · \(monitor.hookStatus.label)",
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let toggleItem = NSMenuItem(
            title: stateController.isAnyExpanded ? "收起灵动岛" : "展开灵动岛面板",
            action: #selector(menuToggleIsland),
            keyEquivalent: "i"
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let modeTitle = settingsStore.settings.displayMode == .alwaysVisible
            ? "切换为「仅进展/通知时弹出」"
            : "切换为「常驻顶部药丸」"
        let modeItem = NSMenuItem(
            title: modeTitle,
            action: #selector(menuToggleDisplayMode),
            keyEquivalent: "m"
        )
        modeItem.target = self
        menu.addItem(modeItem)

        // Submenu: Screen Docking
        let screenMenuItem = NSMenuItem(
            title: "停靠屏幕（\(settingsStore.settings.screenPreference.shortTitle)）",
            action: nil,
            keyEquivalent: ""
        )
        let screenSubmenu = NSMenu()
        let curPref = settingsStore.settings.screenPreference

        let primaryItem = NSMenuItem(title: "主屏 / 刘海屏", action: #selector(menuSelectPrimaryScreen), keyEquivalent: "")
        primaryItem.target = self
        primaryItem.state = curPref == .builtInOrPrimary ? .on : .off
        screenSubmenu.addItem(primaryItem)

        let cursorItem = NSMenuItem(title: "跟随鼠标屏幕", action: #selector(menuSelectCursorScreen), keyEquivalent: "")
        cursorItem.target = self
        cursorItem.state = curPref == .activeCursor ? .on : .off
        screenSubmenu.addItem(cursorItem)

        let allItem = NSMenuItem(title: "所有屏幕同时停靠", action: #selector(menuSelectAllScreens), keyEquivalent: "")
        allItem.target = self
        allItem.state = curPref == .allScreens ? .on : .off
        screenSubmenu.addItem(allItem)

        if !stateController.availableScreens.isEmpty {
            screenSubmenu.addItem(.separator())
            let fixedHeader = NSMenuItem(title: "固定停靠到指定屏幕：", action: nil, keyEquivalent: "")
            fixedHeader.isEnabled = false
            screenSubmenu.addItem(fixedHeader)

            for screen in stateController.availableScreens {
                let item = NSMenuItem(
                    title: screen.displayLabel,
                    action: #selector(menuSelectFixedScreen(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = screen.screenId
                if curPref == .fixedScreen && settingsStore.settings.fixedScreenId == screen.screenId {
                    item.state = .on
                }
                screenSubmenu.addItem(item)
            }
        }
        screenMenuItem.submenu = screenSubmenu
        menu.addItem(screenMenuItem)

        // Submenu: Menu Bar Compact Width
        let widthMenuItem = NSMenuItem(
            title: "菜单栏宽度（\(settingsStore.settings.menuBarWidthMode.title)）",
            action: nil,
            keyEquivalent: ""
        )
        let widthSubmenu = NSMenu()
        for widthMode in MenuBarWidthMode.allCases {
            let item = NSMenuItem(
                title: widthMode.title,
                action: #selector(menuSelectWidthMode(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = widthMode.rawValue
            item.state = settingsStore.settings.menuBarWidthMode == widthMode ? .on : .off
            widthSubmenu.addItem(item)
        }
        widthMenuItem.submenu = widthSubmenu
        menu.addItem(widthMenuItem)

        let settingsItem = NSMenuItem(
            title: "偏好设置与 Hook 管理…",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        if monitor.hookStatus.isInstalled {
            let uninstallHookItem = NSMenuItem(
                title: "卸载 Antigravity Hook",
                action: #selector(menuUninstallHook),
                keyEquivalent: ""
            )
            uninstallHookItem.target = self
            menu.addItem(uninstallHookItem)
        } else {
            let installHookItem = NSMenuItem(
                title: "一键安装 Antigravity Hook",
                action: #selector(menuInstallHook),
                keyEquivalent: ""
            )
            installHookItem.target = self
            menu.addItem(installHookItem)
        }

        let demoItem = NSMenuItem(
            title: "播放模拟会话演示",
            action: #selector(menuRunDemo),
            keyEquivalent: "d"
        )
        demoItem.target = self
        menu.addItem(demoItem)

        let openAgyItem = NSMenuItem(
            title: "切换至 Antigravity",
            action: #selector(menuActivateAntigravity),
            keyEquivalent: "a"
        )
        openAgyItem.target = self
        menu.addItem(openAgyItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 Antigravity Island",
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func menuToggleIsland() {
        stateController.toggleExpanded()
        updateStatusItemAppearance()
    }

    @objc private func menuToggleDisplayMode() {
        settingsStore.settings.displayMode = settingsStore.settings.displayMode == .alwaysVisible
            ? .popupOnAlert : .alwaysVisible
        refreshRestingStateIfNeeded(force: true)
        updateStatusItemAppearance()
    }

    @objc private func menuSelectPrimaryScreen() {
        stateController.setScreenPreference(.builtInOrPrimary)
        lastRestingSignature = currentRestingSignature()
        updateStatusItemAppearance()
    }

    @objc private func menuSelectCursorScreen() {
        stateController.setScreenPreference(.activeCursor)
        lastRestingSignature = currentRestingSignature()
        updateStatusItemAppearance()
    }

    @objc private func menuSelectAllScreens() {
        stateController.setScreenPreference(.allScreens)
        lastRestingSignature = currentRestingSignature()
        updateStatusItemAppearance()
    }

    @objc private func menuSelectFixedScreen(_ sender: NSMenuItem) {
        guard let screenId = sender.representedObject as? String,
              let screen = stateController.availableScreens.first(where: { $0.screenId == screenId }) else {
            return
        }
        stateController.selectFixedScreen(screen)
        lastRestingSignature = currentRestingSignature()
        updateStatusItemAppearance()
    }

    @objc private func menuSelectWidthMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = MenuBarWidthMode(rawValue: raw) else {
            return
        }
        settingsStore.settings.menuBarWidthMode = mode
        lastRestingSignature = currentRestingSignature()
        stateController.onLayoutChange?()
        updateStatusItemAppearance()
    }

    @objc private func menuOpenSettings() {
        stateController.openSettings()
        updateStatusItemAppearance()
    }

    @objc private func menuInstallHook() {
        monitor.installHook()
        updateStatusItemAppearance()
        stateController.openSettings()
    }

    @objc private func menuUninstallHook() {
        monitor.uninstallHook()
        updateStatusItemAppearance()
    }

    @objc private func menuRunDemo() {
        monitor.runDemoSimulation()
    }

    @objc private func menuActivateAntigravity() {
        if let primary = monitor.primarySession {
            AntigravityActivator.activateSession(primary)
        } else {
            AntigravityActivator.activateAntigravity()
        }
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}

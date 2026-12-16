import SwiftUI
import AntigravityIslandCore

struct DynamicIslandRootView: View {
    @Bindable var controller: IslandStateController
    let screenId: String

    @State private var rotatedSessionId: String?

    private var activeCompactSessions: [SessionState] {
        controller.monitor.compactActiveSessions
    }

    private var displayedCompactSession: SessionState? {
        let list = activeCompactSessions
        guard !list.isEmpty else { return nil }
        if let currentId = rotatedSessionId,
           let match = list.first(where: { $0.id == currentId }) {
            return match
        }
        return list.first
    }

    private var displayedCompactIndex: Int {
        let list = activeCompactSessions
        guard let current = displayedCompactSession,
              let idx = list.firstIndex(where: { $0.id == current.id }) else {
            return 0
        }
        return idx
    }

    private func advanceCompactRotation() {
        let list = activeCompactSessions
        guard list.count > 1 else {
            rotatedSessionId = list.first?.id
            return
        }
        let nextIdx = (displayedCompactIndex + 1) % list.count
        withAnimation(.easeInOut(duration: 0.22)) {
            rotatedSessionId = list[nextIdx].id
        }
    }

    private var metrics: ScreenMetrics {
        controller.metrics(for: screenId)
    }

    private var presentation: IslandPresentation {
        controller.presentation(for: screenId)
    }

    private var compactLayout: CompactPillLayout {
        controller.compactLayout(for: screenId)
    }

    private var islandSize: CGSize {
        controller.targetIslandSize(for: screenId)
    }

    private var topInset: CGFloat {
        controller.topInset(for: screenId)
    }

    private var isNotchMode: Bool {
        metrics.hasNotch && compactLayout.isFlushTop
    }

    private var topCornerRadius: CGFloat {
        if isNotchMode {
            switch presentation {
            case .compact, .hidden: return 8
            case .toast: return 10
            case .expanded, .settings: return 12
            }
        }
        return bottomCornerRadius
    }

    private var bottomCornerRadius: CGFloat {
        switch presentation {
        case .compact, .hidden:
            return metrics.hasNotch ? 15 : floor(islandSize.height / 2)
        case .toast:
            return 22
        case .expanded, .settings:
            return 26
        }
    }

    private var rimAccentColor: Color {
        if let toast = controller.monitor.activeToast {
            return IslandTheme.color(for: toast.kind)
        }
        if let primary = displayedCompactSession, primary.status.isUrgent || primary.status == .running {
            return IslandTheme.color(for: primary.status)
        }
        return Color.white.opacity(0.28)
    }

    private var hasUrgentGlow: Bool {
        if let toast = controller.monitor.activeToast {
            return toast.kind == .pendingAction || toast.kind == .error
        }
        return !controller.monitor.urgentSessions.isEmpty
    }

    var body: some View {
        ZStack(alignment: .top) {
            if presentation != .hidden {
                islandBody
                    .frame(width: islandSize.width, height: islandSize.height, alignment: .top)
                    .background(islandBackground)
                    .clipShape(islandShape)
                    .overlay(islandBorder)
                    .background(
                        GeometryReader { geo in
                            let rect = geo.frame(in: .named("islandRoot"))
                            Color.clear
                                .onAppear {
                                    controller.updateInteractiveRect(rect, for: screenId)
                                }
                                .onChange(of: rect) { _, newRect in
                                    controller.updateInteractiveRect(newRect, for: screenId)
                                }
                        }
                    )
                    .shadow(
                        color: presentation == .compact
                            ? .clear
                            : (hasUrgentGlow ? rimAccentColor.opacity(0.32) : Color.black.opacity(0.55)),
                        radius: presentation == .compact ? 0 : 20,
                        x: 0,
                        y: presentation == .compact ? 0 : 10
                    )
                    .padding(.top, topInset)
                    .onHover { hovering in
                        if hovering {
                            controller.handleMouseEntered(screenId: screenId)
                        } else {
                            controller.handleMouseExited(screenId: screenId)
                        }
                    }
                    .transition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
            }
        }
        .coordinateSpace(name: "islandRoot")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: presentation) { _, next in
            if next == .hidden {
                controller.updateInteractiveRect(nil, for: screenId)
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: presentation)
        .animation(.spring(response: 0.36, dampingFraction: 0.78), value: islandSize)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var islandBody: some View {
        switch presentation {
        case .hidden:
            EmptyView()
        case .compact:
            compactView
                .contentShape(Rectangle())
                .onTapGesture {
                    controller.toggleExpanded(on: screenId)
                }
        case .toast:
            if let toast = controller.monitor.activeToast {
                toastBannerView(toast: toast)
            } else {
                compactView
            }
        case .expanded:
            expandedDashboardView
        case .settings:
            SettingsPanelView(controller: controller, screenId: screenId)
        }
    }

    private var islandShape: NotchShape {
        NotchShape(
            isNotchMode: isNotchMode,
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: bottomCornerRadius
        )
    }

    private var islandBackground: some View {
        ZStack {
            IslandTheme.bodyFill
            LinearGradient(
                colors: [
                    rimAccentColor.opacity(hasUrgentGlow ? 0.14 : 0.05),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var islandBorder: some View {
        islandShape
            .strokeBorder(
                LinearGradient(
                    colors: [
                        rimAccentColor.opacity(hasUrgentGlow ? 0.65 : 0.22),
                        Color.white.opacity(0.08)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: hasUrgentGlow ? 1.0 : 0.65
            )
    }

    // MARK: - Compact Pill View (Menu-Bar & Notch Adaptive!)

    @ViewBuilder
    private var compactView: some View {
        if metrics.hasNotch {
            notchCompactPill
        } else {
            menuBarCompactPill
        }
    }

    private var notchCompactPill: some View {
        let wingW = compactLayout.notchWingWidth
        let earInset = isNotchMode ? topCornerRadius : 0
        let usableWingW = max(28, wingW - earInset)
        let showWingText = usableWingW >= 54
        let primary = displayedCompactSession
        let isRotating = activeCompactSessions.count > 1
        let maxRotateSec = controller.settingsStore.settings.multiTaskRotateSeconds
        let statusColor = primary.map { IslandTheme.color(for: $0.status) } ?? IslandTheme.slate

        return HStack(spacing: 0) {
            // Left Wing (safely inside concave ear bounds and outside hardware notch)
            HStack(spacing: 3.5) {
                if let primary {
                    PulsingStatusOrb(
                        color: statusColor,
                        isAnimating: primary.status.isActive,
                        size: 6.5
                    )
                    if usableWingW >= 46 {
                        Image(systemName: IslandTheme.iconName(for: primary.agentKind))
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(IslandTheme.color(for: primary.agentKind))
                    }
                    if showWingText {
                        MarqueeText(
                            text: primary.compactTickerText,
                            font: .system(size: 10, weight: .semibold),
                            color: .white.opacity(0.92),
                            itemKey: primary.id,
                            speed: 24,
                            gap: 22,
                            isRotating: isRotating,
                            maxDisplayDuration: maxRotateSec,
                            onCycleComplete: { advanceCompactRotation() }
                        )
                    }
                } else {
                    Image(systemName: "orbit")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(IslandTheme.cyan.opacity(0.85))
                    if showWingText {
                        Text("AI")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
            .padding(.leading, earInset + 2)
            .frame(width: wingW, height: islandSize.height)

            // Hardware notch center cutout
            Color.clear
                .frame(width: metrics.notchWidth, height: islandSize.height)

            // Right Wing (safely inside concave ear bounds and outside hardware notch)
            HStack(spacing: 4) {
                compactRightBadge(tight: !showWingText)
            }
            .padding(.trailing, earInset + 2)
            .frame(width: wingW, height: islandSize.height)
        }
    }

    private var menuBarCompactPill: some View {
        let primary = displayedCompactSession
        let isRotating = activeCompactSessions.count > 1
        let maxRotateSec = controller.settingsStore.settings.multiTaskRotateSeconds
        let statusColor = primary.map { IslandTheme.color(for: $0.status) } ?? IslandTheme.cyan
        let isSlimHeight = islandSize.height <= 26
        let isTightWidth = islandSize.width < 185

        return HStack(spacing: isTightWidth ? 5 : 6.5) {
            if let primary {
                PulsingStatusOrb(
                    color: statusColor,
                    isAnimating: primary.status.isActive,
                    size: isSlimHeight ? 6.5 : 7.5
                )

                Image(systemName: IslandTheme.iconName(for: primary.agentKind))
                    .font(.system(size: isSlimHeight ? 9 : 10, weight: .bold))
                    .foregroundStyle(IslandTheme.color(for: primary.agentKind))

                MarqueeText(
                    text: primary.compactTickerText,
                    font: .system(size: isSlimHeight ? 10.5 : 11.5, weight: .medium),
                    color: .white.opacity(0.92),
                    itemKey: primary.id,
                    speed: 28,
                    gap: 28,
                    isRotating: isRotating,
                    maxDisplayDuration: maxRotateSec,
                    onCycleComplete: { advanceCompactRotation() }
                )

                compactRightBadge(tight: isTightWidth)
            } else {
                Image(systemName: "orbit")
                    .font(.system(size: isSlimHeight ? 10.5 : 12, weight: .semibold))
                    .foregroundStyle(IslandTheme.cyan)
                Text(isTightWidth ? "AgentIsland" : "AgentIsland 监控中")
                    .font(.system(size: isSlimHeight ? 10.5 : 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Circle()
                    .fill(controller.monitor.hookStatus.isInstalled ? IslandTheme.emerald : IslandTheme.amber)
                    .frame(width: 5.5, height: 5.5)
            }
        }
        .padding(.horizontal, isTightWidth ? 8 : 10)
        .frame(height: islandSize.height)
    }

    @ViewBuilder
    private func compactRightBadge(tight: Bool) -> some View {
        let _ = controller.monitor.tickCounter
        let urgentCount = controller.monitor.urgentSessions.count
        let runningCount = controller.monitor.runningSessions.count
        let showElapsed = controller.settingsStore.settings.showElapsedInCompact
        let activeForElapsed = displayedCompactSession ?? controller.monitor.runningSessions.first
        let elapsedText: String? = showElapsed ? activeForElapsed.map { s in
            let ref = s.startedAt ?? s.activeToolStartedAt ?? s.updatedAt
            return JSONHelpers.durationString(since: ref)
        } : nil

        if urgentCount > 0 {
            HStack(spacing: 2.5) {
                Image(systemName: "bell.badge.fill")
                    .font(.system(size: 8.5))
                Text("\(urgentCount)")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
            }
            .foregroundStyle(Color.black)
            .padding(.horizontal, tight ? 5 : 6.5)
            .padding(.vertical, 2)
            .background(IslandTheme.amber, in: Capsule())
        } else if runningCount > 0 {
            HStack(spacing: 3.5) {
                MiniEqualizerBars(color: IslandTheme.cyan)
                    .scaleEffect(tight ? 0.85 : 1.0)
                if activeCompactSessions.count > 1 {
                    if !tight, let elapsedText, !metrics.hasNotch {
                        Text("\(displayedCompactIndex + 1)/\(activeCompactSessions.count) · \(elapsedText)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(IslandTheme.cyan)
                            .lineLimit(1)
                    } else if !tight {
                        Text("\(displayedCompactIndex + 1)/\(activeCompactSessions.count)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(IslandTheme.cyan)
                    } else {
                        Text("\(runningCount)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(IslandTheme.cyan)
                    }
                } else if !tight, let elapsedText {
                    if !metrics.hasNotch, let primary = controller.monitor.runningSessions.first, !primary.steps.isEmpty {
                        Text("\(primary.displayStepNumber)/\(primary.steps.count) · \(elapsedText)")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(IslandTheme.cyan)
                            .lineLimit(1)
                    } else {
                        Text(elapsedText)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(IslandTheme.cyan)
                            .lineLimit(1)
                    }
                } else if !tight, let primary = controller.monitor.runningSessions.first, !primary.steps.isEmpty {
                    Text("\(primary.displayStepNumber)/\(primary.steps.count)")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(IslandTheme.cyan)
                } else {
                    Text("\(runningCount)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(IslandTheme.cyan)
                }
            }
        } else {
            Circle()
                .fill(controller.monitor.hookStatus.isInstalled ? IslandTheme.emerald.opacity(0.8) : IslandTheme.amber.opacity(0.8))
                .frame(width: 5.5, height: 5.5)
        }
    }

    // MARK: - Transient Toast / Alert Banner View

    private func toastBannerView(toast: IslandAlert) -> some View {
        let accent = IslandTheme.color(for: toast.kind)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(0.2))
                        .frame(width: 28, height: 28)
                    Image(systemName: IslandTheme.iconName(for: toast.kind))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        AgentBadgeView(agent: toast.agentKind, showFullName: false)
                        Text(toast.headline)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(accent)
                        if let ws = toast.workspaceName, !ws.isEmpty {
                            Text("· \(ws)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(IslandTheme.mutedText)
                                .lineLimit(1)
                        }
                    }
                    Text(toast.sessionTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    controller.monitor.markRead(sessionId: toast.sessionId)
                    if let session = controller.monitor.sessions.first(where: { $0.id == toast.sessionId }) {
                        AntigravityActivator.activateSession(session)
                    } else {
                        AntigravityActivator.activateAntigravity(copyConversationId: toast.sessionId)
                    }
                    controller.collapseNow()
                } label: {
                    Text("前往")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(accent, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    controller.monitor.dismissToast()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(IslandTheme.mutedText)
                        .padding(5)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            Text(toast.detail)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.84))
                .lineLimit(2)
                .padding(.leading, 36)
        }
        .padding(.horizontal, isNotchMode ? max(14, topCornerRadius + 4) : 14)
        .padding(.bottom, 12)
        .padding(.top, metrics.hasNotch ? metrics.effectiveMenuBarHeight + 6 : 12)
        .contentShape(Rectangle())
        .onTapGesture {
            controller.openExpanded(on: screenId)
        }
    }

    // MARK: - Expanded Multi-Session Dashboard

    private var expandedDashboardView: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Toolbar
            HStack(spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "orbit")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(IslandTheme.cyan)
                    Text("AgentIsland")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                }

                Button {
                    if !controller.monitor.hookStatus.isInstalled {
                        controller.monitor.installHook()
                    } else {
                        controller.openSettings(on: screenId)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(controller.monitor.hookStatus.isInstalled ? IslandTheme.emerald : IslandTheme.amber)
                            .frame(width: 5.5, height: 5.5)
                        Text(controller.monitor.hookStatus.label)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(controller.monitor.hookStatus.isInstalled ? "点击打开 Hook 设置" : "点击一键安装 Antigravity Hook")

                Spacer()

                // Quick display mode toggle
                Button {
                    let next: DisplayMode = controller.settingsStore.settings.displayMode == .alwaysVisible
                        ? .popupOnAlert : .alwaysVisible
                    controller.settingsStore.settings.displayMode = next
                    controller.onLayoutChange?()
                } label: {
                    Text(controller.settingsStore.settings.displayMode.shortTitle)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.09), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("切换：常驻药丸 / 仅通知时弹出")

                // Pin toggle
                Button {
                    controller.isPinnedOpen.toggle()
                } label: {
                    Image(systemName: controller.isPinnedOpen ? "pin.fill" : "pin")
                        .font(.system(size: 10.5))
                        .foregroundStyle(controller.isPinnedOpen ? IslandTheme.cyan : IslandTheme.subtleText)
                        .padding(5)
                        .background(Color.white.opacity(controller.isPinnedOpen ? 0.14 : 0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .help(controller.isPinnedOpen ? "取消固定展开" : "固定展开状态")

                // Settings gear
                Button {
                    controller.openSettings(on: screenId)
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(IslandTheme.subtleText)
                        .padding(5)
                        .background(Color.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .help("打开设置（屏幕停靠 / 菜单栏宽度 / Hook）")
            }

            // Filter Pills Strip
            HStack(spacing: 5) {
                ForEach(SessionFilter.allCases, id: \.self) { filter in
                    let count = countForFilter(filter)
                    let selected = controller.selectedFilter == filter
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            controller.selectedFilter = filter
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(filter.rawValue)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(
                                        filter == .urgent && !selected ? IslandTheme.amber : (selected ? .black : IslandTheme.subtleText)
                                    )
                            }
                        }
                        .foregroundStyle(selected ? .black : .white.opacity(0.75))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            selected ? Color.white : Color.white.opacity(0.07),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if controller.monitor.sessions.contains(where: { $0.status == .completed || $0.status == .idle }) {
                    Button {
                        controller.monitor.clearCompletedSessions()
                    } label: {
                        Text("清理已完成")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(IslandTheme.mutedText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Multi-Agent Filter / Summary Pill Row (shown when multiple agents have sessions)
            if controller.presentAgents.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        let allSelected = controller.effectiveAgentFilter == nil
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                controller.selectedAgentFilter = nil
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("全部 Agent")
                                    .font(.system(size: 10, weight: allSelected ? .semibold : .medium))
                                Text("\(controller.monitor.sessions.count)")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(allSelected ? .black : IslandTheme.subtleText)
                            }
                            .foregroundStyle(allSelected ? .black : .white.opacity(0.78))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(allSelected ? Color.white : Color.white.opacity(0.07), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        ForEach(controller.presentAgents, id: \.self) { agent in
                            let selected = controller.effectiveAgentFilter == agent
                            let agentColor = IslandTheme.color(for: agent)
                            let agentCount = controller.monitor.sessions.filter { $0.agentKind == agent }.count
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    controller.selectedAgentFilter = (controller.selectedAgentFilter == agent) ? nil : agent
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(agentColor)
                                        .frame(width: 5.5, height: 5.5)
                                    Text(agent.displayName)
                                        .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                    Text("\(agentCount)")
                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                        .foregroundStyle(selected ? .black : IslandTheme.subtleText)
                                }
                                .foregroundStyle(selected ? .black : .white.opacity(0.84))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    selected ? agentColor : agentColor.opacity(0.14),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(agentColor.opacity(selected ? 0 : 0.28), lineWidth: 0.5)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Session List or Empty State
            if controller.filteredSessions.isEmpty {
                emptyStateView
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(controller.filteredSessions) { session in
                            SessionCardView(
                                session: session,
                                tick: controller.monitor.tickCounter,
                                onOpenSession: {
                                    controller.monitor.markRead(sessionId: session.id)
                                    AntigravityActivator.activateSession(session)
                                    if !controller.isPinnedOpen {
                                        controller.collapseNow()
                                    }
                                },
                                onMarkRead: {
                                    controller.monitor.markRead(sessionId: session.id)
                                },
                                onDismiss: {
                                    controller.monitor.dismissSession(sessionId: session.id)
                                }
                            )
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
        }
        .padding(.horizontal, isNotchMode ? max(14, topCornerRadius + 4) : 14)
        .padding(.bottom, 12)
        .padding(.top, metrics.hasNotch ? metrics.effectiveMenuBarHeight + 6 : 12)
    }

    private var emptyStateView: some View {
        VStack(spacing: 9) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 24))
                .foregroundStyle(IslandTheme.cyan.opacity(0.75))

            Text("暂无匹配的活跃 Agent 会话")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))

            Text("正在监听 Antigravity、Claude Code、Codex CLI 与 Gemini CLI 会话，有新进展或待处理时会自动提醒你。")
                .font(.system(size: 11))
                .foregroundStyle(IslandTheme.subtleText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            HStack(spacing: 8) {
                if !controller.monitor.hookStatus.isInstalled {
                    Button {
                        controller.monitor.installHook()
                    } label: {
                        Text("一键安装实时 Hook")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(IslandTheme.cyan, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    controller.monitor.runDemoSimulation()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9))
                        Text("体验模拟通知")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(.vertical, 8)
    }

    private func countForFilter(_ filter: SessionFilter) -> Int {
        switch filter {
        case .all: return controller.monitor.sessions.count
        case .urgent: return controller.monitor.urgentSessions.count
        case .running: return controller.monitor.runningSessions.count
        case .completed: return controller.monitor.sessions.filter { $0.status == .completed || $0.status == .idle }.count
        }
    }
}

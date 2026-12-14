import SwiftUI
import AntigravityIslandCore

struct SettingsPanelView: View {
    @Bindable var controller: IslandStateController
    let screenId: String

    private var metrics: ScreenMetrics {
        controller.metrics(for: screenId)
    }

    private var compactLayout: CompactPillLayout {
        controller.compactLayout(for: screenId)
    }

    private var settingsBinding: Binding<AppSettings> {
        Binding(
            get: { controller.settingsStore.settings },
            set: { newValue in
                controller.settingsStore.settings = newValue
                controller.onLayoutChange?()
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack {
                Button {
                    controller.closeSettings()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.09), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Text("灵动岛设置")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)

                Spacer()

                Button {
                    controller.collapseNow()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(IslandTheme.subtleText)
                        .padding(6)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    // Section 1: Display Mode, Multi-Screen Docking & Menu Bar Width
                    settingsCard(title: "显示形态与屏幕停靠") {
                        Picker("", selection: settingsBinding.displayMode) {
                            ForEach(DisplayMode.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        HStack {
                            Text("停靠策略")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.82))
                            Spacer()
                            Picker(
                                "",
                                selection: Binding(
                                    get: { controller.settingsStore.settings.screenPreference },
                                    set: { controller.setScreenPreference($0) }
                                )
                            ) {
                                ForEach(ScreenPreference.allCases, id: \.self) { pref in
                                    Text(pref.title).tag(pref)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }
                        .padding(.top, 2)

                        // Fixed screen picker when `.fixedScreen` is active
                        if controller.settingsStore.settings.screenPreference == .fixedScreen {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("选择固定停靠的显示器")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(IslandTheme.mutedText)

                                ForEach(controller.availableScreens, id: \.screenId) { screen in
                                    let isSelected = isFixedScreenSelected(screen)
                                    Button {
                                        controller.selectFixedScreen(screen)
                                    } label: {
                                        HStack(spacing: 7) {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 11))
                                                .foregroundStyle(isSelected ? IslandTheme.cyan : IslandTheme.mutedText)

                                            Image(systemName: screen.hasNotch ? "laptopcomputer" : "display")
                                                .font(.system(size: 11))
                                                .foregroundStyle(.white.opacity(0.75))

                                            Text(screen.displayLabel)
                                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                                .foregroundStyle(.white.opacity(isSelected ? 0.96 : 0.78))
                                                .lineLimit(1)

                                            Spacer()
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5.5)
                                        .background(
                                            isSelected ? IslandTheme.cyan.opacity(0.14) : Color.white.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? IslandTheme.cyan.opacity(0.4) : Color.clear,
                                                    lineWidth: 0.7
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.top, 2)
                        } else if controller.settingsStore.settings.screenPreference == .allScreens {
                            Text("已在当前全部 \(controller.availableScreens.count) 块屏幕顶部同步停靠，悬停或点击哪块屏即展开哪块屏。")
                                .font(.system(size: 10.5))
                                .foregroundStyle(IslandTheme.cyan.opacity(0.85))
                        }

                        Divider().overlay(Color.white.opacity(0.08))

                        // Menu bar width adaptation control
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("菜单栏紧凑宽度")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.white.opacity(0.84))
                                Spacer()
                                Text("菜单栏 \(Int(metrics.effectiveMenuBarHeight))pt · 药丸 \(Int(compactLayout.width))×\(Int(compactLayout.height))pt")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(IslandTheme.mutedText)
                            }
                            Picker("", selection: settingsBinding.menuBarWidthMode) {
                                ForEach(MenuBarWidthMode.allCases, id: \.self) { mode in
                                    Text(mode.title).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }

                    // Section 2: Notification Events
                    settingsCard(title: "通知触发条件") {
                        toggleRow("待处理事项（提问 / 方案确认 / 权限审批）", isOn: settingsBinding.notifyPending)
                        toggleRow("普通工具长耗时提醒（默认关闭）", isOn: settingsBinding.notifyStalledTools)
                        toggleRow("任务完成 / 回合结束", isOn: settingsBinding.notifyCompleted)
                        toggleRow("执行出错或工具异常", isOn: settingsBinding.notifyError)
                        toggleRow("阶段性进展轻量提示", isOn: settingsBinding.notifyProgress)
                        Divider().overlay(Color.white.opacity(0.08))
                        toggleRow("同时推送 macOS 系统通知", isOn: settingsBinding.showSystemNotifications)
                    }

                    // Section 3: Sound & Timing
                    settingsCard(title: "提示音与灵敏度") {
                        HStack {
                            Toggle("播放提示音", isOn: settingsBinding.playSound)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.86))
                            Spacer()
                            Picker("", selection: settingsBinding.soundName) {
                                ForEach(AppSettings.availableSounds, id: \.self) { sound in
                                    Text(sound).tag(sound)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 96)
                            .disabled(!controller.settingsStore.settings.playSound)

                            Button("试听") {
                                NotificationManager.shared.playSound(named: controller.settingsStore.settings.soundName)
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.white.opacity(0.12), in: Capsule())
                            .buttonStyle(.plain)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("权限审批等待提醒阈值")
                                    .font(.system(size: 11))
                                    .foregroundStyle(IslandTheme.subtleText)
                                Spacer()
                                Text("\(Int(controller.settingsStore.settings.approvalWaitSeconds)) 秒")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                            }
                            Slider(value: settingsBinding.approvalWaitSeconds, in: 3...30, step: 1)
                                .controlSize(.mini)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("进展浮条自动收起时间")
                                    .font(.system(size: 11))
                                    .foregroundStyle(IslandTheme.subtleText)
                                Spacer()
                                Text("\(Int(controller.settingsStore.settings.autoCollapseSeconds)) 秒")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                            }
                            Slider(value: settingsBinding.autoCollapseSeconds, in: 3...12, step: 1)
                                .controlSize(.mini)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("多任务轮播单条最长时长")
                                    .font(.system(size: 11))
                                    .foregroundStyle(IslandTheme.subtleText)
                                Spacer()
                                Text("\(Int(controller.settingsStore.settings.multiTaskRotateSeconds)) 秒")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                            }
                            Slider(value: settingsBinding.multiTaskRotateSeconds, in: 2...15, step: 1)
                                .controlSize(.mini)
                            Text("多个并行任务时，单条滚动完成后自动切换，最长不超过此时间。")
                                .font(.system(size: 9.5))
                                .foregroundStyle(IslandTheme.mutedText)
                        }
                    }

                    // Section 4: Antigravity Lifecycle Hook Manager
                    settingsCard(title: "Antigravity Hook 实时引擎") {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(controller.monitor.hookStatus.isInstalled ? IslandTheme.emerald : IslandTheme.amber)
                                .frame(width: 7, height: 7)
                            Text(controller.monitor.hookStatus.label)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("~/.gemini/config/hooks.json")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(IslandTheme.mutedText)
                        }

                        Text("安装后仅注入无权限副作用的生命周期 Hook，绝不拦截工具调用，完整保留其他已有 Hook。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(IslandTheme.subtleText)

                        HStack(spacing: 8) {
                            Button {
                                controller.monitor.installHook()
                            } label: {
                                Text(controller.monitor.hookStatus.isInstalled ? "重新同步 Hook" : "一键安装 Hook")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(IslandTheme.cyan, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            if controller.monitor.hookStatus.isInstalled || {
                                if case .outdated = controller.monitor.hookStatus { return true }
                                return false
                            }() {
                                Button {
                                    controller.monitor.uninstallHook()
                                } label: {
                                    Text("卸载 Hook")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(IslandTheme.rose)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(IslandTheme.rose.opacity(0.14), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            Spacer()

                            Button {
                                controller.closeSettings()
                                controller.monitor.runDemoSimulation()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 9))
                                    Text("演示流程")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(.white.opacity(0.88))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if let msg = controller.monitor.hookActionMessage {
                            Text(msg)
                                .font(.system(size: 10))
                                .foregroundStyle(IslandTheme.emerald)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .padding(.top, metrics.hasNotch ? metrics.effectiveMenuBarHeight + 6 : 12)
    }

    private func isFixedScreenSelected(_ screen: ScreenMetrics) -> Bool {
        let cfg = controller.settingsStore.settings
        if let fixedId = cfg.fixedScreenId {
            return fixedId == screen.screenId
        }
        if let fixedName = cfg.fixedScreenName {
            return fixedName == screen.localizedName
        }
        return false
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(IslandTheme.mutedText)
                .textCase(.uppercase)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IslandTheme.cardFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(IslandTheme.cardBorder, lineWidth: 0.6)
        )
    }

    private func toggleRow(_ label: String, isOn: Binding<Bool>) -> some View {
        Toggle(label, isOn: isOn)
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.system(size: 11.5))
            .foregroundStyle(.white.opacity(0.88))
    }
}

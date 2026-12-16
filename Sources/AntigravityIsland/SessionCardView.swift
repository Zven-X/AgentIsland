import AppKit
import SwiftUI
import AntigravityIslandCore

struct SessionCardView: View {
    let session: SessionState
    let tick: Int
    let onOpenSession: () -> Void
    let onMarkRead: () -> Void
    let onDismiss: () -> Void

    @State private var showAllSteps = false
    @State private var copiedFeedback = false

    private var accent: Color {
        IslandTheme.color(for: session.status)
    }

    private var agentAccent: Color {
        IslandTheme.color(for: session.agentKind)
    }

    private var elapsedReferenceDate: Date? {
        if let started = session.startedAt {
            return started
        }
        if session.status.isActive {
            return session.activeToolStartedAt ?? session.updatedAt
        }
        return nil
    }

    private var openTargetLabel: String {
        if session.status.isUrgent {
            return "立即处理"
        }
        if let host = session.hostAppName, !host.isEmpty {
            return "打开 \(host)"
        }
        return "打开 \(session.agentKind.displayName)"
    }

    var body: some View {
        let _ = tick // Re-render relative durations smoothly every second
        VStack(alignment: .leading, spacing: 8) {
            // Top Row: Status + Title + Relative time
            HStack(alignment: .top, spacing: 8) {
                PulsingStatusOrb(
                    color: accent,
                    isAnimating: session.status.isActive,
                    size: 8
                )
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(session.displaySessionName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(JSONHelpers.relativeTimeString(from: session.updatedAt))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(IslandTheme.mutedText)
                    }

                    if let cmd = session.displayCurrentCommand, !cmd.isEmpty, cmd != session.displaySessionName {
                        HStack(spacing: 4) {
                            Image(systemName: "text.bubble")
                                .font(.system(size: 9))
                                .foregroundStyle(IslandTheme.mutedText)
                            Text(cmd)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            AgentBadgeView(agent: session.agentKind, showFullName: true)
                            statusBadge
                            if let ws = session.workspaceName, !ws.isEmpty {
                                metaPill(icon: "folder.fill", text: ws)
                            }
                            if let elapsedRef = elapsedReferenceDate {
                                metaPill(
                                    icon: "timer",
                                    text: JSONHelpers.durationString(since: elapsedRef)
                                )
                            }
                            if let usage = session.tokenUsage, usage.totalTokens > 0 {
                                metaPill(
                                    icon: "chart.bar.fill",
                                    text: "\(JSONHelpers.formatTokenCount(usage.totalTokens)) tok"
                                )
                                .help("输入 \(JSONHelpers.formatTokenCount(usage.inputTokens)) · 输出 \(JSONHelpers.formatTokenCount(usage.outputTokens))")
                            }
                            if let model = session.modelName, !model.isEmpty {
                                metaPill(icon: "cpu", text: model)
                            }
                            if session.source == .demo {
                                metaPill(icon: "wand.and.stars", text: "演示")
                            }
                        }
                    }
                }
            }

            // Urgent Pending Action / Error Callout
            if let pending = session.pendingAction {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: pending.kind == .error ? "exclamationmark.triangle.fill" : "hand.raised.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(pending.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accent)
                            Spacer()
                            Text("已等待 \(JSONHelpers.durationString(since: pending.since))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(accent.opacity(0.85))
                        }
                        Text(pending.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(accent.opacity(0.32), lineWidth: 0.75)
                )
            } else if session.status == .running {
                // Live focus / active tool / thinking bar
                HStack(spacing: 6) {
                    MiniEqualizerBars(color: accent)
                    Text(session.liveProcessSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let preview = session.lastReplyPreview, !preview.isEmpty {
                Text(preview)
                    .font(.system(size: 11))
                    .foregroundStyle(IslandTheme.subtleText)
                    .lineLimit(2)
                    .padding(.leading, 2)
            }

            // Step Progress Section
            if !session.steps.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.1))
                                Capsule()
                                    .fill(accent)
                                    .frame(width: max(4, geo.size.width * (session.progressFraction ?? 0)))
                            }
                        }
                        .frame(height: 4)

                        Text("\(session.displayStepNumber)/\(session.steps.count)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(IslandTheme.subtleText)

                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showAllSteps.toggle()
                            }
                        } label: {
                            Image(systemName: showAllSteps ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(IslandTheme.mutedText)
                        }
                        .buttonStyle(.plain)
                    }

                    let visibleSteps = showAllSteps ? session.steps : collapsedVisibleSteps
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(visibleSteps) { step in
                            HStack(spacing: 5) {
                                stepIcon(for: step.status)
                                Text("\(step.index + 1).")
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(
                                        step.status == .inProgress
                                            ? IslandTheme.cyan
                                            : IslandTheme.mutedText
                                    )
                                Text(step.title)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(
                                        step.status == .inProgress
                                            ? Color.white.opacity(0.95)
                                            : (step.status == .done ? Color.white.opacity(0.5) : Color.white.opacity(0.68))
                                    )
                                    .strikethrough(step.status == .done, color: Color.white.opacity(0.3))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }

            // Footer Actions
            HStack(spacing: 6) {
                Button(action: onOpenSession) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.forward.app.fill")
                            .font(.system(size: 10))
                        Text(openTargetLabel)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(session.status.isUrgent ? Color.black : Color.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        session.status.isUrgent ? accent : Color.white.opacity(0.13),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)

                if let wsPath = session.workspacePath {
                    Button {
                        AntigravityActivator.revealWorkspace(wsPath)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5))
                            .foregroundStyle(IslandTheme.subtleText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4.5)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("在 Finder 中打开工作区")
                }

                Button {
                    copySummaryToPasteboard()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(copiedFeedback ? "已复制" : "复制")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(copiedFeedback ? IslandTheme.emerald : IslandTheme.subtleText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4.5)
                    .background(
                        copiedFeedback ? IslandTheme.emerald.opacity(0.16) : Color.white.opacity(0.08),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .help("复制会话摘要与 ID")

                Spacer()

                if session.unreadAlert {
                    Button(action: onMarkRead) {
                        Text("已读")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(IslandTheme.subtleText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(IslandTheme.mutedText)
                        .padding(6)
                        .background(Color.white.opacity(0.06), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("关闭此会话卡片")
            }
            .padding(.top, 1)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(IslandTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    session.status.isUrgent ? accent.opacity(0.42) : agentAccent.opacity(0.18),
                    lineWidth: session.status.isUrgent ? 1.0 : 0.7
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            onOpenSession()
        }
    }

    private func copySummaryToPasteboard() {
        var parts = [
            "[\(session.agentKind.displayName)] \(session.displaySessionName)",
            "状态: \(session.status.displayTitle)"
        ]
        if let ws = session.workspaceName, !ws.isEmpty {
            parts.append("工作区: \(ws)")
        }
        parts.append("摘要: \(session.liveProcessSummary)")
        parts.append("ID: \(session.id)")

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(parts.joined(separator: " | "), forType: .string)

        copiedFeedback = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            copiedFeedback = false
        }
    }

    private var collapsedVisibleSteps: [StepItem] {
        let all = session.steps
        guard all.count > 3 else { return all }
        if let activeIdx = all.firstIndex(where: { $0.status == .inProgress }) {
            let start = max(0, min(activeIdx - 1, all.count - 3))
            return Array(all[start..<(start + 3)])
        }
        return Array(all.prefix(3))
    }

    private var statusBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: IslandTheme.iconName(for: session.status))
                .font(.system(size: 8.5, weight: .bold))
            Text(session.status.displayTitle)
                .font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(accent.opacity(0.16), in: Capsule())
    }

    private func metaPill(icon: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8.5))
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(IslandTheme.subtleText)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.white.opacity(0.07), in: Capsule())
    }

    @ViewBuilder
    private func stepIcon(for status: StepStatus) -> some View {
        switch status {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(IslandTheme.emerald)
        case .inProgress:
            Image(systemName: "circle.inset.filled")
                .font(.system(size: 9.5))
                .foregroundStyle(IslandTheme.cyan)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(IslandTheme.rose)
        case .skipped:
            Image(systemName: "minus.circle")
                .font(.system(size: 9.5))
                .foregroundStyle(IslandTheme.mutedText)
        case .pending:
            Image(systemName: "circle")
                .font(.system(size: 9.5))
                .foregroundStyle(IslandTheme.mutedText)
        }
    }
}

import SwiftUI
import AntigravityIslandCore

enum IslandTheme {
    static let bodyFill = Color(red: 0.038, green: 0.041, blue: 0.052)
    static let cardFill = Color.white.opacity(0.065)
    static let cardBorder = Color.white.opacity(0.09)
    static let subtleText = Color.white.opacity(0.58)
    static let mutedText = Color.white.opacity(0.38)

    static let cyan = Color(red: 0.25, green: 0.79, blue: 1.0)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.20)
    static let emerald = Color(red: 0.22, green: 0.88, blue: 0.56)
    static let rose = Color(red: 1.0, green: 0.35, blue: 0.40)
    static let slate = Color.white.opacity(0.45)

    static func color(for status: SessionStatus) -> Color {
        switch status {
        case .running: return cyan
        case .waitingForInput, .needsApproval: return amber
        case .completed: return emerald
        case .error: return rose
        case .idle: return slate
        }
    }

    static func color(for kind: AlertEventKind) -> Color {
        switch kind {
        case .pendingAction: return amber
        case .completed: return emerald
        case .error: return rose
        case .progress: return cyan
        }
    }

    static func iconName(for status: SessionStatus) -> String {
        switch status {
        case .running: return "sparkles"
        case .waitingForInput: return "hand.raised.fill"
        case .needsApproval: return "exclamationmark.shield.fill"
        case .completed: return "checkmark.circle.fill"
        case .error: return "xmark.octagon.fill"
        case .idle: return "moon.stars.fill"
        }
    }

    static func iconName(for kind: AlertEventKind) -> String {
        switch kind {
        case .pendingAction: return "bell.badge.fill"
        case .completed: return "checkmark.seal.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .progress: return "arrow.trianglehead.2.clockwise.rotate.90"
        }
    }
}

struct PulsingStatusOrb: View {
    let color: Color
    let isAnimating: Bool
    var size: CGFloat = 9

    @State private var pulse = false

    var body: some View {
        ZStack {
            if isAnimating {
                Circle()
                    .fill(color.opacity(0.35))
                    .frame(width: size * 2.1, height: size * 2.1)
                    .scaleEffect(pulse ? 1.25 : 0.75)
                    .opacity(pulse ? 0.0 : 0.75)
                    .animation(
                        .easeOut(duration: 1.35).repeatForever(autoreverses: false),
                        value: pulse
                    )
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .shadow(color: color.opacity(0.75), radius: isAnimating ? 4 : 2)
        }
        .frame(width: size * 2.1, height: size * 2.1)
        .onAppear {
            if isAnimating { pulse = true }
        }
        .onChange(of: isAnimating) { _, active in
            pulse = active
        }
    }
}

struct MiniEqualizerBars: View {
    let color: Color
    @State private var phase = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1)
                    .fill(color)
                    .frame(
                        width: 2.2,
                        height: phase ? heightsA[idx] : heightsB[idx]
                    )
                    .animation(
                        .easeInOut(duration: 0.45 + Double(idx) * 0.12)
                            .repeatForever(autoreverses: true),
                        value: phase
                    )
            }
        }
        .frame(height: 12)
        .onAppear { phase = true }
    }

    private let heightsA: [CGFloat] = [5, 11, 7]
    private let heightsB: [CGFloat] = [11, 5, 10]
}

/// Smooth horizontal marquee ticker for compact Dynamic Island text that overflows its pill width.
struct MarqueeText: View {
    let text: String
    let font: Font
    let color: Color
    var speed: CGFloat = 28
    var gap: CGFloat = 28
    var initialPause: Double = 1.0

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var startDate: Date = Date()

    private var shouldScroll: Bool {
        containerWidth > 0 && textWidth > containerWidth + 1
    }

    var body: some View {
        // Use a hidden single-line template to lock exact natural line height without expanding vertically.
        Text("Ag")
            .font(font)
            .lineLimit(1)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { containerWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, newW in containerWidth = newW }
                }
            )
            .overlay(alignment: .leading) {
                // Hidden intrinsic width measurer
                Text(text)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .hidden()
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { textWidth = geo.size.width }
                                .onChange(of: geo.size.width) { _, newW in textWidth = newW }
                        }
                    )
            }
            .overlay(alignment: .leading) {
                if shouldScroll {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let elapsed = max(0, context.date.timeIntervalSince(startDate))
                        let cycleDistance = textWidth + gap
                        let scrollDuration = Double(cycleDistance / max(1, speed))
                        let totalCycle = initialPause + scrollDuration
                        let phase = totalCycle > 0 ? elapsed.truncatingRemainder(dividingBy: totalCycle) : 0
                        let offsetX: CGFloat = phase <= initialPause ? 0 : -CGFloat(phase - initialPause) * speed

                        HStack(spacing: gap) {
                            Text(text)
                                .font(font)
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Text(text)
                                .font(font)
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .offset(x: offsetX)
                    }
                    .frame(width: containerWidth, alignment: .leading)
                    .clipped()
                    .mask(edgeFadeMask)
                } else {
                    Text(text)
                        .font(font)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .onAppear { startDate = Date() }
            .onChange(of: text) { _, _ in startDate = Date() }
    }

    private var edgeFadeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .black, location: 0.05),
                .init(color: .black, location: 0.92),
                .init(color: .clear, location: 1.0)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

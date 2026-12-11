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

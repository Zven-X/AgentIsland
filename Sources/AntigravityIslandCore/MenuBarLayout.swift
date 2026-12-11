import Foundation
import CoreGraphics

public struct ScreenMetrics: Equatable, Sendable {
    public var screenId: String
    public var localizedName: String
    public var frame: CGRect
    public var visibleFrame: CGRect
    public var hasNotch: Bool
    public var notchWidth: CGFloat
    public var notchHeight: CGFloat
    public var leftMenuAreaWidth: CGFloat
    public var rightMenuAreaWidth: CGFloat

    public init(
        screenId: String,
        localizedName: String,
        frame: CGRect,
        visibleFrame: CGRect,
        hasNotch: Bool,
        notchWidth: CGFloat,
        notchHeight: CGFloat,
        leftMenuAreaWidth: CGFloat,
        rightMenuAreaWidth: CGFloat
    ) {
        self.screenId = screenId
        self.localizedName = localizedName
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.hasNotch = hasNotch
        self.notchWidth = notchWidth
        self.notchHeight = notchHeight
        self.leftMenuAreaWidth = leftMenuAreaWidth
        self.rightMenuAreaWidth = rightMenuAreaWidth
    }

    /// Actual macOS menu bar height on this screen (0 when auto-hidden or in full screen).
    public var detectedMenuBarHeight: CGFloat {
        max(0, frame.maxY - visibleFrame.maxY)
    }

    /// Effective menu bar band height used for fitting the compact pill cleanly.
    public var effectiveMenuBarHeight: CGFloat {
        if hasNotch {
            return max(notchHeight, detectedMenuBarHeight, 32)
        }
        return detectedMenuBarHeight >= 18 ? detectedMenuBarHeight : 25
    }

    public var resolutionLabel: String {
        "\(Int(frame.width))×\(Int(frame.height))"
    }

    public var displayLabel: String {
        let suffix = hasNotch ? " · 刘海屏" : ""
        return "\(localizedName) (\(resolutionLabel))\(suffix)"
    }
}

public struct CompactPillLayout: Equatable, Sendable {
    public var width: CGFloat
    public var height: CGFloat
    /// Distance from `screen.frame.maxY` to the top edge of the pill.
    public var topInset: CGFloat
    /// Wing width on each side of the notch (0 on non-notch displays).
    public var notchWingWidth: CGFloat
    /// Whether the top edge attaches flush to the top of the screen.
    public var isFlushTop: Bool

    public init(
        width: CGFloat,
        height: CGFloat,
        topInset: CGFloat,
        notchWingWidth: CGFloat,
        isFlushTop: Bool
    ) {
        self.width = width
        self.height = height
        self.topInset = topInset
        self.notchWingWidth = notchWingWidth
        self.isFlushTop = isFlushTop
    }
}

public enum MenuBarLayoutCalculator {
    /// Computes a compact pill size that strictly respects the screen's menu bar height and safe available width.
    public static func compactLayout(
        for metrics: ScreenMetrics,
        hasActiveSessions: Bool,
        widthMode: MenuBarWidthMode
    ) -> CompactPillLayout {
        let scale = CGFloat(widthMode.widthScale)

        if metrics.hasNotch {
            let minSide = min(metrics.leftMenuAreaWidth, metrics.rightMenuAreaWidth)
            // Keep at least ~76% of each side of the menu bar free for app menus & status icons
            let maxSafeWing = max(44, min(minSide * 0.24, 118))
            let baseWing: CGFloat = hasActiveSessions ? 78 : 56
            let wing = floor(min(max(44, baseWing * scale), maxSafeWing))
            let totalWidth = floor(metrics.notchWidth + wing * 2)
            let height = floor(metrics.effectiveMenuBarHeight)

            return CompactPillLayout(
                width: totalWidth,
                height: height,
                topInset: 0,
                notchWingWidth: wing,
                isFlushTop: true
            )
        } else {
            let barH = metrics.effectiveMenuBarHeight
            // Fit neatly inside the macOS menu bar height so it never covers window titlebars underneath
            let pillH = floor(max(22, min(barH - 2, 30)))
            let topInset = max(1, floor((barH - pillH) / 2))

            // Safe center window between left app menus (~36%) and right menu bar status items (~26%)
            let safeCenterWidth = max(148, min(metrics.frame.width * 0.28, 380))
            let baseWidth: CGFloat = hasActiveSessions ? 236 : 182
            let width = floor(min(max(148, baseWidth * scale), safeCenterWidth))

            return CompactPillLayout(
                width: width,
                height: pillH,
                topInset: topInset,
                notchWingWidth: 0,
                isFlushTop: false
            )
        }
    }

    /// Computes clamped expanded/toast/settings size for a given screen.
    public static func clampedOverlaySize(
        desiredWidth: CGFloat,
        desiredContentHeight: CGFloat,
        metrics: ScreenMetrics
    ) -> CGSize {
        let topPad: CGFloat = metrics.hasNotch ? metrics.effectiveMenuBarHeight : 4
        let maxW = max(320, metrics.frame.width - 32)
        let maxH = max(240, metrics.frame.height - 72)
        return CGSize(
            width: floor(min(desiredWidth, maxW)),
            height: floor(min(topPad + desiredContentHeight, maxH))
        )
    }
}

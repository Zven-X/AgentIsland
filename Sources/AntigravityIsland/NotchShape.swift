import SwiftUI

/// Dual-geometry Dynamic Island silhouette:
/// - `isNotchMode == true`: flush-top MacBook notch shape with concave upper outer "ears"
///   that flare strictly *inside* the allocated view bounds, and convex bottom corners.
/// - `isNotchMode == false`: floating pill / card with convex rounded corners on all 4 corners.
struct NotchShape: InsettableShape {
    var isNotchMode: Bool
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var insetAmount: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func inset(by amount: CGFloat) -> NotchShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard r.width > 0, r.height > 0 else { return Path() }

        if !isNotchMode {
            let tr = max(0, min(topCornerRadius - insetAmount, min(r.width, r.height) / 2))
            let br = max(0, min(bottomCornerRadius - insetAmount, min(r.width, r.height) / 2))
            return UnevenRoundedRectangle(
                topLeadingRadius: tr,
                bottomLeadingRadius: br,
                bottomTrailingRadius: br,
                topTrailingRadius: tr,
                style: .continuous
            ).path(in: r)
        }

        let tr = max(0, min(topCornerRadius, r.width / 4, r.height / 2))
        let bodyWidth = max(0, r.width - 2 * tr)
        let rawBottom = max(0, bottomCornerRadius - insetAmount)
        let br = max(0, min(rawBottom, bodyWidth / 2, max(0, r.height - tr)))
        let k: CGFloat = 0.55228475

        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))

        if tr > 0 {
            path.addCurve(
                to: CGPoint(x: r.maxX - tr, y: r.minY + tr),
                control1: CGPoint(x: r.maxX - tr * k, y: r.minY),
                control2: CGPoint(x: r.maxX - tr, y: r.minY + tr * (1 - k))
            )
        }

        path.addLine(to: CGPoint(x: r.maxX - tr, y: r.maxY - br))

        if br > 0 {
            path.addCurve(
                to: CGPoint(x: r.maxX - tr - br, y: r.maxY),
                control1: CGPoint(x: r.maxX - tr, y: r.maxY - br * (1 - k)),
                control2: CGPoint(x: r.maxX - tr - br * (1 - k), y: r.maxY)
            )
        }

        path.addLine(to: CGPoint(x: r.minX + tr + br, y: r.maxY))

        if br > 0 {
            path.addCurve(
                to: CGPoint(x: r.minX + tr, y: r.maxY - br),
                control1: CGPoint(x: r.minX + tr + br * (1 - k), y: r.maxY),
                control2: CGPoint(x: r.minX + tr, y: r.maxY - br * (1 - k))
            )
        }

        path.addLine(to: CGPoint(x: r.minX + tr, y: r.minY + tr))

        if tr > 0 {
            path.addCurve(
                to: CGPoint(x: r.minX, y: r.minY),
                control1: CGPoint(x: r.minX + tr, y: r.minY + tr * (1 - k)),
                control2: CGPoint(x: r.minX + tr * k, y: r.minY)
            )
        }

        path.closeSubpath()
        return path
    }
}

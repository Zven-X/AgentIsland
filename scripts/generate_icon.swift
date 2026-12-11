import CoreGraphics
import Foundation
import ImageIO

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

// Standard Apple ICNS PNG chunk types
let specs: [(chunkType: String, size: Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

func renderPNGData(pixelSize: Int) -> Data? {
    let s = CGFloat(pixelSize)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: pixelSize * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo.rawValue
    ) else { return nil }

    // Background rounded squircle
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.23
    let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let bgColors = [
        CGColor(colorSpace: colorSpace, components: [0.06, 0.08, 0.14, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.02, 0.025, 0.04, 1.0])!
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: s / 2, y: s), end: CGPoint(x: s / 2, y: 0), options: [])
    }

    let glowColors = [
        CGColor(colorSpace: colorSpace, components: [0.22, 0.78, 1.0, 0.36])!,
        CGColor(colorSpace: colorSpace, components: [0.22, 0.78, 1.0, 0.0])!
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            radial,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.54),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.54),
            endRadius: s * 0.44,
            options: []
        )
    }
    ctx.restoreGState()

    // Rim border
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.45, 0.85, 1.0, 0.35])!)
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()

    // Dynamic Island pill silhouette
    let pillW = s * 0.56
    let pillH = s * 0.21
    let pillRect = CGRect(x: (s - pillW) / 2, y: s * 0.52, width: pillW, height: pillH)
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
    ctx.addPath(pillPath)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.01, 0.01, 0.02, 0.96])!)
    ctx.fillPath()
    ctx.addPath(pillPath)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.25, 0.80, 1.0, 0.78])!)
    ctx.setLineWidth(max(1.0, s * 0.016))
    ctx.strokePath()

    // Cyan status orb
    let orbD = pillH * 0.44
    let orbRect = CGRect(x: pillRect.minX + pillH * 0.32, y: pillRect.midY - orbD / 2, width: orbD, height: orbD)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.25, 0.82, 1.0, 1.0])!)
    ctx.fillEllipse(in: orbRect)

    // Amber alert dot
    let dotD = pillH * 0.34
    let dotRect = CGRect(x: pillRect.maxX - pillH * 0.32 - dotD, y: pillRect.midY - dotD / 2, width: dotD, height: dotD)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [1.0, 0.72, 0.20, 1.0])!)
    ctx.fillEllipse(in: dotRect)

    // Orbital arc below pill
    ctx.saveGState()
    ctx.translateBy(x: s * 0.5, y: s * 0.33)
    ctx.rotate(by: -0.18)
    let arcRect = CGRect(x: -s * 0.24, y: -s * 0.075, width: s * 0.48, height: s * 0.15)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.35, 0.88, 0.98, 0.88])!)
    ctx.setLineWidth(max(1.2, s * 0.024))
    ctx.strokeEllipse(in: arcRect)
    ctx.restoreGState()

    guard let image = ctx.makeImage() else { return nil }
    let mutableData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutableData, "public.png" as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return mutableData as Data
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var body = Data()
var cachedBySize: [Int: Data] = [:]

for spec in specs {
    let pngData: Data
    if let existing = cachedBySize[spec.size] {
        pngData = existing
    } else if let rendered = renderPNGData(pixelSize: spec.size) {
        cachedBySize[spec.size] = rendered
        pngData = rendered
    } else {
        fputs("Failed to render \(spec.size)px icon\n", stderr)
        exit(1)
    }
    body.append(contentsOf: spec.chunkType.utf8)
    appendUInt32BE(UInt32(8 + pngData.count), to: &body)
    body.append(pngData)
}

var icns = Data("icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)
try icns.write(to: outputURL, options: .atomic)

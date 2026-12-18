import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputICNSPath = CommandLine.arguments[1]

func renderPNG(size: Int, scale: Int) -> Data? {
    let px = size * scale
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let f = CGFloat(px)
    let pad = f * 0.08
    let rect = CGRect(x: pad, y: pad, width: f - pad * 2, height: f - pad * 2)
    let radius = f * 0.22

    // Outer squircle background gradient
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0),
        CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: f), end: CGPoint(x: 0, y: 0), options: [])
    }
    ctx.restoreGState()

    // Subtle border
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1, f * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // Inner trackpad frame
    let padInset = f * 0.20
    let tpRect = CGRect(x: padInset, y: padInset, width: f - padInset * 2, height: f - padInset * 2)
    let tpPath = CGPath(roundedRect: tpRect, cornerWidth: f * 0.10, cornerHeight: f * 0.10, transform: nil)
    ctx.saveGState()
    ctx.addPath(tpPath)
    ctx.setFillColor(CGColor(red: 0.18, green: 0.21, blue: 0.28, alpha: 0.85))
    ctx.fillPath()
    ctx.addPath(tpPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1, f * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // Right edge volume bar
    let barW = f * 0.075
    let rightBar = CGRect(x: tpRect.maxX - barW - f * 0.055, y: tpRect.minY + f * 0.12, width: barW, height: tpRect.height - f * 0.24)
    let rightPath = CGPath(roundedRect: rightBar, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)
    ctx.saveGState()
    ctx.addPath(rightPath)
    ctx.setFillColor(CGColor(red: 0.24, green: 0.66, blue: 1.0, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Left edge brightness bar
    let leftBar = CGRect(x: tpRect.minX + f * 0.055, y: tpRect.minY + f * 0.16, width: barW, height: tpRect.height - f * 0.32)
    let leftPath = CGPath(roundedRect: leftBar, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)
    ctx.saveGState()
    ctx.addPath(leftPath)
    ctx.setFillColor(CGColor(red: 1.0, green: 0.78, blue: 0.28, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Top edge keyboard backlight bar
    let topBarH = f * 0.065
    let topBar = CGRect(x: tpRect.minX + f * 0.16, y: tpRect.maxY - topBarH - f * 0.055, width: tpRect.width - f * 0.32, height: topBarH)
    let topPath = CGPath(roundedRect: topBar, cornerWidth: topBarH / 2, cornerHeight: topBarH / 2, transform: nil)
    ctx.saveGState()
    ctx.addPath(topPath)
    ctx.setFillColor(CGColor(red: 0.72, green: 0.48, blue: 1.0, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Center touch dot
    let dotR = f * 0.065
    let dotRect = CGRect(x: f / 2 - dotR, y: f / 2 - dotR - f * 0.02, width: dotR * 2, height: dotR * 2)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
    ctx.fillEllipse(in: dotRect)

    guard let cgImage = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])
}

func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

let entries: [(osType: String, size: Int, scale: Int)] = [
    ("icp4", 16, 1),
    ("ic11", 16, 2),
    ("icp5", 32, 1),
    ("ic12", 32, 2),
    ("ic07", 128, 1),
    ("ic13", 128, 2),
    ("ic08", 256, 1),
    ("ic14", 256, 2),
    ("ic09", 512, 1),
    ("ic10", 512, 2)
]

var body = Data()
for entry in entries {
    if let png = renderPNG(size: entry.size, scale: entry.scale) {
        body.append(contentsOf: entry.osType.utf8)
        appendUInt32BE(&body, UInt32(8 + png.count))
        body.append(png)
    }
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(&icns, UInt32(8 + body.count))
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputICNSPath))
print("Generated ICNS at \(outputICNSPath) (\(icns.count) bytes)")

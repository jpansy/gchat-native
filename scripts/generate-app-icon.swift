// Draws the app icon and writes every size to the asset catalog.
// Usage: swift scripts/generate-app-icon.swift
//
// The motif is a Mac window that is also a speech bubble.

import AppKit

let output = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "GChatNative/Assets.xcassets/AppIcon.appiconset")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
        green: CGFloat(hex >> 8 & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Draws on a 1024 point canvas with the origin at the bottom left.
func draw(in context: CGContext) {
    let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    let tile = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.3))
    context.addPath(tile)
    context.setFillColor(color(0x5B2A6E))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tile)
    context.clip()
    let gradient = CGGradient(
        colorsSpace: sRGB,
        colors: [color(0xFF8A5C), color(0xC7466F), color(0x4A2370)] as CFArray,
        locations: [0, 0.5, 1]
    )!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 160, y: 924), end: CGPoint(x: 864, y: 100), options: []
    )
    context.restoreGState()

    // Window with a speech bubble tail
    let body = CGRect(x: 232, y: 350, width: 560, height: 400)
    let tail = CGMutablePath()
    tail.move(to: CGPoint(x: 570, y: 370))
    tail.addLine(to: CGPoint(x: 712, y: 370))
    tail.addLine(to: CGPoint(x: 712, y: 238))
    tail.closeSubpath()
    let window = rounded(body, 72).union(tail)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: color(0x2A0F3F, 0.45))
    context.addPath(window)
    context.setFillColor(color(0xFFF8F3))
    context.fillPath()
    context.restoreGState()

    // Title bar
    context.saveGState()
    context.addPath(window)
    context.clip()
    context.setFillColor(color(0xF3DCD5))
    context.fill(CGRect(x: 232, y: 650, width: 560, height: 100))
    context.restoreGState()
    context.setFillColor(color(0x4A2370))
    for x in [300, 356, 412] {
        context.fillEllipse(in: CGRect(x: x - 17, y: 683, width: 34, height: 34))
    }

    // Two lines of text
    context.setFillColor(color(0xC7466F))
    context.addPath(rounded(CGRect(x: 300, y: 540, width: 424, height: 44), 22))
    context.fillPath()
    context.setFillColor(color(0xE9A493))
    context.addPath(rounded(CGRect(x: 300, y: 444, width: 270, height: 44), 22))
    context.fillPath()
}

func png(pixels: Int) -> Data {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.interpolationQuality = .high
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(in: context)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon-\(points)@\(scale)x.png"
        try png(pixels: points * scale).write(to: output.appending(path: name))
        images.append([
            "filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)",
        ])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: output.appending(path: "Contents.json"))

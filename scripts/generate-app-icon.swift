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

/// Core Graphics does not scale shadows with the drawing.
func setShadow(in context: CGContext, y: CGFloat, blur: CGFloat, color: CGColor) {
    let scale = context.ctm.a
    context.setShadow(offset: CGSize(width: 0, height: y * scale), blur: blur * scale, color: color)
}

/// Draws on a 1024 point canvas with the origin at the bottom left.
func draw(in context: CGContext) {
    let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    let tile = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
    context.saveGState()
    setShadow(in: context, y: -10, blur: 24, color: color(0x000000, 0.3))
    context.addPath(tile)
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tile)
    context.clip()
    let gradient = CGGradient(
        colorsSpace: sRGB,
        colors: [color(0xFFFFFF), color(0xF1F4F2)] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: []
    )
    // Keeps the edge visible on a white background. Half of the line is clipped.
    context.addPath(tile)
    context.setStrokeColor(color(0x0B3D24, 0.16))
    context.setLineWidth(8)
    context.strokePath()
    context.restoreGState()

    // Window with a speech bubble tail
    let body = CGRect(x: 212, y: 350, width: 600, height: 420)
    let tail = CGMutablePath()
    tail.move(to: CGPoint(x: 570, y: 370))
    tail.addLine(to: CGPoint(x: 712, y: 370))
    tail.addLine(to: CGPoint(x: 712, y: 238))
    tail.closeSubpath()
    let window = rounded(body, 72).union(tail)
    context.saveGState()
    setShadow(in: context, y: -10, blur: 28, color: color(0x0B3D24, 0.28))
    context.addPath(window)
    context.setFillColor(color(0x148A4A))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(window)
    context.clip()
    let green = CGGradient(
        colorsSpace: sRGB, colors: [color(0x35C274), color(0x148A4A)] as CFArray, locations: [0, 1]
    )!
    context.drawLinearGradient(
        green, start: CGPoint(x: 512, y: 750), end: CGPoint(x: 512, y: 238), options: []
    )
    context.restoreGState()

    // Title bar
    context.saveGState()
    context.addPath(window)
    context.clip()
    context.setFillColor(color(0x0B6B38))
    context.fill(CGRect(x: 212, y: 662, width: 600, height: 108))
    context.restoreGState()
    context.setFillColor(color(0xFFFFFF))
    for x in [286, 344, 402] {
        context.fillEllipse(in: CGRect(x: x - 17, y: 699, width: 34, height: 34))
    }

    // Two lines of text
    context.setFillColor(color(0xFFFFFF))
    context.addPath(rounded(CGRect(x: 280, y: 548, width: 464, height: 48), 24))
    context.fillPath()
    context.setFillColor(color(0xFFFFFF, 0.72))
    context.addPath(rounded(CGRect(x: 280, y: 446, width: 300, height: 48), 24))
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

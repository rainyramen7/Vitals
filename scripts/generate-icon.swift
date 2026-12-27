#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Generates Vitals' Nordic Fjord Slate + Glacier Blue monoline fish macOS app icon.
// Outputs:
//   - Resources/AppIcon.icns (all standard macOS iconset sizes)
//   - docs/assets/icon.png   (512x512 preview for README)

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()

let resourcesDir = repoRoot.appendingPathComponent("Resources", isDirectory: true)
let assetsDir = repoRoot.appendingPathComponent("docs/assets", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")
let readmeIconURL = assetsDir.appendingPathComponent("icon.png")

try fileManager.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
try fileManager.createDirectory(at: assetsDir, withIntermediateDirectories: true)

func cgColor(hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, alpha])!
}

/// Builds a smooth macOS-style continuous rounded rectangle path.
func makeSquirclePath(rect: CGRect, radius: CGFloat) -> CGPath {
    let bezier = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    // Convert NSBezierPath to CGPath cleanly on macOS 14+
    return bezier.cgPath
}

func renderIconCGImage(pixelSize: Int, scaleFactor: Int) -> CGImage {
    let s = CGFloat(pixelSize)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create CGContext for size \(pixelSize)")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Clear transparent canvas
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // Use standard macOS HIG icon grid (824x824 inside 1024x1024 canvas, corner radius ~185)
    let scale = s / 1024.0
    let tileRect = CGRect(
        x: 100.0 * scale,
        y: 100.0 * scale,
        width: 824.0 * scale,
        height: 824.0 * scale
    )
    let cornerRadius = 185.0 * scale
    let squircle = makeSquirclePath(rect: tileRect, radius: cornerRadius)

    // Subtle soft drop shadow for native Dock/Finder lift
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18.0 * scale),
        blur: 32.0 * scale,
        color: cgColor(hex: 0x05080C, alpha: 0.48)
    )
    ctx.addPath(squircle)
    ctx.setFillColor(cgColor(hex: 0x1A1F24))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for interior artwork
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Vertical Fjord Slate gradient (lighter cool slate top -> deep fjord bottom)
    let bgGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            cgColor(hex: 0x26303A),
            cgColor(hex: 0x1B2229),
            cgColor(hex: 0x14191F)
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: tileRect.midX, y: tileRect.maxY),
        end: CGPoint(x: tileRect.midX, y: tileRect.minY),
        options: []
    )

    // Soft Glacier Blue ambient glow behind the fish emblem
    let glowGradient = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            cgColor(hex: 0x7CC4FA, alpha: 0.16),
            cgColor(hex: 0x7CC4FA, alpha: 0.05),
            cgColor(hex: 0x7CC4FA, alpha: 0.0)
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: CGPoint(x: tileRect.midX, y: tileRect.midY + 6.0 * scale),
        startRadius: 0.0,
        endCenter: CGPoint(x: tileRect.midX, y: tileRect.midY),
        endRadius: 360.0 * scale,
        options: [.drawsAfterEndLocation]
    )

    // Flip to y-down inside tile so exact F1 fish SVG coordinates match FishMarkView verbatim
    ctx.saveGState()
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: 1, y: -1)

    // Extended viewBox `x: -7...27.5, y: -3.2...17.4` centered inside tile with generous Nordic breathing room
    let vbMinX: CGFloat = -6.8
    let vbMinY: CGFloat = -2.8
    let vbWidth: CGFloat = 34.0
    let vbHeight: CGFloat = 19.6
    let artworkWidth = tileRect.width * 0.72
    let artworkScale = artworkWidth / vbWidth
    let artworkHeight = vbHeight * artworkScale
    let originX = tileRect.midX - artworkWidth / 2.0 - vbMinX * artworkScale
    let originY = tileRect.midY - artworkHeight / 2.0 - vbMinY * artworkScale

    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: originX + x * artworkScale, y: originY + y * artworkScale)
    }

    // Subtle Nordic hairline waterline beneath the fish (quiet context, low opacity)
    if pixelSize >= 64 {
        let wavePath = CGMutablePath()
        wavePath.move(to: pt(0.5, 16.0))
        wavePath.addQuadCurve(to: pt(7.5, 16.0), control: pt(4.0, 14.8))
        wavePath.addQuadCurve(to: pt(14.5, 16.0), control: pt(11.0, 17.2))
        wavePath.addQuadCurve(to: pt(21.5, 16.0), control: pt(18.0, 14.8))
        ctx.addPath(wavePath)
        ctx.setStrokeColor(cgColor(hex: 0x8DC2B3, alpha: 0.28))
        ctx.setLineWidth(max(1.0, 0.75 * artworkScale))
        ctx.setLineCap(.round)
        ctx.strokePath()
    }

    // Exact F1 Monoline Fish stroke (slightly heavier at tiny icon sizes for crisp legibility)
    let strokeMultiplier: CGFloat = pixelSize <= 32 ? 2.15 : 1.75
    let fishStrokeWidth = max(1.3, strokeMultiplier * artworkScale)
    let fishColor = cgColor(hex: 0x7CC4FA)

    // Faint translucent tint inside the body for depth at larger sizes
    let bodyPath = CGMutablePath()
    bodyPath.move(to: pt(2, 8))
    bodyPath.addCurve(to: pt(19.5, 8), control1: pt(6, 2.5), control2: pt(14, 2))
    bodyPath.addCurve(to: pt(2, 8), control1: pt(14, 14), control2: pt(6, 13.5))
    bodyPath.closeSubpath()

    ctx.addPath(bodyPath)
    ctx.setFillColor(cgColor(hex: 0x7CC4FA, alpha: 0.08))
    ctx.fillPath()

    // Main outline (body + tail)
    let outlinePath = CGMutablePath()
    outlinePath.addPath(bodyPath)
    outlinePath.move(to: pt(19.5, 8))
    outlinePath.addLine(to: pt(25.5, 3.5))
    outlinePath.addLine(to: pt(24, 8))
    outlinePath.addLine(to: pt(25.5, 12.5))
    outlinePath.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: pixelSize >= 64 ? 14.0 * scale : 0.0,
        color: cgColor(hex: 0x7CC4FA, alpha: 0.35)
    )
    ctx.addPath(outlinePath)
    ctx.setStrokeColor(fishColor)
    ctx.setLineWidth(fishStrokeWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Eye dot
    let eyeR = (pixelSize <= 32 ? 1.2 : 1.05) * artworkScale
    let eyeC = pt(8.0, 7.2)
    ctx.addEllipse(in: CGRect(x: eyeC.x - eyeR, y: eyeC.y - eyeR, width: eyeR * 2, height: eyeR * 2))
    ctx.setFillColor(fishColor)
    ctx.fillPath()

    // Rising Bubble 1 (lower, filled sage-glacier accent)
    let b1R = (pixelSize <= 32 ? 1.75 : 1.65) * artworkScale
    let b1C = pt(-1.6, 3.6)
    let b1Rect = CGRect(x: b1C.x - b1R, y: b1C.y - b1R, width: b1R * 2, height: b1R * 2)
    ctx.addEllipse(in: b1Rect)
    ctx.setFillColor(cgColor(hex: 0x8DC2B3, alpha: 0.92))
    ctx.fillPath()

    // Rising Bubble 2 (upper, hollow Glacier Blue ring — crisp thin wall for airy hole)
    let b2R = (pixelSize <= 32 ? 1.4 : 1.35) * artworkScale
    let b2C = pt(-4.2, -0.3)
    let b2Rect = CGRect(x: b2C.x - b2R, y: b2C.y - b2R, width: b2R * 2, height: b2R * 2)
    ctx.addEllipse(in: b2Rect)
    ctx.setStrokeColor(cgColor(hex: 0x7CC4FA, alpha: 0.95))
    ctx.setLineWidth(max(1.0, (pixelSize <= 32 ? 0.95 : 0.78) * artworkScale))
    ctx.strokePath()

    ctx.restoreGState() // end y-down artwork

    // Subtle inner rim highlight (top brighter, bottom dimmer)
    let rimRect = tileRect.insetBy(dx: 1.5 * scale, dy: 1.5 * scale)
    let rimPath = makeSquirclePath(rect: rimRect, radius: max(1, cornerRadius - 1.5 * scale))
    ctx.addPath(rimPath)
    ctx.setStrokeColor(cgColor(hex: 0xE6EAED, alpha: 0.14))
    ctx.setLineWidth(max(1.0, 3.0 * scale))
    ctx.strokePath()

    ctx.restoreGState() // end squircle clip

    guard let cgImage = ctx.makeImage() else {
        fatalError("Failed to create CGImage for size \(pixelSize)")
    }
    return cgImage
}

func encodePNG(cgImage: CGImage, pixelSize: Int, scaleFactor: Int) -> Data {
    let rep = NSBitmapImageRep(cgImage: cgImage)
    let pointSize = pixelSize / scaleFactor
    rep.size = NSSize(width: pointSize, height: pointSize)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG for size \(pixelSize)")
    }
    return pngData
}

// Build .icns directly with ImageIO (no iconutil sandbox/temp-path quirks).
let icnsSizes: [(pixels: Int, scaleFactor: Int)] = [
    (16, 1),
    (32, 2),
    (64, 2),
    (128, 1),
    (256, 2),
    (512, 2),
    (1024, 2),
]

guard let destination = CGImageDestinationCreateWithURL(
    icnsURL as CFURL,
    UTType.icns.identifier as CFString,
    icnsSizes.count,
    nil
) else {
    fatalError("Failed to create CGImageDestination for \(icnsURL.path)")
}

for spec in icnsSizes {
    let cgImage = renderIconCGImage(pixelSize: spec.pixels, scaleFactor: spec.scaleFactor)
    let dpi = 72 * spec.scaleFactor
    let properties: [CFString: Any] = [
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi,
    ]
    CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
    if spec.pixels == 512 {
        let pngData = encodePNG(cgImage: cgImage, pixelSize: 512, scaleFactor: 2)
        try pngData.write(to: readmeIconURL)
    }
}

guard CGImageDestinationFinalize(destination) else {
    fatalError("Failed to finalize \(icnsURL.path)")
}

print("Generated \(icnsURL.path)")
print("Generated \(readmeIconURL.path)")

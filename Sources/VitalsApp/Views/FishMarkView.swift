import AppKit
import SwiftUI

/// Exact F1 Monoline Fish outline in viewBox `0 0 28 16`.
/// Body: `M2 8 C6 2.5, 14 2, 19.5 8 C14 14, 6 13.5, 2 8 Z`
/// Tail: `M19.5 8 L25.5 3.5 L24 8 L25.5 12.5 Z`
struct FishMarkShape: Shape {
    static let viewBoxSize = CGSize(width: 28, height: 16)
    static let eyeCenter = CGPoint(x: 8.0, y: 7.2)
    static let eyeRadius: CGFloat = 0.95

    func path(in rect: CGRect) -> Path {
        let scale = min(
            rect.width / Self.viewBoxSize.width,
            rect.height / Self.viewBoxSize.height
        )
        let offsetX = rect.minX + (rect.width - Self.viewBoxSize.width * scale) / 2.0
        let offsetY = rect.minY + (rect.height - Self.viewBoxSize.height * scale) / 2.0

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: offsetX + x * scale, y: offsetY + y * scale)
        }

        var path = Path()
        // Body
        path.move(to: pt(2, 8))
        path.addCurve(to: pt(19.5, 8), control1: pt(6, 2.5), control2: pt(14, 2))
        path.addCurve(to: pt(2, 8), control1: pt(14, 14), control2: pt(6, 13.5))
        path.closeSubpath()

        // Tail
        path.move(to: pt(19.5, 8))
        path.addLine(to: pt(25.5, 3.5))
        path.addLine(to: pt(24, 8))
        path.addLine(to: pt(25.5, 12.5))
        path.closeSubpath()

        return path
    }
}

struct FishEyeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let vb = FishMarkShape.viewBoxSize
        let scale = min(rect.width / vb.width, rect.height / vb.height)
        let offsetX = rect.minX + (rect.width - vb.width * scale) / 2.0
        let offsetY = rect.minY + (rect.height - vb.height * scale) / 2.0
        let radius = FishMarkShape.eyeRadius * scale
        let cx = offsetX + FishMarkShape.eyeCenter.x * scale
        let cy = offsetY + FishMarkShape.eyeCenter.y * scale

        var path = Path()
        path.addEllipse(in: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2))
        return path
    }
}

struct FishMarkView: View {
    var size: CGFloat = 24
    var tint: Color = VitalsTheme.ink

    var body: some View {
        let aspect = FishMarkShape.viewBoxSize.height / FishMarkShape.viewBoxSize.width
        let height = size * aspect
        let strokeWidth = max(1.0, size * (1.4 / FishMarkShape.viewBoxSize.width))

        ZStack {
            FishMarkShape()
                .stroke(
                    tint,
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                )
            FishEyeShape()
                .fill(tint)
        }
        .frame(width: size, height: height)
        .accessibilityHidden(true)
    }
}

enum FishMenuBarIcon {
    private struct CacheKey: Hashable {
        let hasAlert: Bool
        let isDarkMenuBar: Bool
    }

    @MainActor
    private static var cache: [CacheKey: NSImage] = [:]

    @MainActor
    static func render(hasAlert: Bool, isDarkMenuBar: Bool) -> NSImage {
        let key = CacheKey(hasAlert: hasAlert, isDarkMenuBar: isDarkMenuBar)
        if let cached = cache[key] {
            return cached
        }
        let image = makeImage(hasAlert: hasAlert, isDarkMenuBar: isDarkMenuBar)
        cache[key] = image
        return image
    }

    private static func makeImage(hasAlert: Bool, isDarkMenuBar: Bool) -> NSImage {
        let canvasSize = NSSize(width: 24, height: 14)
        let image = NSImage(size: canvasSize, flipped: true) { rect in
            let color: NSColor = hasAlert
                ? VitalsTheme.alertAccentNSColor(isDark: isDarkMenuBar)
                : .labelColor

            let fishWidth = hasAlert ? rect.width - 3.0 : rect.width
            let fishRect = CGRect(x: rect.minX, y: rect.minY, width: fishWidth, height: rect.height)
            let vb = FishMarkShape.viewBoxSize
            let scale = min(fishRect.width / vb.width, fishRect.height / vb.height)
            let offsetX = fishRect.minX + (fishRect.width - vb.width * scale) / 2.0
            let offsetY = fishRect.minY + (fishRect.height - vb.height * scale) / 2.0

            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(x: offsetX + x * scale, y: offsetY + y * scale)
            }

            let outline = NSBezierPath()
            // Body
            outline.move(to: pt(2, 8))
            outline.curve(to: pt(19.5, 8), controlPoint1: pt(6, 2.5), controlPoint2: pt(14, 2))
            outline.curve(to: pt(2, 8), controlPoint1: pt(14, 14), controlPoint2: pt(6, 13.5))
            outline.close()

            // Tail
            outline.move(to: pt(19.5, 8))
            outline.line(to: pt(25.5, 3.5))
            outline.line(to: pt(24, 8))
            outline.line(to: pt(25.5, 12.5))
            outline.close()

            outline.lineWidth = max(1.15, 1.45 * scale)
            outline.lineCapStyle = .round
            outline.lineJoinStyle = .round
            color.setStroke()
            outline.stroke()

            // Eye
            let eyeR = FishMarkShape.eyeRadius * scale
            let eyeCenter = pt(FishMarkShape.eyeCenter.x, FishMarkShape.eyeCenter.y)
            let eyePath = NSBezierPath(
                ovalIn: CGRect(x: eyeCenter.x - eyeR, y: eyeCenter.y - eyeR, width: eyeR * 2, height: eyeR * 2)
            )
            color.setFill()
            eyePath.fill()

            // Alert indicator dot
            if hasAlert {
                let dotDiameter: CGFloat = 4.2
                let dotRect = CGRect(
                    x: rect.maxX - dotDiameter - 0.5,
                    y: rect.minY + 1.0,
                    width: dotDiameter,
                    height: dotDiameter
                )
                let dotPath = NSBezierPath(ovalIn: dotRect)
                color.setFill()
                dotPath.fill()
            }

            return true
        }
        image.isTemplate = !hasAlert
        return image
    }
}

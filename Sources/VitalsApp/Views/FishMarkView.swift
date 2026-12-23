import AppKit
import SwiftUI

enum FishStatus: Equatable, Hashable, Sendable {
    case calm
    case elevated
    case alert
    case snoozed
}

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

struct FishSleepEyeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let vb = FishMarkShape.viewBoxSize
        let scale = min(rect.width / vb.width, rect.height / vb.height)
        let offsetX = rect.minX + (rect.width - vb.width * scale) / 2.0
        let offsetY = rect.minY + (rect.height - vb.height * scale) / 2.0

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: offsetX + x * scale, y: offsetY + y * scale)
        }

        var path = Path()
        path.move(to: pt(6.5, 7.4))
        path.addQuadCurve(to: pt(9.5, 7.4), control: pt(8.0, 8.9))
        return path
    }
}

struct FishMarkView: View {
    var size: CGFloat = 24
    var tint: Color = VitalsTheme.ink
    var status: FishStatus = .calm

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
            if status == .snoozed {
                FishSleepEyeShape()
                    .stroke(
                        tint,
                        style: StrokeStyle(lineWidth: max(0.9, strokeWidth * 0.8), lineCap: .round)
                    )
            } else {
                FishEyeShape()
                    .fill(tint)
            }
        }
        .frame(width: size, height: height)
        .opacity(status == .snoozed ? 0.55 : 1.0)
        .accessibilityHidden(true)
    }
}

enum FishMenuBarIcon {
    private struct CacheKey: Hashable {
        let status: FishStatus
        let isDarkMenuBar: Bool
    }

    private struct VisualState {
        let strokeColor: NSColor
        let fishOpacity: CGFloat
        let eyeOpen: CGFloat          // 1.0 open dot, 0.0 closed sleep arc
        let b1Opacity: CGFloat        // Lower bubble (elevated + alert)
        let b1FillFraction: CGFloat   // 0.0 hollow, 1.0 filled Glacier Blue / Baltic Navy
        let b1RiseOffset: CGFloat     // Vertical drift in viewBox units
        let b2Opacity: CGFloat        // Upper bubble (alert only)
        let b2RiseOffset: CGFloat     // Vertical drift in viewBox units
        let isTemplate: Bool
    }

    @MainActor
    private static var cache: [CacheKey: NSImage] = [:]

    @MainActor
    static func render(status: FishStatus, isDarkMenuBar: Bool) -> NSImage {
        let key = CacheKey(status: status, isDarkMenuBar: isDarkMenuBar)
        if let cached = cache[key] {
            return cached
        }
        let image = makeImage(state: visualState(for: status, isDarkMenuBar: isDarkMenuBar))
        cache[key] = image
        return image
    }

    /// Renders a single interpolated frame for short state-change transitions (~0.36s, zero idle cost).
    static func renderTransition(
        from: FishStatus,
        to: FishStatus,
        progress rawProgress: CGFloat,
        isDarkMenuBar: Bool
    ) -> NSImage {
        let clamped = max(0, min(1, rawProgress))
        // Cubic ease-out for calm Nordic deceleration
        let t = 1 - pow(1 - clamped, 3)

        let start = visualState(for: from, isDarkMenuBar: isDarkMenuBar)
        let end = visualState(for: to, isDarkMenuBar: isDarkMenuBar)

        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }

        let blendedColor: NSColor
        if start.isTemplate && end.isTemplate {
            blendedColor = .labelColor
        } else {
            let sRGB = resolvedRGB(start.strokeColor, isDarkMenuBar: isDarkMenuBar)
            let eRGB = resolvedRGB(end.strokeColor, isDarkMenuBar: isDarkMenuBar)
            blendedColor = NSColor(
                srgbRed: lerp(sRGB.r, eRGB.r),
                green: lerp(sRGB.g, eRGB.g),
                blue: lerp(sRGB.b, eRGB.b),
                alpha: lerp(sRGB.a, eRGB.a)
            )
        }

        let interpolated = VisualState(
            strokeColor: blendedColor,
            fishOpacity: lerp(start.fishOpacity, end.fishOpacity),
            eyeOpen: lerp(start.eyeOpen, end.eyeOpen),
            b1Opacity: lerp(start.b1Opacity, end.b1Opacity),
            b1FillFraction: lerp(start.b1FillFraction, end.b1FillFraction),
            b1RiseOffset: lerp(start.b1RiseOffset, end.b1RiseOffset),
            b2Opacity: lerp(start.b2Opacity, end.b2Opacity),
            b2RiseOffset: lerp(start.b2RiseOffset, end.b2RiseOffset),
            isTemplate: start.isTemplate && end.isTemplate
        )
        return makeImage(state: interpolated)
    }

    private static func visualState(for status: FishStatus, isDarkMenuBar: Bool) -> VisualState {
        switch status {
        case .calm:
            return VisualState(
                strokeColor: .labelColor,
                fishOpacity: 1.0,
                eyeOpen: 1.0,
                b1Opacity: 0.0,
                b1FillFraction: 0.0,
                b1RiseOffset: 3.0,
                b2Opacity: 0.0,
                b2RiseOffset: 3.5,
                isTemplate: true
            )
        case .elevated:
            return VisualState(
                strokeColor: VitalsTheme.elevatedAccentNSColor(isDark: isDarkMenuBar),
                fishOpacity: 1.0,
                eyeOpen: 1.0,
                b1Opacity: 0.9,
                b1FillFraction: 0.0,
                b1RiseOffset: 0.0,
                b2Opacity: 0.0,
                b2RiseOffset: 3.5,
                isTemplate: false
            )
        case .alert:
            return VisualState(
                strokeColor: VitalsTheme.alertAccentNSColor(isDark: isDarkMenuBar),
                fishOpacity: 1.0,
                eyeOpen: 1.0,
                b1Opacity: 1.0,
                b1FillFraction: 1.0,
                b1RiseOffset: -1.3,
                b2Opacity: 0.95,
                b2RiseOffset: -1.6,
                isTemplate: false
            )
        case .snoozed:
            return VisualState(
                strokeColor: .labelColor,
                fishOpacity: 0.45,
                eyeOpen: 0.0,
                b1Opacity: 0.0,
                b1FillFraction: 0.0,
                b1RiseOffset: 3.0,
                b2Opacity: 0.0,
                b2RiseOffset: 3.5,
                isTemplate: true
            )
        }
    }

    private static func resolvedRGB(
        _ color: NSColor,
        isDarkMenuBar: Bool
    ) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        if color == .labelColor {
            return isDarkMenuBar ? (0.86, 0.89, 0.91, 1.0) : (0.11, 0.14, 0.16, 1.0)
        }
        let srgb = color.usingColorSpace(.sRGB) ?? color
        return (srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent)
    }

    private static func makeImage(state: VisualState) -> NSImage {
        // Extended viewBox `x: -6.5...27, y: -3.5...16.5` gives space on the nose side for rising bubbles.
        let canvasSize = NSSize(width: 28, height: 16)
        let vbMinX: CGFloat = -6.5
        let vbMinY: CGFloat = -3.5
        let vbWidth: CGFloat = 33.5
        let vbHeight: CGFloat = 20.0

        let image = NSImage(size: canvasSize, flipped: true) { rect in
            let scale = min(rect.width / vbWidth, rect.height / vbHeight)
            let offsetX = rect.minX + (rect.width - vbWidth * scale) / 2.0 - vbMinX * scale
            let offsetY = rect.minY + (rect.height - vbHeight * scale) / 2.0 - vbMinY * scale

            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(x: offsetX + x * scale, y: offsetY + y * scale)
            }

            let fishColor = state.strokeColor.withAlphaComponent(state.fishOpacity)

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

            outline.lineWidth = max(1.15, 1.85 * scale)
            outline.lineCapStyle = .round
            outline.lineJoinStyle = .round
            fishColor.setStroke()
            outline.stroke()

            // Eye: open dot or closed sleeping curve
            if state.eyeOpen > 0.05 {
                let eyeR = 1.05 * scale
                let eyeCenter = pt(FishMarkShape.eyeCenter.x, FishMarkShape.eyeCenter.y)
                let eyePath = NSBezierPath(
                    ovalIn: CGRect(x: eyeCenter.x - eyeR, y: eyeCenter.y - eyeR, width: eyeR * 2, height: eyeR * 2)
                )
                state.strokeColor.withAlphaComponent(state.fishOpacity * state.eyeOpen).setFill()
                eyePath.fill()
            }
            if state.eyeOpen < 0.95 {
                let sleepAlpha = state.fishOpacity * (1.0 - state.eyeOpen)
                let sleepEye = NSBezierPath()
                sleepEye.move(to: pt(6.4, 7.4))
                sleepEye.curve(to: pt(9.6, 7.4), controlPoint1: pt(7.4, 8.7), controlPoint2: pt(8.6, 8.7))
                sleepEye.lineWidth = max(0.95, 1.25 * scale)
                sleepEye.lineCapStyle = .round
                state.strokeColor.withAlphaComponent(sleepAlpha).setStroke()
                sleepEye.stroke()
            }

            // Rising bubble 1 (lower nose bubble — elevated hollow sage, alert filled Glacier Blue)
            if state.b1Opacity > 0.02 {
                let b1Scale = 0.55 + 0.45 * state.b1Opacity
                let b1R = 1.65 * scale * b1Scale
                let b1Center = pt(-1.6, 4.4 + state.b1RiseOffset)
                let b1Rect = CGRect(x: b1Center.x - b1R, y: b1Center.y - b1R, width: b1R * 2, height: b1R * 2)
                let b1Path = NSBezierPath(ovalIn: b1Rect)
                if state.b1FillFraction > 0.02 {
                    state.strokeColor.withAlphaComponent(state.b1Opacity * state.b1FillFraction).setFill()
                    b1Path.fill()
                }
                b1Path.lineWidth = max(0.85, 1.25 * scale)
                state.strokeColor.withAlphaComponent(state.b1Opacity).setStroke()
                b1Path.stroke()
            }

            // Rising bubble 2 (upper hollow bubble — alert only)
            if state.b2Opacity > 0.02 {
                let b2Scale = 0.55 + 0.45 * state.b2Opacity
                let b2R = 1.2 * scale * b2Scale
                let b2Center = pt(-4.2, 0.7 + state.b2RiseOffset)
                let b2Rect = CGRect(x: b2Center.x - b2R, y: b2Center.y - b2R, width: b2R * 2, height: b2R * 2)
                let b2Path = NSBezierPath(ovalIn: b2Rect)
                b2Path.lineWidth = max(0.8, 1.15 * scale)
                state.strokeColor.withAlphaComponent(state.b2Opacity).setStroke()
                b2Path.stroke()
            }

            return true
        }
        image.isTemplate = state.isTemplate
        return image
    }
}

import AppKit
import SwiftUI

enum VitalsTheme {
    // MARK: - Surface & Text
    static let surface = adaptive(
        name: "vitals.surface",
        light: 0xF3F6F8,
        dark: 0x1A1F24
    )

    static let ink = adaptive(
        name: "vitals.ink",
        light: 0x161B20,
        dark: 0xE6EAED
    )

    static let secondaryInk = adaptive(
        name: "vitals.secondaryInk",
        light: 0x161B20,
        lightAlpha: 0.58,
        dark: 0xE6EAED,
        darkAlpha: 0.56
    )

    static let hairline = adaptive(
        name: "vitals.hairline",
        light: 0xDCE2E8,
        dark: 0xE6EAED,
        darkAlpha: 0.08
    )

    // MARK: - Metric Accents
    static let cpuAccent = adaptive(
        name: "vitals.cpuAccent",
        light: 0x356E61,
        dark: 0x84B9AA
    )

    static let portAccent = adaptive(
        name: "vitals.portAccent",
        light: 0x2B6456,
        dark: 0x8DC2B3
    )

    static let memoryAccent = adaptive(
        name: "vitals.memoryAccent",
        light: 0x4D6A80,
        dark: 0x96ADC2
    )

    // MARK: - Alert Tokens (Glacier Blue / Baltic Navy)
    static let alertAccent = adaptive(
        name: "vitals.alertAccent",
        light: 0x184E77,
        dark: 0x7CC4FA
    )

    static let alertSurface = adaptive(
        name: "vitals.alertSurface",
        light: 0xE1EDF6,
        dark: 0x202E3A
    )

    static let alertBorder = adaptive(
        name: "vitals.alertBorder",
        light: 0x9CC2DF,
        dark: 0x7CC4FA,
        darkAlpha: 0.40
    )

    static let alertButtonForeground = adaptive(
        name: "vitals.alertButtonForeground",
        light: 0xF3F6F8,
        dark: 0x0F171F
    )

    // MARK: - Row Buttons
    static let rowButtonSurface = adaptive(
        name: "vitals.rowButtonSurface",
        light: 0xFFFFFF,
        dark: 0xE6EAED,
        darkAlpha: 0.09
    )

    static let rowButtonBorder = adaptive(
        name: "vitals.rowButtonBorder",
        light: 0xCBD3DC,
        dark: 0xE6EAED,
        darkAlpha: 0.10
    )

    // MARK: - NSColor Helpers
    static func alertAccentNSColor(isDark: Bool) -> NSColor {
        NSColor(hex: isDark ? 0x7CC4FA : 0x184E77)
    }

    static func elevatedAccentNSColor(isDark: Bool) -> NSColor {
        NSColor(hex: isDark ? 0x8DC2B3 : 0x2B6456)
    }

    private static func adaptive(
        name: String,
        light: UInt32,
        lightAlpha: CGFloat = 1.0,
        dark: UInt32,
        darkAlpha: CGFloat = 1.0
    ) -> Color {
        let nsColor = NSColor(name: NSColor.Name(name)) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            if match == .darkAqua {
                return NSColor(hex: dark, alpha: darkAlpha)
            } else {
                return NSColor(hex: light, alpha: lightAlpha)
            }
        }
        return Color(nsColor: nsColor)
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255.0
        let green = CGFloat((hex >> 8) & 0xFF) / 255.0
        let blue = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

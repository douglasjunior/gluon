import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}

/// Colour tokens from .agents/skills/app-ui/references/design-language.md §1.2.
enum Theme {
    static let bgWindow = Color(hex: 0x16181D)
    static let bgSurface = Color(hex: 0x1F2128)
    static let bgRaised = Color(hex: 0x272A33)
    static let borderSubtle = Color(hex: 0x2C2F38)
    static let blue = Color(hex: 0x4169E1)
    static let green = Color(hex: 0x5BB98C)
    static let warn = Color(hex: 0xE0A526)
    static let danger = Color(hex: 0xE5484D)
    static let text1 = Color(hex: 0xF2F3F5)
    static let text2 = Color(hex: 0x9AA0AE)
    static let text3 = Color(hex: 0x8A90A0)
    static let focus = Color(hex: 0x7C9BFF)
}

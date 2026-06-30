import SwiftUI

// MARK: - Color hex helpers

extension Color {
    /// Hex like 0xF7F3EA.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red:   Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue:  Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
    /// rgba(r,g,b,a) with 0–255 channels.
    static func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> Color {
        Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
    }
}

// MARK: - Theme tokens (verbatim from the design handoff)

enum ThemeName: String, CaseIterable, Identifiable, Codable {
    case light, sepia, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .light: "Light"
        case .sepia: "Sepia"
        case .dark:  "Dark"
        }
    }
}

struct Theme {
    let name: ThemeName
    let bg: Color
    let ink: Color
    let secondary: Color
    let accent: Color
    let rule: Color
    let faint: Color
    let accentSoft: Color
    let chromeBar: Color
    let chromeBorder: Color
    let stripeA: Color
    let stripeB: Color
    /// status-bar / system glyph appearance for this surface.
    let darkContent: Bool   // true => dark glyphs (light/sepia), false => light glyphs (dark)

    var colorScheme: ColorScheme { darkContent ? .light : .dark }

    static func make(_ name: ThemeName) -> Theme {
        switch name {
        case .light:
            return Theme(
                name: .light,
                bg: Color(hex: 0xF7F3EA), ink: Color(hex: 0x2A2620),
                secondary: Color(hex: 0x736B5E), accent: Color(hex: 0x9A6A4F),
                rule: .rgba(42, 38, 32, 0.12), faint: Color(hex: 0xECE5D6),
                accentSoft: .rgba(154, 106, 79, 0.14),
                chromeBar: .rgba(247, 243, 234, 0.80), chromeBorder: .rgba(42, 38, 32, 0.10),
                stripeA: Color(hex: 0xE7DECB), stripeB: Color(hex: 0xDDD2BB),
                darkContent: true)
        case .sepia:
            return Theme(
                name: .sepia,
                bg: Color(hex: 0xECE0C8), ink: Color(hex: 0x4A3D2B),
                secondary: Color(hex: 0x877458), accent: Color(hex: 0x9A6A4F),
                rule: .rgba(74, 61, 43, 0.15), faint: Color(hex: 0xE3D6BC),
                accentSoft: .rgba(154, 106, 79, 0.16),
                chromeBar: .rgba(236, 224, 200, 0.84), chromeBorder: .rgba(74, 61, 43, 0.14),
                stripeA: Color(hex: 0xE1D3B4), stripeB: Color(hex: 0xD7C8A6),
                darkContent: true)
        case .dark:
            return Theme(
                name: .dark,
                bg: Color(hex: 0x15140F), ink: Color(hex: 0xDBD4C6),
                secondary: Color(hex: 0x8C857A), accent: Color(hex: 0xC0875F),
                rule: .rgba(219, 212, 198, 0.13), faint: Color(hex: 0x221F18),
                accentSoft: .rgba(192, 135, 95, 0.18),
                chromeBar: .rgba(28, 26, 20, 0.74), chromeBorder: .rgba(219, 212, 198, 0.12),
                stripeA: Color(hex: 0x211F18), stripeB: Color(hex: 0x2A2720),
                darkContent: false)
        }
    }
}

// MARK: - Theme in the environment

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme.make(.light)
}
extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

// MARK: - Typography
// Literata (book serif) ≈ Apple "New York" (`.serif`); Hanken Grotesk ≈ SF (`.default`);
// Spline Sans Mono ≈ `.monospaced`. Real fonts can be bundled later (see handoff Assets).

enum Typeface: String, CaseIterable, Identifiable, Codable {
    case serif, sans
    var id: String { rawValue }
    var label: String { self == .serif ? "Serif" : "Sans" }
    var design: Font.Design { self == .serif ? .serif : .default }
}

enum Fonts {
    /// Reading body — follows the user's typeface choice.
    static func body(_ size: CGFloat, _ face: Typeface, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: face.design)
    }
    /// Always-serif (chapter titles, wordmark, previews).
    static func serif(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
    /// UI chrome / labels — always Hanken-equivalent (SF).
    static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
    /// Small technical labels / chips.
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

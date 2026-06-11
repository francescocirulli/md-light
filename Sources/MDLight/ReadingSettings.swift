import AppKit

enum ReadingMode: Int {
    case reader
    case editor
    case split
}

enum ReaderTheme: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case sepia = "Sepia"
    case dark = "Dark"
}

enum ReaderFont: String, CaseIterable {
    case sans = "Sans"
    case serif = "Serif"
    case mono = "Mono"
}

struct ReadingSettings {
    var mode: ReadingMode
    var font: ReaderFont
    var theme: ReaderTheme
    var fontSize: CGFloat
    var lineWidth: CGFloat

    static let lineWidthOptions: [(title: String, width: CGFloat)] = [
        ("Narrow", 620),
        ("Comfort", 760),
        ("Wide", 920),
        ("Full", 1400)
    ]

    static let fontSizeOptions: [CGFloat] = [13, 15, 17, 19, 21, 24, 28]

    static func load() -> ReadingSettings {
        let defaults = UserDefaults.standard
        let mode = ReadingMode(rawValue: defaults.integer(forKey: "mode")) ?? .reader
        let font = ReaderFont(rawValue: defaults.string(forKey: "font") ?? "") ?? .sans
        let theme = ReaderTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system

        let storedFontSize = defaults.double(forKey: "fontSize")
        let fontSize = storedFontSize > 0 ? CGFloat(storedFontSize) : 17

        let storedLineWidth = defaults.double(forKey: "lineWidth")
        let lineWidth = storedLineWidth > 0 ? CGFloat(storedLineWidth) : 760

        return ReadingSettings(mode: mode, font: font, theme: theme, fontSize: fontSize, lineWidth: lineWidth)
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(mode.rawValue, forKey: "mode")
        defaults.set(font.rawValue, forKey: "font")
        defaults.set(theme.rawValue, forKey: "theme")
        defaults.set(Double(fontSize), forKey: "fontSize")
        defaults.set(Double(lineWidth), forKey: "lineWidth")
    }
}

struct ReaderPalette {
    let background: NSColor
    let foreground: NSColor
    let secondary: NSColor
    let codeBackground: NSColor
    let link: NSColor

    static func palette(for theme: ReaderTheme) -> ReaderPalette {
        switch theme {
        case .system:
            return ReaderPalette(
                background: .textBackgroundColor,
                foreground: .labelColor,
                secondary: .secondaryLabelColor,
                codeBackground: NSColor.controlBackgroundColor.withAlphaComponent(0.85),
                link: .linkColor
            )
        case .light:
            return ReaderPalette(
                background: NSColor(hex: 0xFFFFFF),
                foreground: NSColor(hex: 0x1F2328),
                secondary: NSColor(hex: 0x57606A),
                codeBackground: NSColor(hex: 0xF6F8FA),
                link: NSColor(hex: 0x0969DA)
            )
        case .sepia:
            return ReaderPalette(
                background: NSColor(hex: 0xFBF1DC),
                foreground: NSColor(hex: 0x302414),
                secondary: NSColor(hex: 0x725C3D),
                codeBackground: NSColor(hex: 0xEFE2C6),
                link: NSColor(hex: 0x8A4B08)
            )
        case .dark:
            return ReaderPalette(
                background: NSColor(hex: 0x111315),
                foreground: NSColor(hex: 0xECEDEE),
                secondary: NSColor(hex: 0xA7ADB4),
                codeBackground: NSColor(hex: 0x202327),
                link: NSColor(hex: 0x74B7FF)
            )
        }
    }
}

extension NSColor {
    convenience init(hex: Int, alpha: CGFloat = 1) {
        let red = CGFloat((hex >> 16) & 0xFF) / 255
        let green = CGFloat((hex >> 8) & 0xFF) / 255
        let blue = CGFloat(hex & 0xFF) / 255
        self.init(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}

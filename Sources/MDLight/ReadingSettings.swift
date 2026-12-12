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

struct MarkerPen {
    let name: String
    let hex: Int

    var color: NSColor { NSColor(hex: hex) }
    /// The yellow pen writes plain ==text== syntax; other pens embed their color in a <mark> tag.
    var isDefault: Bool { name == MarkerPen.pens[0].name }
    var hexString: String { String(format: "#%06X", hex) }

    static let pens: [MarkerPen] = [
        MarkerPen(name: "Yellow", hex: 0xFFE066),
        MarkerPen(name: "Green", hex: 0xA7E8A0),
        MarkerPen(name: "Pink", hex: 0xFFB3D1),
        MarkerPen(name: "Blue", hex: 0xA9D7FF),
        MarkerPen(name: "Orange", hex: 0xFFCC99)
    ]

    static func pen(named name: String) -> MarkerPen {
        pens.first { $0.name == name } ?? pens[0]
    }
}

struct ReadingSettings {
    var mode: ReadingMode
    var font: ReaderFont
    var theme: ReaderTheme
    var fontSize: CGFloat
    var lineWidth: CGFloat
    var showOutline: Bool
    var markerPenName: String
    var showStats: Bool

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

        let showOutline = defaults.bool(forKey: "showOutline")
        let markerPenName = defaults.string(forKey: "markerPen") ?? MarkerPen.pens[0].name
        let showStats = (defaults.object(forKey: "showStats") as? Bool) ?? true

        return ReadingSettings(mode: mode, font: font, theme: theme, fontSize: fontSize, lineWidth: lineWidth, showOutline: showOutline, markerPenName: markerPenName, showStats: showStats)
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(mode.rawValue, forKey: "mode")
        defaults.set(font.rawValue, forKey: "font")
        defaults.set(theme.rawValue, forKey: "theme")
        defaults.set(Double(fontSize), forKey: "fontSize")
        defaults.set(Double(lineWidth), forKey: "lineWidth")
        defaults.set(showOutline, forKey: "showOutline")
        defaults.set(markerPenName, forKey: "markerPen")
        defaults.set(showStats, forKey: "showStats")
    }
}

struct ReaderPalette {
    let background: NSColor
    let foreground: NSColor
    let secondary: NSColor
    let codeBackground: NSColor
    let link: NSColor
    let codeKeyword: NSColor
    let codeString: NSColor
    let codeComment: NSColor
    let codeNumber: NSColor
    let marker: NSColor

    static func palette(for theme: ReaderTheme) -> ReaderPalette {
        switch theme {
        case .system:
            return ReaderPalette(
                background: .textBackgroundColor,
                foreground: .labelColor,
                secondary: .secondaryLabelColor,
                codeBackground: NSColor(name: nil) { appearance in
                    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                        ? NSColor(hex: 0x303135) : NSColor(hex: 0xF1F4F7)
                },
                link: .linkColor,
                codeKeyword: .systemRed,
                codeString: .systemBlue,
                codeComment: .secondaryLabelColor,
                codeNumber: .systemPurple,
                marker: NSColor.systemYellow.withAlphaComponent(0.35)
            )
        case .light:
            return ReaderPalette(
                background: NSColor(hex: 0xFFFFFF),
                foreground: NSColor(hex: 0x1F2328),
                secondary: NSColor(hex: 0x57606A),
                codeBackground: NSColor(hex: 0xF2F5F8),
                link: NSColor(hex: 0x0969DA),
                codeKeyword: NSColor(hex: 0xCF222E),
                codeString: NSColor(hex: 0x0A3069),
                codeComment: NSColor(hex: 0x596573),
                codeNumber: NSColor(hex: 0x0550AE),
                marker: NSColor(hex: 0xFFF1A6)
            )
        case .sepia:
            return ReaderPalette(
                background: NSColor(hex: 0xFBF1DC),
                foreground: NSColor(hex: 0x302414),
                secondary: NSColor(hex: 0x725C3D),
                codeBackground: NSColor(hex: 0xEFE2C6),
                link: NSColor(hex: 0x8A4B08),
                codeKeyword: NSColor(hex: 0xA03E2D),
                codeString: NSColor(hex: 0x3A6147),
                codeComment: NSColor(hex: 0x78643E),
                codeNumber: NSColor(hex: 0x5C5299),
                marker: NSColor(hex: 0xF2D98C)
            )
        case .dark:
            return ReaderPalette(
                background: NSColor(hex: 0x111315),
                foreground: NSColor(hex: 0xECEDEE),
                secondary: NSColor(hex: 0xA7ADB4),
                codeBackground: NSColor(hex: 0x202327),
                link: NSColor(hex: 0x74B7FF),
                codeKeyword: NSColor(hex: 0xFF7B72),
                codeString: NSColor(hex: 0xA5D6FF),
                codeComment: NSColor(hex: 0x8B949E),
                codeNumber: NSColor(hex: 0x79C0FF),
                marker: NSColor(hex: 0x6B5C16)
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

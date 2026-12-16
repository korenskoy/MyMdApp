import AppKit
import SwiftUI

extension NSColor {
    convenience init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let number = UInt64(value, radix: 16) else { return nil }
        let r = CGFloat((number >> 16) & 0xFF) / 255
        let g = CGFloat((number >> 8) & 0xFF) / 255
        let b = CGFloat(number & 0xFF) / 255
        self.init(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    var hexString: String {
        let color = usingColorSpace(.sRGB) ?? self
        let r = Int(round(color.redComponent * 255))
        let g = Int(round(color.greenComponent * 255))
        let b = Int(round(color.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    func mixed(with other: NSColor, fraction: CGFloat) -> NSColor {
        let a = usingColorSpace(.sRGB) ?? self
        let b = other.usingColorSpace(.sRGB) ?? other
        let f = max(0, min(1, fraction))
        return NSColor(
            srgbRed: a.redComponent + (b.redComponent - a.redComponent) * f,
            green: a.greenComponent + (b.greenComponent - a.greenComponent) * f,
            blue: a.blueComponent + (b.blueComponent - a.blueComponent) * f,
            alpha: a.alphaComponent + (b.alphaComponent - a.alphaComponent) * f
        )
    }

    var luminance: CGFloat {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }
}

extension Color {
    init(hex: String) {
        if let color = NSColor(hex: hex) { self.init(nsColor: color) } else { self.init(white: 0.5) }
    }
}

struct Palette: Equatable {
    let isDark: Bool
    let background: NSColor
    let surface: NSColor
    let border: NSColor
    let text: NSColor
    let secondaryText: NSColor
    let accent: NSColor
    let accentSoft: NSColor
    let codeBackground: NSColor
    let selection: NSColor

    let syntaxKeyword: NSColor
    let syntaxString: NSColor
    let syntaxNumber: NSColor
    let syntaxComment: NSColor
    let syntaxTag: NSColor
    let syntaxAttribute: NSColor
    let syntaxFunction: NSColor
    let syntaxMeta: NSColor

    var backgroundColor: Color { Color(nsColor: background) }
    var surfaceColor: Color { Color(nsColor: surface) }
    var borderColor: Color { Color(nsColor: border) }
    var textColor: Color { Color(nsColor: text) }
    var secondaryTextColor: Color { Color(nsColor: secondaryText) }
    var accentColor: Color { Color(nsColor: accent) }
    var accentSoftColor: Color { Color(nsColor: accentSoft) }
    var codeBackgroundColor: Color { Color(nsColor: codeBackground) }

    static func resolve(settings: SettingsStore) -> Palette {
        let mode = settings.themeMode
        let systemDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let isDark = mode == .dark || (mode == .system && systemDark)

        let baseBackground = NSColor(hex: isDark ? "#1E2127" : "#F8F8F6")!
        let baseText = NSColor(hex: isDark ? "#D7DAE0" : "#24292F")!
        let baseAccent = NSColor(hex: isDark ? "#6CB6FF" : "#2563EB")!

        let background = NSColor(hex: settings.customBackgroundHex) ?? baseBackground
        let text = NSColor(hex: settings.customTextHex) ?? baseText
        let accent = NSColor(hex: settings.customAccentHex) ?? baseAccent

        let darkBackground = background.luminance < 0.5
        let surfaceMix: CGFloat = darkBackground ? 0.055 : 0.035
        let borderMix: CGFloat = darkBackground ? 0.16 : 0.13
        let secondaryMix: CGFloat = darkBackground ? 0.56 : 0.58
        let codeMix: CGFloat = darkBackground ? 0.075 : 0.045
        let selectionMix: CGFloat = darkBackground ? 0.34 : 0.22

        let syntax: (keyword: String, string: String, number: String, comment: String, tag: String, attribute: String, function: String, meta: String)
        if darkBackground {
            syntax = ("#C792EA", "#C3E88D", "#F78C6C", "#7A8494", "#F07178", "#FFCB6B", "#82AAFF", "#89DDFF")
        } else {
            syntax = ("#A626A4", "#50A14F", "#986801", "#9CA0A8", "#E45649", "#986801", "#4078F2", "#0184BC")
        }

        return Palette(
            isDark: darkBackground,
            background: background,
            surface: background.mixed(with: text, fraction: surfaceMix),
            border: background.mixed(with: text, fraction: borderMix),
            text: text,
            secondaryText: background.mixed(with: text, fraction: secondaryMix),
            accent: accent,
            accentSoft: background.mixed(with: accent, fraction: darkBackground ? 0.20 : 0.14),
            codeBackground: background.mixed(with: text, fraction: codeMix),
            selection: background.mixed(with: accent, fraction: selectionMix),
            syntaxKeyword: NSColor(hex: syntax.keyword)!,
            syntaxString: NSColor(hex: syntax.string)!,
            syntaxNumber: NSColor(hex: syntax.number)!,
            syntaxComment: NSColor(hex: syntax.comment)!,
            syntaxTag: NSColor(hex: syntax.tag)!,
            syntaxAttribute: NSColor(hex: syntax.attribute)!,
            syntaxFunction: NSColor(hex: syntax.function)!,
            syntaxMeta: NSColor(hex: syntax.meta)!
        )
    }
}

final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    @Published private(set) var palette: Palette

    private var settingsObserver: NSObjectProtocol?
    private var appearanceObservation: NSKeyValueObservation?

    private init() {
        Self.applyAppearance(for: SettingsStore.shared.themeMode)
        palette = Palette.resolve(settings: .shared)

        settingsObserver = NotificationCenter.default.addObserver(forName: .settingsDidChange, object: nil, queue: .main) { [weak self] notification in
            let key = notification.userInfo?["key"] as? String
            if key == "theme" { self?.recompute() }
        }

        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.recompute() }
        }
    }

    private static func applyAppearance(for mode: ThemeMode) {
        switch mode {
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system:
            NSApp.appearance = nil
        }
    }

    func recompute() {
        Self.applyAppearance(for: SettingsStore.shared.themeMode)
        let updated = Palette.resolve(settings: .shared)
        guard updated != palette else { return }
        palette = updated
        NotificationCenter.default.post(name: .themeDidChange, object: self)
    }

    func toggleLightDark() {
        let settings = SettingsStore.shared
        settings.themeMode = palette.isDark ? .light : .dark
    }
}

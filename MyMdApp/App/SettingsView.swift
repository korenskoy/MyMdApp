import AppKit
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case editor
    case appearance
    case markdown
    case language

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L10n.t("settings.section.general")
        case .editor: return L10n.t("settings.section.editor")
        case .appearance: return L10n.t("settings.section.appearance")
        case .markdown: return L10n.t("settings.section.markdown")
        case .language: return L10n.t("settings.section.language")
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .editor: return "chevron.left.forwardslash.chevron.right"
        case .appearance: return "paintbrush"
        case .markdown: return "doc.text"
        case .language: return "globe"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager
    @ObservedObject private var recents = RecentFilesStore.shared
    @ObservedObject private var quickLook = QuickLookManager.shared
    @State private var section: SettingsSection
    @State private var hoveredSection: SettingsSection?
    private let fixedSize: Bool

    init(initialSection: SettingsSection = .general, fixedSize: Bool = true) {
        _section = State(initialValue: initialSection)
        self.fixedSize = fixedSize
    }

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 0) {
            sidebar(palette)
                .frame(width: 188)
            Rectangle().fill(palette.borderColor).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(section.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(palette.textColor)
                        .tracking(-0.3)
                        .padding(.bottom, 2)
                    sectionContent(palette)
                }
                .padding(.horizontal, 26)
                .padding(.top, 22)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.backgroundColor)
        }
        .frame(width: fixedSize ? 720 : nil, height: fixedSize ? 500 : nil)
        .frame(maxWidth: fixedSize ? nil : .infinity, maxHeight: fixedSize ? nil : .infinity, alignment: .topLeading)
        .background(palette.backgroundColor)
    }

    // MARK: - Sidebar

    private func sidebar(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(SettingsSection.allCases) { item in
                let selected = section == item
                let hovered = hoveredSection == item
                Button {
                    section = item
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 18)
                            .foregroundStyle(selected ? palette.accentColor : palette.secondaryTextColor)
                        Text(item.title)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? palette.textColor : palette.secondaryTextColor)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(selected ? palette.accentSoftColor : (hovered ? palette.accentSoftColor.opacity(0.45) : Color.clear))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hoveredSection = inside ? item : (hoveredSection == item ? nil : hoveredSection)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surfaceColor)
    }

    // MARK: - Sections

    @ViewBuilder
    private func sectionContent(_ palette: Palette) -> some View {
        switch section {
        case .general:
            generalSection(palette)
        case .editor:
            editorSection(palette)
        case .appearance:
            appearanceSection(palette)
        case .markdown:
            markdownSection(palette)
        case .language:
            languageSection(palette)
        }
    }

    private func generalSection(_ palette: Palette) -> some View {
        SettingsCard(palette: palette) {
            SettingsRow(title: L10n.t("settings.general.autosave"), subtitle: L10n.t("settings.general.autosaveSubtitle")) {
                Toggle("", isOn: $settings.autosaveOnBlur)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(palette.accentColor)
            }
            cardDivider(palette)
            SettingsRow(title: L10n.t("settings.general.quickLook"), subtitle: quickLook.subtitle) {
                Toggle("", isOn: Binding(
                    get: { quickLook.isEnabled },
                    set: { quickLook.setEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(palette.accentColor)
                .disabled(!quickLook.isAvailable)
            }
            cardDivider(palette)
            SettingsRow(title: L10n.t("settings.general.recent"), subtitle: "\(recents.items.count)") {
                SettingsSmallButton(title: L10n.t("settings.general.clearRecent"), disabled: recents.items.isEmpty) {
                    recents.clear()
                }
            }
        }
    }

    private func editorSection(_ palette: Palette) -> some View {
        let systemFamily = L10n.t("settings.editor.fontSystem")
        var families = SettingsStore.editorFontFamilies
        if !settings.editorFontName.isEmpty, !families.contains(settings.editorFontName) {
            families.insert(settings.editorFontName, at: 0)
        }
        return VStack(alignment: .leading, spacing: 14) {
            SettingsCard(palette: palette) {
                SettingsRow(title: L10n.t("settings.editor.lineNumbers")) {
                    Toggle("", isOn: $settings.showLineNumbers)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(palette.accentColor)
                }
                cardDivider(palette)
                SettingsRow(title: L10n.t("settings.editor.wrap")) {
                    Toggle("", isOn: $settings.wrapLines)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(palette.accentColor)
                }
            }
            SettingsCard(palette: palette) {
                SettingsRow(title: L10n.t("settings.editor.font")) {
                    Picker("", selection: $settings.editorFontName) {
                        Text(systemFamily).tag("")
                        Divider()
                        ForEach(families, id: \.self) { family in
                            Text(family).tag(family)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 210)
                }
                cardDivider(palette)
                SettingsRow(title: L10n.t("settings.editor.fontSize")) {
                    HStack(spacing: 8) {
                        Slider(value: $settings.editorFontSize, in: 11...24, step: 1)
                            .frame(width: 160)
                            .tint(palette.accentColor)
                        Text("\(Int(settings.editorFontSize)) pt")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryTextColor)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
            fontPreview(palette: palette, family: settings.editorFontName.isEmpty ? nil : settings.editorFontName, size: CGFloat(settings.editorFontSize), mono: true)
        }
    }

    private func appearanceSection(_ palette: Palette) -> some View {
        var previewFamilies = SettingsStore.previewFontFamilies
        if !settings.previewFontName.isEmpty, !previewFamilies.contains(settings.previewFontName) {
            previewFamilies.insert(settings.previewFontName, at: 0)
        }
        return VStack(alignment: .leading, spacing: 14) {
            SettingsCard(palette: palette) {
                SettingsRow(title: L10n.t("settings.appearance.theme")) {
                    HStack(spacing: 3) {
                        ForEach([ThemeMode.light, .dark, .system], id: \.self) { mode in
                            optionButton(
                                title: themeTitle(mode),
                                icon: mode == .light ? "sun.max" : (mode == .dark ? "moon" : "circle.lefthalf.filled"),
                                selected: settings.themeMode == mode,
                                palette: palette
                            ) {
                                settings.themeMode = mode
                            }
                        }
                    }
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: 7).fill(palette.backgroundColor.opacity(0.85)))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.borderColor, lineWidth: 1))
                }
            }

            SettingsCard(palette: palette) {
                SettingsRow(title: L10n.t("settings.appearance.colors")) {
                    SettingsSmallButton(title: L10n.t("settings.appearance.resetColors"), disabled: settings.customTextHex.isEmpty && settings.customBackgroundHex.isEmpty && settings.customAccentHex.isEmpty) {
                        settings.resetColors()
                    }
                }
                cardDivider(palette)
                SettingsRow(title: L10n.t("settings.appearance.textColor")) {
                    colorWell(hex: settings.customTextHex, fallback: theme.palette.text.hexString) { settings.customTextHex = $0 }
                }
                cardDivider(palette)
                SettingsRow(title: L10n.t("settings.appearance.backgroundColor")) {
                    colorWell(hex: settings.customBackgroundHex, fallback: defaultBackgroundHex(for: settings.themeMode, palette: palette)) { settings.customBackgroundHex = $0 }
                }
                cardDivider(palette)
                SettingsRow(title: L10n.t("settings.appearance.accentColor")) {
                    colorWell(hex: settings.customAccentHex, fallback: defaultAccentHex(for: settings.themeMode, palette: palette)) { settings.customAccentHex = $0 }
                }
            }

            SettingsCard(palette: palette) {
                SettingsRow(title: L10n.t("settings.appearance.previewFont")) {
                    Picker("", selection: $settings.previewFontName) {
                        Text(L10n.t("settings.appearance.fontSystem")).tag("")
                        Divider()
                        ForEach(previewFamilies, id: \.self) { family in
                            Text(family).tag(family)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 210)
                }
                cardDivider(palette)
                SettingsRow(title: L10n.t("settings.appearance.previewFontSize")) {
                    HStack(spacing: 8) {
                        Slider(value: $settings.previewFontSize, in: 12...24, step: 1)
                            .frame(width: 160)
                            .tint(palette.accentColor)
                        Text("\(Int(settings.previewFontSize)) pt")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryTextColor)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func markdownSection(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard(palette: palette) {
                flavorOption(.gfm, title: L10n.t("settings.markdown.flavorGFM"), palette: palette)
                cardDivider(palette)
                flavorOption(.commonmark, title: L10n.t("settings.markdown.flavorCommonMark"), palette: palette)
                cardDivider(palette)
                flavorOption(.extra, title: L10n.t("settings.markdown.flavorExtra"), palette: palette)
            }
            Text(L10n.t("settings.markdown.flavorSubtitle"))
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    private func languageSection(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsCard(palette: palette) {
                ForEach(Array(AppLanguage.allCases.enumerated()), id: \.element) { index, language in
                    if index > 0 { cardDivider(palette) }
                    Button {
                        settings.language = language
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: settings.language == language ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(settings.language == language ? palette.accentColor : palette.secondaryTextColor)
                            Text(language.displayName)
                                .font(.system(size: 13, weight: settings.language == language ? .semibold : .regular))
                                .foregroundStyle(palette.textColor)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(L10n.t("settings.language.subtitle"))
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryTextColor)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Helpers

    private func cardDivider(_ palette: Palette) -> some View {
        Rectangle()
            .fill(palette.borderColor.opacity(0.65))
            .frame(height: 1)
            .padding(.leading, 14)
    }

    private func flavorOption(_ flavor: MarkdownFlavor, title: String, palette: Palette) -> some View {
        let selected = settings.markdownFlavor == flavor
        return Button {
            settings.markdownFlavor = flavor
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? palette.accentColor : palette.secondaryTextColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(palette.textColor)
                    Text(flavorSubtitle(flavor))
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryTextColor)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func flavorSubtitle(_ flavor: MarkdownFlavor) -> String {
        switch flavor {
        case .gfm: return "markdown-it GFM"
        case .commonmark: return "CommonMark 0.31"
        case .extra: return "Markdown Extra · markdown-it"
        }
    }

    private func optionButton(title: String, icon: String, selected: Bool, palette: Palette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? palette.accentColor : palette.secondaryTextColor)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(selected ? palette.accentSoftColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func colorWell(hex: String, fallback: String, onChange: @escaping (String) -> Void) -> some View {
        let current = Color(hex: hex.isEmpty ? fallback : hex)
        return ColorPicker("", selection: Binding<Color>(
            get: { current },
            set: { newValue in
                let ns = NSColor(newValue).usingColorSpace(.sRGB) ?? NSColor(newValue)
                onChange(ns.hexString)
            }
        ), supportsOpacity: false)
        .labelsHidden()
        .frame(width: 44)
    }

    private func themeTitle(_ mode: ThemeMode) -> String {
        switch mode {
        case .light: return L10n.t("settings.appearance.themeLight")
        case .dark: return L10n.t("settings.appearance.themeDark")
        case .system: return L10n.t("settings.appearance.themeSystem")
        }
    }

    private func defaultBackgroundHex(for mode: ThemeMode, palette: Palette) -> String {
        let systemDark = palette.isDark
        let isDark = mode == .dark || (mode == .system && systemDark)
        return isDark ? "#1E2127" : "#F8F8F6"
    }

    private func defaultAccentHex(for mode: ThemeMode, palette: Palette) -> String {
        let systemDark = palette.isDark
        let isDark = mode == .dark || (mode == .system && systemDark)
        return isDark ? "#6CB6FF" : "#2563EB"
    }

    private func fontPreview(palette: Palette, family: String?, size: CGFloat, mono: Bool) -> some View {
        let font: Font
        if let family, !family.isEmpty {
            font = .custom(family, size: size)
        } else {
            font = mono ? .system(size: size, design: .monospaced) : .system(size: size)
        }
        return Text("# Heading\n**Bold** and *italic* with `inline code`")
            .font(font)
            .foregroundStyle(palette.textColor)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(palette.codeBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.borderColor, lineWidth: 1))
            .lineLimit(3)
    }
}

struct SettingsCard<Content: View>: View {
    let palette: Palette
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(palette.surfaceColor.opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.borderColor, lineWidth: 1))
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let control: () -> Control
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        let palette = theme.palette
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.textColor)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct SettingsSmallButton: View {
    let title: String
    var disabled = false
    let action: () -> Void
    @EnvironmentObject var theme: ThemeManager
    @State private var hovering = false

    var body: some View {
        let palette = theme.palette
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? palette.secondaryTextColor.opacity(0.5) : palette.textColor)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(hovering && !disabled ? palette.accentSoftColor : palette.backgroundColor.opacity(0.8))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(palette.borderColor, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
    }
}

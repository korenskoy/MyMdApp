import AppKit
import SwiftUI

struct DocumentView: View {
    @ObservedObject var doc: MarkdownDocument
    @ObservedObject var session: WindowSession
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        let palette = theme.palette
        let editor = doc.editorController
        let wysiwyg = settings.viewMode == .wysiwyg ? doc.nativeWysiwygModel : nil
        VStack(spacing: 0) {
            FormattingToolbar(editor: editor, wysiwyg: wysiwyg)
            if doc.externalState != .none {
                ExternalBannerView(doc: doc)
            }
            Rectangle().fill(palette.borderColor).frame(height: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            StatusBarView(document: doc, editor: editor, status: editor.status)
        }
        .background(palette.backgroundColor)
    }

    @ViewBuilder
    private var content: some View {
        if settings.viewMode == .source {
            MarkdownEditorView(document: doc)
        } else if settings.viewMode == .wysiwyg {
            NativeWysiwygView(document: doc)
        } else {
            SplitContentView(doc: doc, session: session)
        }
    }
}

struct FormattingToolbar: View {
    let editor: EditorController
    var wysiwyg: NativeWysiwygModel? = nil
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        let palette = theme.palette
        let isWysiwyg = wysiwyg != nil
        HStack(spacing: 2) {
            ToolbarIconButton(icon: "bold", title: L10n.t("toolbar.bold")) { perform(.bold) }
            ToolbarIconButton(icon: "italic", title: L10n.t("toolbar.italic")) { perform(.italic) }
            ToolbarIconButton(icon: "strikethrough", title: L10n.t("toolbar.strikethrough")) { perform(.strikethrough) }
            separator(palette)
            headingMenu(palette)
            separator(palette)
            ToolbarIconButton(icon: "list.bullet", title: L10n.t("toolbar.bulletList")) { perform(.bulletList) }
            ToolbarIconButton(icon: "list.number", title: L10n.t("toolbar.numberedList")) { perform(.numberedList) }
            ToolbarIconButton(icon: "checklist", title: L10n.t("toolbar.taskList")) { perform(.taskList) }
            ToolbarIconButton(icon: "text.quote", title: L10n.t("toolbar.quote")) { perform(.quote) }
            separator(palette)
            ToolbarIconButton(icon: "link", title: L10n.t("toolbar.link")) { perform(.link) }
            ToolbarIconButton(icon: "photo", title: L10n.t("toolbar.image")) { perform(.image) }
            ToolbarIconButton(icon: "chevron.left.forwardslash.chevron.right", title: L10n.t("toolbar.inlineCode")) { perform(.inlineCode) }
            ToolbarIconButton(icon: "curlybraces", title: L10n.t("toolbar.codeBlock")) { perform(.codeBlock) }
            separator(palette)
            ToolbarIconButton(icon: "tablecells", title: L10n.t("toolbar.table")) { perform(.table) }
            ToolbarIconButton(icon: "minus", title: L10n.t("toolbar.hr")) { perform(.horizontalRule) }
            Spacer(minLength: 8)
            ToolbarIconButton(icon: "arrow.turn.down.left", title: L10n.t("toolbar.wrap"), isActive: settings.wrapLines, disabled: isWysiwyg) {
                settings.wrapLines.toggle()
            }
            ToolbarIconButton(icon: "number", title: L10n.t("toolbar.lineNumbers"), isActive: settings.showLineNumbers, disabled: isWysiwyg) {
                settings.showLineNumbers.toggle()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(palette.backgroundColor)
    }

    private func perform(_ command: FormatCommand) {
        if let wysiwyg {
            wysiwyg.apply(command)
        } else {
            editor.apply(command)
        }
    }

    private func separator(_ palette: Palette) -> some View {
        Rectangle()
            .fill(palette.borderColor)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 5)
    }

    private func headingMenu(_ palette: Palette) -> some View {
        Menu {
            Button(L10n.t("toolbar.normalText")) { perform(.heading(0)) }
            Divider()
            ForEach(1...6, id: \.self) { level in
                Button(L10n.t("toolbar.headingLevel", level)) { perform(.heading(level)) }
            }
        } label: {
            Image(systemName: "textformat.size")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(palette.textColor.opacity(0.85))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("toolbar.heading"))
        .accessibilityLabel(L10n.t("toolbar.heading"))
    }
}

struct ToolbarIconButton: View {
    let icon: String
    let title: String
    var isActive = false
    var disabled = false
    let action: () -> Void
    @EnvironmentObject var theme: ThemeManager
    @State private var hovering = false

    var body: some View {
        let palette = theme.palette
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isActive ? palette.accentColor : palette.textColor.opacity(0.85))
                .frame(width: 28, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isActive ? palette.accentSoftColor : (hovering ? palette.surfaceColor : Color.clear))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

struct ExternalBannerView: View {
    @ObservedObject var doc: MarkdownDocument
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 9) {
            Image(systemName: doc.externalState == .deleted ? "trash" : "arrow.triangle.2.circlepath")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.accentColor)
            Text(doc.externalState == .deleted ? L10n.t("banner.fileDeleted") : L10n.t("banner.externalChanged"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(palette.textColor)
            Spacer(minLength: 8)
            if doc.externalState == .changed {
                BannerButton(title: L10n.t("banner.keepMine"), prominent: false) {
                    doc.keepLocalChanges()
                }
                BannerButton(title: L10n.t("banner.reload"), prominent: true) {
                    doc.reloadFromDisk()
                }
            } else {
                BannerButton(title: L10n.t("banner.saveAgain"), prominent: true) {
                    _ = doc.save()
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(palette.accentSoftColor.opacity(0.55))
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.borderColor).frame(height: 1)
        }
    }
}

struct BannerButton: View {
    let title: String
    let prominent: Bool
    let action: () -> Void
    @EnvironmentObject var theme: ThemeManager
    @State private var hovering = false

    var body: some View {
        let palette = theme.palette
        let foreground: Color = prominent ? (palette.accent.luminance > 0.62 ? Color.black.opacity(0.85) : Color.white) : palette.textColor
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: prominent ? .semibold : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(prominent ? palette.accentColor.opacity(hovering ? 0.85 : 1) : palette.backgroundColor.opacity(hovering ? 1 : 0.7))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(prominent ? Color.clear : palette.borderColor, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct SplitContentView: View {
    @ObservedObject var doc: MarkdownDocument
    @ObservedObject var session: WindowSession
    @EnvironmentObject var theme: ThemeManager
    @State private var dragStartRatio: Double?

    var body: some View {
        let palette = theme.palette
        GeometryReader { geo in
            let total = max(1, geo.size.width)
            let dividerWidth: CGFloat = 1
            let usable = max(1, total - dividerWidth)
            let leftWidth = max(160, min(usable - 160, usable * CGFloat(session.splitRatio)))
            HStack(spacing: 0) {
                MarkdownEditorView(document: doc)
                    .frame(width: leftWidth)
                    .frame(maxHeight: .infinity)
                Rectangle()
                    .fill(palette.borderColor)
                    .frame(width: dividerWidth)
                    .frame(maxHeight: .infinity)
                    .overlay(
                        Color.clear
                            .frame(width: 11)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside {
                                    NSCursor.resizeLeftRight.push()
                                } else {
                                    NSCursor.pop()
                                }
                            }
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        if dragStartRatio == nil {
                                            dragStartRatio = session.splitRatio
                                        }
                                        let delta = Double(value.translation.width / total)
                                        session.setSplitRatio((dragStartRatio ?? session.splitRatio) + delta)
                                    }
                                    .onEnded { _ in
                                        dragStartRatio = nil
                                    }
                            )
                    )
                    .zIndex(1)
                PreviewWebView(document: doc)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct StatusBarView: View {
    @ObservedObject var document: MarkdownDocument
    let editor: EditorController
    @ObservedObject var status: EditorStatus
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager

    private static let extraLanguages = CodeHighlighter.availableLanguages.filter { $0 != "markdown" && $0 != "plaintext" }

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 10) {
            if let directory = document.fileURL?.deletingLastPathComponent().path {
                Text(directory)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(palette.secondaryTextColor.opacity(0.72))
            }
            Spacer(minLength: 8)
            languageMenu(palette)
            Text(L10n.t("status.position", status.line, status.column))
                .monospacedDigit()
            Text("·")
                .foregroundStyle(palette.borderColor)
            Text("\(status.lineCount)")
                .monospacedDigit()
        }
        .font(.system(size: 11))
        .foregroundStyle(palette.secondaryTextColor)
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(palette.surfaceColor)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.borderColor).frame(height: 1)
        }
    }

    private var languageTitle: String {
        if status.language == "plaintext" { return L10n.t("status.plainText") }
        return CodeHighlighter.displayName(for: status.language)
    }

    private func languageMenu(_ palette: Palette) -> some View {
        Menu {
            Button("Markdown") { selectLanguage("markdown") }
            Button(L10n.t("status.plainText")) { selectLanguage("plaintext") }
            Divider()
            ForEach(Self.extraLanguages, id: \.self) { language in
                Button(CodeHighlighter.displayName(for: language)) { selectLanguage(language) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                Text(languageTitle)
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7.5, weight: .semibold))
            }
            .foregroundStyle(palette.secondaryTextColor)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("status.language"))
    }

    private func selectLanguage(_ language: String) {
        editor.setLanguage(language)
    }
}

import AppKit
import Combine
import Foundation
import MarkdownEngine
import MarkdownEngineLatex
import MermaidRender
import SwiftUI

// MARK: - Image provider

final class NativeWysiwygImageProvider: ImageProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var baseDir: String
    private var cache: [String: NSImage] = [:]

    init(baseDir: String) {
        self.baseDir = baseDir
    }

    func updateBaseDir(_ directory: String) {
        lock.lock()
        if baseDir != directory {
            baseDir = directory
            cache.removeAll()
        }
        lock.unlock()
    }

    func image(for request: ImageRequest) -> NSImage? {
        lock.lock()
        let directory = baseDir
        lock.unlock()

        let raw = request.source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") || raw.hasPrefix("data:") { return nil }

        var path = raw
        if raw.hasPrefix("file://") {
            path = URL(string: raw)?.path ?? raw
        } else {
            path = raw.removingPercentEncoding ?? raw
        }
        let url: URL
        if path.hasPrefix("/") {
            url = URL(fileURLWithPath: path)
        } else {
            url = URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent(path)
                .standardizedFileURL
        }
        let key = url.path

        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard FileManager.default.fileExists(atPath: key), let image = NSImage(contentsOf: url) else { return nil }
        lock.lock()
        cache[key] = image
        lock.unlock()
        return image
    }

    func fingerprint() -> AnyHashable {
        lock.lock()
        defer { lock.unlock() }
        return baseDir
    }
}

// MARK: - Syntax highlighting

final class NativeWysiwygHighlighter: SyntaxHighlighter, @unchecked Sendable {
    private let palette: Palette

    init(palette: Palette) {
        self.palette = palette
    }

    func codeFont(size: CGFloat) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func backgroundColor() -> NSColor {
        palette.codeBackground
    }

    func highlight(code: String, language: String?) -> NSAttributedString? {
        guard let language, !language.isEmpty else { return nil }
        let ns = code as NSString
        let result = NSMutableAttributedString(string: code)
        let full = NSRange(location: 0, length: ns.length)
        result.addAttribute(.font, value: codeFont(size: 13), range: full)
        result.addAttribute(.foregroundColor, value: palette.text, range: full)

        var location = 0
        while location < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            var lineString = ns.substring(with: lineRange)
            if lineString.hasSuffix("\n") { lineString.removeLast() }
            if lineString.hasSuffix("\r") { lineString.removeLast() }
            if !lineString.isEmpty {
                for span in CodeHighlighter.spans(for: lineString as NSString, language: language, palette: palette) {
                    let start = lineRange.location + span.range.location
                    let length = min(span.range.length, max(0, NSMaxRange(lineRange) - start))
                    guard start >= 0, length > 0, start + length <= ns.length else { continue }
                    result.addAttribute(.foregroundColor, value: span.color, range: NSRange(location: start, length: length))
                }
            }
            location = NSMaxRange(lineRange)
        }
        return result
    }

    var appearanceDidChangeNotification: Notification.Name? { nil }
}

// MARK: - Diagram renderer

private struct DiagramBox: @unchecked Sendable {
    let image: NSImage?
}

final class NativeWysiwygDiagramRenderer: DiagramRenderer, @unchecked Sendable {
    private struct Entry {
        let image: NSImage?
    }

    private struct RenderKey: Hashable {
        let theme: String
        let source: String
    }

    private let lock = NSLock()
    private var theme: DiagramTheme
    private var cache: [RenderKey: Entry] = [:]
    private var inFlight: Set<RenderKey> = []
    private var version = 0
    var onUpdate: (() -> Void)?

    init(palette: Palette) {
        theme = Self.makeTheme(palette)
    }

    func setPalette(_ palette: Palette) {
        let newTheme = Self.makeTheme(palette)
        lock.lock()
        let changed = newTheme.fingerprint != theme.fingerprint
        if changed {
            theme = newTheme
            version &+= 1
        }
        lock.unlock()
    }

    func supports(language: String) -> Bool {
        language.lowercased() == "mermaid"
    }

    func image(language: String, source: String, maxWidth: CGFloat, theme editorTheme: MarkdownEditorTheme) -> DiagramImage? {
        guard supports(language: language) else { return nil }
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        lock.lock()
        let currentTheme = theme
        let key = RenderKey(theme: currentTheme.fingerprint, source: source)
        if let entry = cache[key] {
            lock.unlock()
            guard let image = entry.image else { return nil }
            return DiagramImage(image: image, size: image.size)
        }
        if inFlight.contains(key) {
            lock.unlock()
            return nil
        }
        inFlight.insert(key)
        lock.unlock()

        let renderer = self
        Task.detached(priority: .userInitiated) {
            let image = MermaidRenderer.image(source: source, theme: currentTheme)
            let box = DiagramBox(image: image)
            await MainActor.run {
                renderer.finish(key: key, image: box.image)
            }
        }
        return nil
    }

    @MainActor
    private func finish(key: RenderKey, image: NSImage?) {
        lock.lock()
        cache[key] = Entry(image: image)
        inFlight.remove(key)
        version &+= 1
        lock.unlock()
        onUpdate?()
    }

    func fingerprint() -> AnyHashable {
        lock.lock()
        defer { lock.unlock() }
        return version
    }

    private static func makeTheme(_ palette: Palette) -> DiagramTheme {
        DiagramTheme(
            ink: palette.text,
            secondaryTextColor: palette.secondaryText,
            tertiaryTextColor: palette.secondaryText.withAlphaComponent(0.6),
            canvas: palette.background,
            accent: palette.accent,
            hairline: palette.border,
            prefersDark: palette.isDark
        )
    }
}

// MARK: - Model

final class NativeWysiwygModel: ObservableObject {
    weak var document: MarkdownDocument?
    @Published var text: String
    @Published private(set) var diagramRevision = 0
    let controller: MarkdownEditorController

    private let imageProvider = NativeWysiwygImageProvider(baseDir: "")
    private let latexRenderer = SwiftMathBridge()
    private let diagramRenderer = NativeWysiwygDiagramRenderer(palette: ThemeManager.shared.palette)
    private var flushWork: DispatchWorkItem?
    private var pendingFlush = false
    private var isApplyingExternal = false
    private(set) var isActive = false

    init(document: MarkdownDocument) {
        self.document = document
        self.text = document.sourceText
        self.controller = MainActor.assumeIsolated { MarkdownEditorController() }
        diagramRenderer.onUpdate = { [weak self] in
            self?.diagramRevision &+= 1
        }
    }

    // MARK: Document sync

    func activate() {
        guard !isActive else { return }
        let source = document?.sourceText ?? text
        if source != text {
            applyExternalText(source)
        }
        isActive = true
    }

    func deactivate() {
        flushNow()
        isActive = false
    }

    func applyExternalText(_ value: String) {
        flushWork?.cancel()
        flushWork = nil
        pendingFlush = false
        isApplyingExternal = true
        if text != value {
            text = value
        }
        isApplyingExternal = false
    }

    func userEdit(_ value: String) {
        guard !isApplyingExternal, value != text else { return }
        text = value
        pendingFlush = true
        document?.nativeWysiwygDidChange()
        scheduleFlush()
    }

    private func scheduleFlush() {
        flushWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.flushNow()
            }
        }
        flushWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func flushNow() {
        flushWork?.cancel()
        flushWork = nil
        guard pendingFlush else { return }
        pendingFlush = false
        document?.applyWysiwygTextToSource(text)
    }

    // MARK: Configuration

    func makeConfiguration(palette: Palette, settings: SettingsStore) -> MarkdownEditorConfiguration {
        imageProvider.updateBaseDir(document?.fileURL?.deletingLastPathComponent().path ?? "")

        var theme = MarkdownEditorTheme()
        theme.bodyText = palette.text
        theme.mutedText = palette.secondaryText
        theme.disabledText = palette.secondaryText.withAlphaComponent(0.55)
        theme.headingMarker = palette.secondaryText
        theme.link = palette.accent
        theme.incompleteLink = palette.accent
        theme.findMatchHighlight = palette.accentSoft
        theme.findCurrentMatchHighlight = palette.accentSoft
        theme.latexLightModeText = palette.text
        theme.latexDarkModeText = palette.text
        theme.strikethroughColor = palette.secondaryText
        theme.markBackground = palette.accentSoft
        theme.background = palette.background
        theme.headingText = palette.text
        theme.inlineCodeText = palette.accent
        theme.blockquoteBar = palette.accent
        theme.blockquoteText = palette.secondaryText
        theme.rule = palette.border
        theme.tableBorder = palette.border
        theme.tableHeaderBackground = palette.accentSoft
        theme.selection = palette.selection
        theme.caret = palette.accent
        theme.chipBackground = palette.surface
        theme.tagChip = palette.accent
        theme.cardBackground = palette.surface
        theme.cardBorder = palette.border

        diagramRenderer.setPalette(palette)

        var config = MarkdownEditorConfiguration.default
        config.theme = theme
        config.readingWidth = 860
        config.textInsets = TextInsets(horizontal: 24, vertical: 28)
        config.spellChecking = SpellCheckingPolicy(
            continuousSpellChecking: false,
            grammarChecking: false,
            automaticSpellingCorrection: false
        )
        config.services.images = imageProvider
        config.services.syntaxHighlighter = NativeWysiwygHighlighter(palette: palette)
        config.services.latex = latexRenderer
        config.services.diagrams = diagramRenderer
        config.appearanceRevision = [
            palette.background.hexString,
            palette.surface.hexString,
            palette.border.hexString,
            palette.text.hexString,
            palette.secondaryText.hexString,
            palette.accent.hexString,
            palette.accentSoft.hexString,
            palette.codeBackground.hexString,
            palette.selection.hexString,
            palette.isDark ? "dark" : "light",
            settings.previewFontName,
            String(settings.previewFontSize),
        ].joined(separator: "|")
        return config
    }

    // MARK: Images and links

    func pasteImage(from pasteboard: NSPasteboard) -> String? {
        let urlOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: urlOptions) as? [URL] {
            let images = urls.filter { ImageDropHandler.isImage($0) }
            if !images.isEmpty {
                return markdownForImages(images)
            }
        }
        let pngData = Self.pastedPNGData(from: pasteboard)
        guard let pngData, let url = ImageDropHandler.writePastedImage(pngData: pngData) else { return nil }
        return markdownForImages([url])
    }

    func handleDroppedFiles(_ files: [DroppedFile]) async -> String? {
        let urls = files.map(\.url)
        let images = urls.filter { ImageDropHandler.isImage($0) }
        if images.isEmpty {
            if !urls.isEmpty {
                WindowManager.shared.openFiles(urls, preferredWindow: document?.session?.windowController)
            }
            return nil
        }
        return markdownForImages(images)
    }

    private func markdownForImages(_ urls: [URL]) -> String? {
        let prepared = ImageDropHandler.prepare(urls: urls, documentURL: document?.fileURL)
        guard !prepared.isEmpty else { return nil }
        return prepared.map { "![\($0.alt)](\($0.markdownPath))" }.joined(separator: "\n\n")
    }

    private static func pastedPNGData(from pasteboard: NSPasteboard) -> Data? {
        if let png = pasteboard.data(forType: .png), !png.isEmpty { return png }
        if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty,
           let rep = NSBitmapImageRep(data: tiff) {
            return rep.representation(using: .png, properties: [:])
        }
        return nil
    }

    func openLink(_ destination: String) {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return }

        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), !scheme.isEmpty {
            if ["http", "https", "mailto", "tel"].contains(scheme) {
                NSWorkspace.shared.open(url)
                return
            }
            if scheme == "file" {
                openLocalFile(url)
                return
            }
            return
        }

        let pathPart = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? trimmed
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        guard !decoded.isEmpty else { return }
        let url: URL
        if decoded.hasPrefix("/") {
            url = URL(fileURLWithPath: decoded)
        } else if let base = document?.fileURL?.deletingLastPathComponent() {
            url = base.appendingPathComponent(decoded).standardizedFileURL
        } else {
            return
        }
        openLocalFile(url)
    }

    private func openLocalFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ["md", "markdown", "mdx"].contains(ext) {
            WindowManager.shared.openFiles([url], preferredWindow: document?.session?.windowController)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Formatting

    func focus() {
        MainActor.assumeIsolated { controller.focus() }
    }

    func showFind(replacing: Bool) {
        MainActor.assumeIsolated { controller.showFind(replacing: replacing) }
    }

    func apply(_ command: FormatCommand) {
        MainActor.assumeIsolated { applyOnMain(command) }
    }

    @MainActor
    private func applyOnMain(_ command: FormatCommand) {
        switch command {
        case .bold:
            controller.toggle(.bold)
        case .italic:
            controller.toggle(.italic)
        case .strikethrough:
            controller.toggle(.strikethrough)
        case .inlineCode:
            controller.toggle(.code)
        case .heading(let level):
            applyHeading(level)
        case .bulletList:
            controller.setBlockStyle(.bullet)
        case .numberedList:
            controller.setBlockStyle(.numbered)
        case .taskList:
            controller.setBlockStyle(.task)
        case .quote:
            controller.setBlockStyle(.quote)
        case .link:
            insertLink(isImage: false)
        case .image:
            insertLink(isImage: true)
        case .codeBlock:
            insertCodeBlock()
        case .table:
            controller.insertTable(columns: 2, rows: 2)
        case .horizontalRule:
            controller.insertText("\n---\n", actionName: "Horizontal Rule")
        }
        controller.focus()
    }

    @MainActor
    private func applyHeading(_ level: Int) {
        guard let currentText = controller.text, let selection = controller.selectedRange else { return }
        let ns = currentText as NSString
        let lineRange = ns.lineRange(for: selection)
        let block = ns.substring(with: lineRange)
        let trailingNewline = block.hasSuffix("\n")
        var lines = block.components(separatedBy: "\n")
        if trailingNewline { lines.removeLast() }
        if lines.isEmpty { lines = [""] }

        let regex = try! NSRegularExpression(pattern: "^([ \\t]{0,3})(#{1,6})[ \\t]+(.*)$")
        struct ParsedLine {
            let indent: String
            let level: Int
            let content: String
        }
        let parsed: [ParsedLine] = lines.map { line in
            let lineNS = line as NSString
            let full = NSRange(location: 0, length: lineNS.length)
            if let match = regex.firstMatch(in: line, range: full) {
                return ParsedLine(
                    indent: lineNS.substring(with: match.range(at: 1)),
                    level: match.range(at: 2).length,
                    content: lineNS.substring(with: match.range(at: 3))
                )
            }
            return ParsedLine(indent: "", level: 0, content: line)
        }

        let alreadySameLevel = level > 0 && parsed.allSatisfy { $0.level == level }
        let newLines: [String] = parsed.map { line in
            if level == 0 || alreadySameLevel {
                return line.indent + line.content
            }
            return line.indent + String(repeating: "#", count: level) + " " + line.content
        }
        let replacement = newLines.joined(separator: "\n") + (trailingNewline ? "\n" : "")
        let newSelection: NSRange
        if selection.length == 0 {
            let oldFirst = parsed.first.map { line -> String in
                let prefix = line.level > 0 ? String(repeating: "#", count: line.level) + " " : ""
                return line.indent + prefix + line.content
            } ?? ""
            let delta = ((newLines.first ?? "") as NSString).length - (oldFirst as NSString).length
            newSelection = NSRange(location: max(lineRange.location, selection.location + delta), length: 0)
        } else {
            newSelection = NSRange(location: lineRange.location, length: (replacement as NSString).length - (trailingNewline ? 1 : 0))
        }
        controller.replace(lineRange, with: replacement, actionName: "Heading")
        controller.reveal(newSelection)
    }

    @MainActor
    private func insertLink(isImage: Bool) {
        guard let currentText = controller.text, let selection = controller.selectedRange else { return }
        let ns = currentText as NSString
        let selected = ns.substring(with: selection)
        let replacement: String
        let newSelection: NSRange
        if isImage {
            if selected.isEmpty {
                replacement = "![alt](path)"
                newSelection = NSRange(location: selection.location + 2, length: 3)
            } else {
                replacement = "![\(selected)](path)"
                newSelection = NSRange(location: selection.location + selected.utf16.count + 4, length: 4)
            }
        } else {
            if selected.isEmpty {
                replacement = "[text](url)"
                newSelection = NSRange(location: selection.location + 1, length: 4)
            } else {
                replacement = "[\(selected)](url)"
                newSelection = NSRange(location: selection.location + selected.utf16.count + 3, length: 3)
            }
        }
        controller.replace(selection, with: replacement, actionName: isImage ? "Insert Image" : "Insert Link")
        controller.reveal(newSelection)
    }

    @MainActor
    private func insertCodeBlock() {
        guard let currentText = controller.text, let selection = controller.selectedRange else { return }
        let ns = currentText as NSString
        let selected = ns.substring(with: selection)
        let replacement: String
        let newSelection: NSRange
        if selected.isEmpty {
            replacement = "```\n\n```"
            newSelection = NSRange(location: selection.location + 4, length: 0)
        } else {
            replacement = "```\n" + selected + "\n```"
            newSelection = NSRange(location: selection.location + 4, length: selected.utf16.count)
        }
        controller.replace(selection, with: replacement, actionName: "Code Block")
        controller.reveal(newSelection)
    }
}

struct NativeWysiwygView: View {
    @ObservedObject var document: MarkdownDocument
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var theme: ThemeManager
    @ObservedObject private var model: NativeWysiwygModel

    init(document: MarkdownDocument) {
        self.document = document
        self._model = ObservedObject(wrappedValue: document.nativeWysiwygModel)
    }

    var body: some View {
        let palette = theme.palette
        let configuration = model.makeConfiguration(palette: palette, settings: settings)
        let fontName = settings.previewFontName.isEmpty ? MarkdownFontName.system : settings.previewFontName
        let fontSize = CGFloat(settings.previewFontSize)
        NativeTextViewWrapper(
            text: Binding(
                get: { model.text },
                set: { model.userEdit($0) }
            ),
            configuration: configuration,
            fontName: fontName,
            fontSize: fontSize,
            documentId: document.id.uuidString,
            controller: model.controller,
            onPasteImage: { pasteboard in model.pasteImage(from: pasteboard) },
            onDropFiles: { files in await model.handleDroppedFiles(files) },
            onLinkClick: { destination in model.openLink(destination) }
        )
        .background(palette.backgroundColor)
        .onAppear { model.activate() }
        .onDisappear { model.deactivate() }
    }
}

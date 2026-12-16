import AppKit
import Combine
import Foundation

enum FormatCommand {
    case bold
    case italic
    case strikethrough
    case inlineCode
    case heading(Int)
    case bulletList
    case numberedList
    case taskList
    case quote
    case link
    case image
    case codeBlock
    case table
    case horizontalRule
}

final class EditorStatus: ObservableObject {
    @Published var line = 1
    @Published var column = 1
    @Published var lineCount = 1
    @Published var inCodeBlock = false
    @Published var language = "markdown"
}

final class EditorController: NSObject, NSTextViewDelegate {
    weak var document: MarkdownDocument?
    let status = EditorStatus()

    private(set) var scrollView: NSScrollView!
    private(set) var textView: MarkdownTextView!

    private let highlighter = MarkdownHighlighter()
    private var lineIndex = LineIndex()
    private var lineIndexNeedsRebuild = true
    private var blocks: MarkdownBlocks?
    private var blocksNeedRebuild = true
    private var overrideLanguage = "markdown"

    private var isProgrammaticChange = false
    private var highlightWork: DispatchWorkItem?
    private var fontSet = EditorFontSet(family: "", size: 14)
    private var styleSignature = ""
    private var lastWrap: Bool?
    private var suppressEditorScrollUntil = Date.distantPast
    private var lastScrollSyncTime = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var boundsToken: NSObjectProtocol?
    private var frameToken: NSObjectProtocol?

    private static let rxHeadingPrefix = try! NSRegularExpression(pattern: "^( {0,3})(#{1,6})([ \\t]+)(.*)$")
    private static let rxListPrefix = try! NSRegularExpression(pattern: "^([ \\t]*)([-*+]|\\d{1,9}[.)])([ \\t]+)(\\[[ xX]\\][ \\t]+)?(.*)$")
    private static let rxTaskState = try! NSRegularExpression(pattern: "^[ \\t]*(?:[-*+]|\\d{1,9}[.)])[ \\t]+\\[([ xX])\\]")

    var currentText: String {
        textView?.string ?? ""
    }

    init(document: MarkdownDocument) {
        self.document = document
        super.init()
        setupViews(initialText: document.currentText)
        observeNotifications()
        applyStyle(force: true)
        updateStatus()
    }

    deinit {
        highlightWork?.cancel()
        for token in observers { NotificationCenter.default.removeObserver(token) }
        if let boundsToken { NotificationCenter.default.removeObserver(boundsToken) }
        if let frameToken { NotificationCenter.default.removeObserver(frameToken) }
    }

    private func setupViews(initialText: String) {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        let container = NSTextContainer(size: NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 4
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)

        let textView = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 400), textContainer: container)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: 1_000_000, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isRichText = false
        textView.usesFontPanel = false
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 58, height: 16)
        textView.delegate = self
        textView.lineIndexProvider = { [weak self] in self?.currentLineIndex() }
        textView.onDropFiles = { [weak self] urls in
            guard let self, let session = self.document?.session else { return }
            WindowManager.shared.openFiles(urls, preferredWindow: session.windowController)
        }
        textView.onDropImages = { [weak self] urls, charIndex in
            self?.insertDroppedImages(urls, at: charIndex)
        }

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        scrollView.postsFrameChangedNotifications = true
        scrollView.documentView = textView

        self.textView = textView
        self.scrollView = scrollView

        isProgrammaticChange = true
        textView.string = initialText
        isProgrammaticChange = false
        lineIndex.rebuild(initialText)
        lineIndexNeedsRebuild = false
        blocks = nil
        blocksNeedRebuild = true
        textView.undoManager?.removeAllActions()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    private func observeNotifications() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .settingsDidChange, object: nil, queue: .main) { [weak self] notification in
            let key = notification.userInfo?["key"] as? String
            if key == "editor" { self?.applyStyle(force: true) }
        })
        observers.append(center.addObserver(forName: .themeDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.applyStyle(force: true)
        })
        boundsToken = center.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            self?.handleBoundsDidChange()
        }
        frameToken = center.addObserver(forName: NSView.frameDidChangeNotification, object: scrollView, queue: .main) { [weak self] _ in
            self?.handleFrameChange()
        }
    }

    // MARK: - Style & layout

    private func applyStyle(force: Bool) {
        guard let textView, let scrollView else { return }
        let settings = SettingsStore.shared
        let palette = ThemeManager.shared.palette
        let family = settings.editorFontName
        let size = CGFloat(settings.editorFontSize)
        let newFontSet = EditorFontSet(family: family, size: size)
        fontSet = newFontSet

        let signature = [
            palette.background.hexString, palette.text.hexString, palette.accent.hexString,
            palette.codeBackground.hexString, palette.secondaryText.hexString, palette.selection.hexString,
            palette.syntaxKeyword.hexString, palette.isDark ? "d" : "l",
            family, String(Double(size)), overrideLanguage,
        ].joined(separator: "|")
        let styleChanged = signature != styleSignature
        styleSignature = signature

        textView.showLineNumbers = settings.showLineNumbers
        textView.lineNumberColor = palette.secondaryText
        scrollView.backgroundColor = palette.background
        scrollView.drawsBackground = true
        textView.backgroundColor = palette.background
        textView.insertionPointColor = palette.accent
        textView.selectedTextAttributes = [
            .backgroundColor: palette.selection,
            .foregroundColor: palette.text,
        ]

        applyWrap(settings.wrapLines)
        updateGutterInset()

        let baseAttributes = makeBaseAttributes(palette: palette, fonts: newFontSet)
        textView.typingAttributes = baseAttributes

        if styleChanged || force {
            let storage = textView.textStorage!
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes(baseAttributes, range: fullRange)
            storage.endEditing()
            highlightVisible(immediate: true)
        } else {
            textView.needsDisplay = true
        }
    }

    private func makeBaseAttributes(palette: Palette, fonts: EditorFontSet) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: fonts.regular,
            .foregroundColor: palette.text,
            .paragraphStyle: paragraph,
        ]
    }

    private func applyWrap(_ wrap: Bool) {
        guard lastWrap != wrap || lastWrap == nil, let textView, let scrollView, let container = textView.textContainer else { return }
        lastWrap = wrap
        if wrap {
            container.widthTracksTextView = true
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            scrollView.hasHorizontalScroller = false
            let contentWidth = max(200, scrollView.contentSize.width)
            let inset = textView.textContainerInset
            container.containerSize = NSSize(width: max(120, contentWidth - inset.width * 2), height: CGFloat.greatestFiniteMagnitude)
            if abs(textView.frame.width - contentWidth) > 0.5 {
                textView.frame.size.width = contentWidth
            }
        } else {
            container.widthTracksTextView = false
            container.containerSize = NSSize(width: 1_000_000, height: CGFloat.greatestFiniteMagnitude)
            textView.minSize = NSSize(width: 0, height: 0)
            textView.maxSize = NSSize(width: 1_000_000, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            textView.autoresizingMask = []
            scrollView.hasHorizontalScroller = true
        }
        textView.needsDisplay = true
    }

    private func updateGutterInset() {
        guard let textView else { return }
        let settings = SettingsStore.shared
        let count = currentLineIndex().lineCount
        let digits = max(1, String(max(1, count)).count)
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: max(10, (CGFloat(settings.editorFontSize) * 0.78).rounded()), weight: .regular)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: numberFont]).width
        let insetWidth: CGFloat = settings.showLineNumbers ? max(46, ceil(digitWidth * CGFloat(max(2, digits))) + 26) : 16
        if textView.lineNumberFont.pointSize != numberFont.pointSize {
            textView.lineNumberFont = numberFont
        }
        if abs(textView.textContainerInset.width - insetWidth) > 0.5 {
            textView.textContainerInset = NSSize(width: insetWidth, height: 16)
            if settings.wrapLines, let scrollView, let container = textView.textContainer {
                let contentWidth = max(200, scrollView.contentSize.width)
                container.containerSize = NSSize(width: max(120, contentWidth - insetWidth * 2), height: CGFloat.greatestFiniteMagnitude)
            }
        }
    }

    private func handleFrameChange() {
        guard let textView, let scrollView, let container = textView.textContainer else { return }
        if SettingsStore.shared.wrapLines {
            let contentWidth = max(200, scrollView.contentSize.width)
            let width = max(120, contentWidth - textView.textContainerInset.width * 2)
            if abs(container.containerSize.width - width) > 0.5 {
                container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            }
            if abs(textView.frame.width - contentWidth) > 0.5 {
                textView.frame.size.width = contentWidth
            }
        }
        textView.needsDisplay = true
        scheduleHighlight()
    }

    // MARK: - Highlighting

    private func currentLineIndex() -> LineIndex {
        if lineIndexNeedsRebuild {
            let ns = (textView?.textStorage?.mutableString as NSString?) ?? ""
            lineIndex.rebuild(ns)
            lineIndexNeedsRebuild = false
            let digits = max(1, String(max(1, lineIndex.lineCount)).count)
            let settings = SettingsStore.shared
            let numberFont = textView?.lineNumberFont ?? .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            let digitWidth = ("0" as NSString).size(withAttributes: [.font: numberFont]).width
            let desiredInset: CGFloat = settings.showLineNumbers ? max(46, ceil(digitWidth * CGFloat(max(2, digits))) + 26) : 16
            if let textView, abs(textView.textContainerInset.width - desiredInset) > 0.5 {
                updateGutterInset()
            }
        }
        return lineIndex
    }

    private func currentBlocks() -> MarkdownBlocks {
        let index = currentLineIndex()
        if blocksNeedRebuild || blocks == nil {
            let ns = (textView?.textStorage?.mutableString as NSString?) ?? ""
            blocks = MarkdownBlocks(lineIndex: index, text: ns)
            blocksNeedRebuild = false
        }
        return blocks!
    }

    private func highlightVisible(immediate: Bool) {
        if immediate {
            highlightWork?.cancel()
            performHighlight()
            return
        }
        highlightWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.performHighlight() }
        highlightWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.055, execute: work)
    }

    private func scheduleHighlight() {
        highlightVisible(immediate: false)
    }

    private func performHighlight() {
        guard let textView, let storage = textView.textStorage, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        let palette = ThemeManager.shared.palette
        let visible = textView.visibleRect
        guard visible.height > 0, storage.length > 0 else { return }
        let containerRect = NSRect(x: 0, y: visible.minY - textView.textContainerOrigin.y, width: max(1, visible.width), height: visible.height)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: containerRect, in: container)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let ns = storage.mutableString as NSString
        let index = currentLineIndex()
        let blocks = currentBlocks()
        highlighter.highlight(
            storage: storage,
            text: ns,
            lineIndex: index,
            blocks: blocks,
            visibleRange: charRange,
            overrideLanguage: overrideLanguage,
            palette: palette,
            fonts: fontSet
        )
        textView.needsDisplay = true
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        guard !isProgrammaticChange else { return }
        lineIndexNeedsRebuild = true
        blocksNeedRebuild = true
        document?.editorDidChangeText()
        updateStatus()
        scheduleHighlight()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        updateStatus()
    }

    private func updateStatus() {
        guard let textView else { return }
        let index = currentLineIndex()
        let location = textView.selectedRange().location
        let line = index.lineNumber(forCharacter: location)
        let range = index.lineRange(line)
        let column: Int
        if line + 1 >= index.lineCount, range.isEmpty {
            column = 1
        } else {
            column = max(1, min(location - range.lowerBound + 1, max(1, range.count + 1)))
        }
        let blocks = currentBlocks()
        var inCodeBlock = false
        var language = overrideLanguage
        if let info = blocks.fence(forLine: line) {
            inCodeBlock = true
            language = info.fence.language.isEmpty ? "plaintext" : info.fence.language
        } else if overrideLanguage != "markdown" {
            language = overrideLanguage
        }

        if status.line != line + 1 { status.line = line + 1 }
        if status.column != column { status.column = column }
        if status.lineCount != index.lineCount { status.lineCount = index.lineCount }
        if status.inCodeBlock != inCodeBlock { status.inCodeBlock = inCodeBlock }
        if status.language != language { status.language = language }
    }

    func setLanguage(_ language: String) {
        guard let textView else { return }
        let index = currentLineIndex()
        let line = index.lineNumber(forCharacter: textView.selectedRange().location)
        let blocks = currentBlocks()
        if let info = blocks.fence(forLine: line), !info.isClose {
            let fence = info.fence
            let ns = textView.string as NSString
            let lineRange = index.lineRange(fence.openLine)
            let lineString = ns.substring(with: NSRange(location: lineRange.lowerBound, length: lineRange.count))
            let lineNS = lineString as NSString
            var i = 0
            while i < lineNS.length, lineNS.character(at: i) == 32 { i += 1 }
            i += fence.markerLength
            while i < lineNS.length, lineNS.character(at: i) == 32 || lineNS.character(at: i) == 9 { i += 1 }
            let infoStart = i
            var infoEnd = infoStart
            while infoEnd < lineNS.length {
                let c = lineNS.character(at: infoEnd)
                if c == 32 || c == 9 || c == 13 { break }
                infoEnd += 1
            }
            let tail = lineNS.substring(from: infoEnd)
            let newLanguage = language == "plaintext" ? "" : language
            let newLine = lineNS.substring(to: infoStart) + newLanguage + tail
            let fullRange = NSRange(location: lineRange.lowerBound, length: lineRange.count)
            replaceRange(fullRange, with: newLine)
            lineIndexNeedsRebuild = true
            blocksNeedRebuild = true
            applyStyle(force: true)
            updateStatus()
            return
        }

        overrideLanguage = language
        applyStyle(force: true)
        updateStatus()
    }

    // MARK: - Disk reload

    func replaceTextFromDisk(_ text: String) {
        guard let textView, let scrollView else { return }
        let oldTopLine = topVisibleLine()
        isProgrammaticChange = true
        textView.string = text
        lineIndexNeedsRebuild = true
        blocksNeedRebuild = true
        textView.undoManager?.removeAllActions()
        let length = textView.textStorage?.length ?? 0
        let anchor = min(textView.selectedRange().location, length)
        textView.setSelectedRange(NSRange(location: anchor, length: 0))
        textView.scrollToBeginningOfDocument(nil)
        applyStyle(force: true)
        isProgrammaticChange = false
        updateStatus()
        if let oldTopLine {
            scrollEditor(toLine: oldTopLine)
        }
        _ = scrollView
    }

    // MARK: - WYSIWYG sync

    /// Replaces the editor contents with Markdown coming from the WYSIWYG editor.
    /// Does not touch the web view; keeps the caret clamped to the document.
    func replaceTextFromWYSIWYG(_ text: String) {
        guard let textView else { return }
        guard textView.string != text else { return }
        let anchor = textView.selectedRange().location
        isProgrammaticChange = true
        textView.string = text
        isProgrammaticChange = false
        lineIndexNeedsRebuild = true
        blocksNeedRebuild = true
        let length = textView.textStorage?.length ?? 0
        let clamped = max(0, min(anchor, length))
        textView.setSelectedRange(NSRange(location: clamped, length: 0))
        updateStatus()
        scheduleHighlight()
    }

    // MARK: - Scrolling & sync

    private func topVisibleLine() -> Double? {
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return nil }
        let storageLength = textView.textStorage?.length ?? 0
        guard storageLength > 0 else { return 0 }
        let y = scrollView.contentView.bounds.minY - textView.textContainerOrigin.y + 2
        let glyphIndex = layoutManager.glyphIndex(for: NSPoint(x: 0, y: max(0, y)), in: container)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        return currentLineIndex().fractionalLine(forCharacter: charIndex)
    }

    private func handleBoundsDidChange() {
        guard let textView else { return }
        if SettingsStore.shared.wrapLines, let scrollView, let container = textView.textContainer {
            let contentWidth = max(200, scrollView.contentSize.width)
            let width = max(120, contentWidth - textView.textContainerInset.width * 2)
            if abs(container.containerSize.width - width) > 0.5 {
                container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
                textView.frame.size.width = contentWidth
                scheduleHighlight()
            }
        }
        textView.needsDisplay = true
        guard textView.window != nil else { return }
        let now = Date()
        guard now >= suppressEditorScrollUntil else { return }
        guard now.timeIntervalSince(lastScrollSyncTime) >= 0.016 else { return }
        lastScrollSyncTime = now
        if let line = topVisibleLine() {
            document?.existingPreviewController?.scrollPreview(toLine: line)
        }
    }

    func scrollEditor(toLine line: Double) {
        guard let textView, let scrollView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        suppressEditorScrollUntil = Date().addingTimeInterval(0.22)
        let index = currentLineIndex()
        let offset = index.characterOffset(forFractionalLine: line)
        let storageLength = textView.textStorage?.length ?? 0
        let y: CGFloat
        if storageLength == 0 {
            y = 0
        } else {
            let clamped = max(0, min(offset, storageLength - 1))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: clamped)
            let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
            y = rect.minY + textView.textContainerOrigin.y - 10
        }
        let clip = scrollView.contentView
        let maxY = max(0, textView.frame.height - clip.bounds.height)
        let targetY = max(0, min(y, maxY))
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: targetY))
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: - Formatting

    func apply(_ command: FormatCommand) {
        guard let textView else { return }
        switch command {
        case .bold:
            toggleWrap(prefix: "**", suffix: "**")
        case .italic:
            toggleWrap(prefix: "*", suffix: "*")
        case .strikethrough:
            toggleWrap(prefix: "~~", suffix: "~~")
        case .inlineCode:
            toggleWrap(prefix: "`", suffix: "`")
        case .heading(let level):
            transformSelectedLines { line, _ in
                Self.transformHeading(line, level: level)
            }
        case .bulletList:
            transformSelectedLines { line, _ in Self.transformBullet(line) }
        case .numberedList:
            transformSelectedLines { line, index in Self.transformNumbered(line, index: index) }
        case .taskList:
            transformSelectedLines { line, _ in Self.transformTask(line) }
        case .quote:
            transformSelectedLines { line, _ in Self.transformQuote(line) }
        case .link:
            insertLink(isImage: false)
        case .image:
            insertLink(isImage: true)
        case .codeBlock:
            insertCodeBlock()
        case .table:
            insertTable()
        case .horizontalRule:
            let sel = textView.selectedRange()
            replaceRange(sel, with: "\n---\n", selection: NSRange(location: sel.location + 5, length: 0))
        }
        textView.window?.makeFirstResponder(textView)
    }

    private func replaceRange(_ range: NSRange, with replacement: String, selection: NSRange? = nil) {
        guard let textView else { return }
        if textView.shouldChangeText(in: range, replacementString: replacement) {
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            if let selection {
                let length = textView.textStorage?.length ?? 0
                let location = max(0, min(selection.location, length))
                let safeLength = max(0, min(selection.length, length - location))
                textView.setSelectedRange(NSRange(location: location, length: safeLength))
            }
        }
    }

    private func toggleWrap(prefix: String, suffix: String) {
        guard let textView else { return }
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let prefixLength = prefix.utf16.count
        let suffixLength = suffix.utf16.count

        let hasPrefixBefore = sel.location >= prefixLength && ns.substring(with: NSRange(location: sel.location - prefixLength, length: prefixLength)) == prefix
        let afterEnd = NSMaxRange(sel)
        let hasSuffixAfter = afterEnd + suffixLength <= ns.length && ns.substring(with: NSRange(location: afterEnd, length: suffixLength)) == suffix

        if hasPrefixBefore, hasSuffixAfter {
            let fullRange = NSRange(location: sel.location - prefixLength, length: sel.length + prefixLength + suffixLength)
            let inner = ns.substring(with: sel)
            replaceRange(fullRange, with: inner, selection: NSRange(location: sel.location - prefixLength, length: sel.length))
            return
        }

        if sel.length == 0 {
            let insertion = prefix + suffix
            replaceRange(sel, with: insertion, selection: NSRange(location: sel.location + prefixLength, length: 0))
        } else {
            let selectedText = ns.substring(with: sel)
            let replacement = prefix + selectedText + suffix
            replaceRange(sel, with: replacement, selection: NSRange(location: sel.location + prefixLength, length: sel.length))
        }
    }

    private func transformSelectedLines(_ transform: (String, Int) -> String) {
        guard let textView else { return }
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let index = currentLineIndex()
        let startLine = index.lineNumber(forCharacter: sel.location)
        let endChar: Int
        if sel.length > 0 {
            endChar = max(sel.location, NSMaxRange(sel) - 1)
        } else {
            endChar = sel.location
        }
        let endLine = index.lineNumber(forCharacter: min(endChar, max(0, ns.length)))
        let start = index.lineStarts[startLine]
        let end: Int
        if endLine + 1 < index.lineCount {
            end = index.lineStarts[endLine + 1] - 1
        } else {
            end = ns.length
        }
        let fullRange = NSRange(location: start, length: max(0, end - start))
        let original = ns.substring(with: fullRange)
        let lines = original.components(separatedBy: "\n")
        let transformed = lines.enumerated().map { transform($0.element, $0.offset) }.joined(separator: "\n")
        replaceRange(fullRange, with: transformed, selection: NSRange(location: start, length: transformed.utf16.count))
    }

    private static func transformHeading(_ line: String, level: Int) -> String {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        if let match = rxHeadingPrefix.firstMatch(in: line, range: full) {
            let indent = ns.substring(with: match.range(at: 1))
            let existingLevel = match.range(at: 2).length
            let content = ns.substring(with: match.range(at: 4))
            if level == 0 || existingLevel == level {
                return indent + content
            }
            let hashes = String(repeating: "#", count: level)
            return indent + hashes + " " + content
        }
        if level == 0 { return line }
        let hashes = String(repeating: "#", count: level)
        return hashes + " " + line
    }

    private struct ParsedListLine {
        let indent: String
        let marker: String
        let spacing: String
        let task: String?
        let content: String

        var isTask: Bool { task != nil }
        var isOrdered: Bool { marker.first?.isNumber == true }
    }

    private static func parseList(_ line: String) -> ParsedListLine? {
        let ns = line as NSString
        let full = NSRange(location: 0, length: ns.length)
        guard let match = rxListPrefix.firstMatch(in: line, range: full) else { return nil }
        let taskRange = match.range(at: 4)
        let task: String? = taskRange.location == NSNotFound ? nil : ns.substring(with: taskRange)
        return ParsedListLine(
            indent: ns.substring(with: match.range(at: 1)),
            marker: ns.substring(with: match.range(at: 2)),
            spacing: ns.substring(with: match.range(at: 3)),
            task: task,
            content: ns.substring(with: match.range(at: 5))
        )
    }

    private static func transformBullet(_ line: String) -> String {
        if let parsed = parseList(line) {
            if !parsed.isOrdered, !parsed.isTask {
                return parsed.indent + parsed.content
            }
            return parsed.indent + "- " + parsed.content
        }
        return "- " + line
    }

    private static func transformNumbered(_ line: String, index: Int) -> String {
        if let parsed = parseList(line) {
            if parsed.isOrdered {
                if let task = parsed.task {
                    return parsed.indent + "- " + task + parsed.content
                }
                return parsed.indent + parsed.content
            }
            return parsed.indent + "\(index + 1). " + (parsed.task ?? "") + parsed.content
        }
        return "\(index + 1). " + line
    }

    private static func transformTask(_ line: String) -> String {
        if let parsed = parseList(line) {
            if parsed.isTask {
                if parsed.isOrdered {
                    return parsed.indent + "- " + parsed.content
                }
                return parsed.indent + parsed.marker + parsed.spacing + parsed.content
            }
            if parsed.isOrdered || parsed.marker == "-" || parsed.marker == "*" || parsed.marker == "+" {
                return parsed.indent + "- [ ] " + parsed.content
            }
        }
        return "- [ ] " + line
    }

    private static func transformQuote(_ line: String) -> String {
        let leadingCount = line.prefix { $0 == " " || $0 == "\t" }.count
        let prefix = String(line.prefix(leadingCount))
        let rest = String(line.dropFirst(leadingCount))
        if rest.hasPrefix("> ") {
            return prefix + String(rest.dropFirst(2))
        }
        if rest == ">" {
            return prefix
        }
        if rest.hasPrefix(">") {
            return prefix + String(rest.dropFirst())
        }
        return prefix + "> " + rest
    }

    private func insertLink(isImage: Bool) {
        guard let textView else { return }
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let selected = ns.substring(with: sel)
        if isImage {
            if selected.isEmpty {
                let text = "![alt](path)"
                replaceRange(sel, with: text, selection: NSRange(location: sel.location + 2, length: 3))
            } else {
                let replacement = "![" + selected + "](path)"
                replaceRange(sel, with: replacement, selection: NSRange(location: sel.location + selected.utf16.count + 4, length: 4))
            }
        } else {
            if selected.isEmpty {
                let text = "[text](url)"
                replaceRange(sel, with: text, selection: NSRange(location: sel.location + 1, length: 4))
            } else {
                let replacement = "[" + selected + "](url)"
                replaceRange(sel, with: replacement, selection: NSRange(location: sel.location + selected.utf16.count + 3, length: 3))
            }
        }
    }

    private func insertCodeBlock() {
        guard let textView else { return }
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let selected = ns.substring(with: sel)
        if selected.isEmpty {
            let insertion = "```\n\n```"
            replaceRange(sel, with: insertion, selection: NSRange(location: sel.location + 4, length: 0))
        } else {
            let replacement = "```\n" + selected + "\n```"
            replaceRange(sel, with: replacement, selection: NSRange(location: sel.location + 4, length: selected.utf16.count))
        }
    }

    private func insertTable() {
        guard let textView else { return }
        let sel = textView.selectedRange()
        let template = "| Column 1 | Column 2 |\n| --- | --- |\n|  |  |"
        replaceRange(sel, with: template, selection: NSRange(location: sel.location + 2, length: 8))
    }

    // MARK: - Preview task checkboxes

    /// Toggles the `[ ]` / `[x]` marker on a zero-based line.
    func toggleTask(atLine line: Int) {
        guard let textView else { return }
        let index = currentLineIndex()
        guard line >= 0, line < index.lineCount else { return }
        let range = index.lineRange(line)
        let ns = textView.string as NSString
        guard range.lowerBound >= 0, range.upperBound <= ns.length else { return }
        let lineString = ns.substring(with: NSRange(location: range.lowerBound, length: range.count))
        let lineNS = lineString as NSString
        guard let match = Self.rxTaskState.firstMatch(in: lineString, range: NSRange(location: 0, length: lineNS.length)) else { return }
        let stateRange = match.range(at: 1)
        let current = lineNS.substring(with: stateRange)
        let replacement = current == " " ? "x" : " "
        let target = NSRange(location: range.lowerBound + stateRange.location, length: stateRange.length)
        replaceRange(target, with: replacement, selection: textView.selectedRange())
    }

    // MARK: - Dropped images

    private func insertDroppedImages(_ urls: [URL], at location: Int) {
        guard let document, let textView else { return }
        let prepared = ImageDropHandler.prepare(urls: urls, documentURL: document.fileURL)
        guard !prepared.isEmpty else { return }
        let markdown = prepared.map { "![\($0.alt)](\($0.markdownPath))" }.joined(separator: "\n\n")
        let ns = textView.string as NSString
        let plan = ImageDropHandler.standaloneInsertion(text: ns, index: location, markdown: markdown)
        let cursor = plan.location + plan.text.utf16.count
        replaceRange(NSRange(location: plan.location, length: 0), with: plan.text, selection: NSRange(location: cursor, length: 0))
        textView.window?.makeFirstResponder(textView)
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}

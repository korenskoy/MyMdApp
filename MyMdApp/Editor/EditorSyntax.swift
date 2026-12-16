import AppKit
import Foundation

enum EditorFonts {
    static func font(family: String, size: CGFloat, bold: Bool) -> NSFont {
        if family.isEmpty {
            return NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        }
        if let font = NSFontManager.shared.font(withFamily: family, traits: bold ? .boldFontMask : [], weight: bold ? 9 : 5, size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
    }
}

struct EditorFontSet {
    static let headingScales: [CGFloat] = [1.7, 1.45, 1.25, 1.15, 1.07, 1.0]

    let family: String
    let size: CGFloat
    let regular: NSFont
    let bold: NSFont
    let headingRegular: [NSFont]
    let headingBold: [NSFont]

    init(family: String, size: CGFloat) {
        self.family = family
        self.size = size
        regular = EditorFonts.font(family: family, size: size, bold: false)
        bold = EditorFonts.font(family: family, size: size, bold: true)
        headingRegular = Self.headingScales.map { EditorFonts.font(family: family, size: (size * $0).rounded(), bold: false) }
        headingBold = Self.headingScales.map { EditorFonts.font(family: family, size: (size * $0).rounded(), bold: true) }
    }
}

final class MarkdownHighlighter {
    private static func regex(_ pattern: String) -> NSRegularExpression {
        (try? NSRegularExpression(pattern: pattern)) ?? NSRegularExpression()
    }

    private static let rxHeading = regex("^( {0,3})(#{1,6})(?:[ \\t]+(.*))?$")
    private static let rxHorizontalRule = regex("^ {0,3}([-*_])(?:[ \\t]*\\1){2,}[ \\t]*$")
    private static let rxTableSeparator = regex("^ {0,3}\\|?[ \\t]*:?-+:?[ \\t]*(?:\\|[ \\t]*:?-+:?[ \\t]*)*\\|?[ \\t]*$")
    private static let rxBlockquote = regex("^(?: {0,3}>[ \\t]?)+")
    private static let rxListMarker = regex("^([ \\t]*)([-*+]|\\d{1,9}[.)])([ \\t]+)(\\[[ xX]\\][ \\t]+)?")

    private static let rxInlineCode = regex("`([^`\\n]+)`")
    private static let rxLink = regex("(!?)\\[([^\\]]*)\\]\\(([^)\\n]*)\\)")
    private static let rxAutolink = regex("<((?:https?://|mailto:)[^>\\s]+)>")
    private static let rxBoldItalic = regex("\\*\\*\\*(?!\\s)(.+?)(?<!\\s)\\*\\*\\*")
    private static let rxBoldStar = regex("\\*\\*(?!\\s)(.+?)(?<!\\s)\\*\\*")
    private static let rxBoldUnderscore = regex("__(?!\\s)(.+?)(?<!\\s)__")
    private static let rxItalicStar = regex("(?<!\\*)\\*(?!\\s)([^*\\n]+?)(?<!\\s)\\*(?!\\*)")
    private static let rxItalicUnderscore = regex("(?<![\\w_])_(?!\\s)([^_\\n]+?)(?<!\\s)_(?![\\w_])")
    private static let rxStrike = regex("~~(?!\\s)(.+?)(?<!\\s)~~")

    private let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.lineBreakMode = .byWordWrapping
        return style
    }()

    func highlight(
        storage: NSTextStorage,
        text: NSString,
        lineIndex: LineIndex,
        blocks: MarkdownBlocks,
        visibleRange: NSRange,
        overrideLanguage: String,
        palette: Palette,
        fonts: EditorFontSet
    ) {
        let total = text.length
        guard total > 0, lineIndex.utf16Length == total else { return }

        let rawStart = max(0, visibleRange.location - 4000)
        let rawEnd = min(total, max(visibleRange.location, NSMaxRange(visibleRange)) + 4000)
        let startLine = lineIndex.lineNumber(forCharacter: rawStart)
        let endLine = lineIndex.lineNumber(forCharacter: rawEnd)
        let regionStart = lineIndex.lineStarts[startLine]
        let regionEnd: Int
        if endLine + 1 < lineIndex.lineCount {
            regionEnd = lineIndex.lineStarts[endLine + 1]
        } else {
            regionEnd = total
        }
        guard regionEnd > regionStart else { return }
        let region = NSRange(location: regionStart, length: regionEnd - regionStart)

        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: fonts.regular,
            .foregroundColor: palette.text,
            .paragraphStyle: paragraphStyle,
        ]

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: region)

        let override = overrideLanguage.lowercased()
        if override != "markdown" {
            if override != "plaintext" {
                for line in startLine...endLine {
                    let range = lineIndex.lineRange(line)
                    guard range.count > 0 else { continue }
                    let lineString = text.substring(with: NSRange(location: range.lowerBound, length: range.count)) as NSString
                    let spans = CodeHighlighter.spans(for: lineString, language: override, palette: palette)
                    for span in spans {
                        storage.addAttribute(.foregroundColor, value: span.color, range: NSRange(location: range.lowerBound + span.range.location, length: span.range.length))
                    }
                }
            }
            storage.endEditing()
            return
        }

        for line in startLine...endLine {
            let range = lineIndex.lineRange(line)
            let lineString = text.substring(with: NSRange(location: range.lowerBound, length: range.count)) as NSString

            if blocks.isFrontmatter(line) {
                highlightFrontmatterLine(lineString, lineNumber: line, lineStart: range.lowerBound, closeLine: blocks.frontmatterCloseLine, storage: storage, palette: palette, fonts: fonts)
                continue
            }

            if let info = blocks.fence(forLine: line) {
                if info.isOpen {
                    highlightFenceOpen(lineString, lineStart: range.lowerBound, fence: info.fence, storage: storage, palette: palette)
                } else if info.isClose {
                    if lineString.length > 0 {
                        storage.addAttribute(.foregroundColor, value: palette.syntaxComment, range: NSRange(location: range.lowerBound, length: lineString.length))
                    }
                } else {
                    highlightCodeLine(lineString, lineStart: range.lowerBound, language: info.fence.language, storage: storage, palette: palette)
                }
                continue
            }

            highlightNormalLine(lineString, lineStart: range.lowerBound, storage: storage, palette: palette, fonts: fonts)
        }

        storage.endEditing()
    }

    private func highlightFrontmatterLine(
        _ line: NSString,
        lineNumber: Int,
        lineStart: Int,
        closeLine: Int?,
        storage: NSTextStorage,
        palette: Palette,
        fonts: EditorFontSet
    ) {
        let length = line.length
        guard length > 0 else { return }
        let full = NSRange(location: lineStart, length: length)
        if lineNumber == 0 || lineNumber == closeLine {
            storage.addAttribute(.foregroundColor, value: palette.syntaxMeta, range: full)
            return
        }
        let colon = line.range(of: ":")
        if colon.location != NSNotFound {
            let keyRange = NSRange(location: lineStart, length: colon.location)
            storage.addAttribute(.foregroundColor, value: palette.syntaxAttribute, range: keyRange)
            let valueRange = NSRange(location: lineStart + colon.location + 1, length: length - colon.location - 1)
            storage.addAttribute(.foregroundColor, value: palette.syntaxString, range: valueRange)
        } else {
            storage.addAttribute(.foregroundColor, value: palette.secondaryText, range: full)
        }
    }

    private func highlightFenceOpen(_ line: NSString, lineStart: Int, fence: MarkdownBlocks.Fence, storage: NSTextStorage, palette: Palette) {
        let length = line.length
        guard length > 0 else { return }
        let full = NSRange(location: lineStart, length: length)
        storage.addAttribute(.foregroundColor, value: palette.syntaxComment, range: full)
        if !fence.info.isEmpty {
            let infoRange = line.range(of: fence.info, options: .backwards)
            if infoRange.location != NSNotFound {
                let global = NSRange(location: lineStart + infoRange.location, length: infoRange.length)
                storage.addAttribute(.foregroundColor, value: palette.syntaxString, range: global)
            }
        }
    }

    private func highlightCodeLine(_ line: NSString, lineStart: Int, language: String, storage: NSTextStorage, palette: Palette) {
        let length = line.length
        guard length > 0 else { return }
        let full = NSRange(location: lineStart, length: length)
        storage.addAttribute(.backgroundColor, value: palette.codeBackground, range: full)
        let spans = CodeHighlighter.spans(for: line, language: language, palette: palette)
        for span in spans {
            storage.addAttribute(.foregroundColor, value: span.color, range: NSRange(location: lineStart + span.range.location, length: span.range.length))
        }
    }

    private func highlightNormalLine(_ line: NSString, lineStart: Int, storage: NSTextStorage, palette: Palette, fonts: EditorFontSet) {
        let length = line.length
        guard length > 0 else { return }
        let fullLocal = NSRange(location: 0, length: length)
        let fullGlobal = NSRange(location: lineStart, length: length)

        if let match = Self.rxHeading.firstMatch(in: line as String, range: fullLocal) {
            let hashRange = match.range(at: 2)
            let level = max(1, min(6, hashRange.length))
            let headingFont = fonts.headingBold[level - 1]
            storage.addAttribute(.font, value: headingFont, range: fullGlobal)
            storage.addAttribute(.foregroundColor, value: palette.accent, range: NSRange(location: lineStart + hashRange.location, length: hashRange.length))
            let contentRange = match.range(at: 3)
            if contentRange.location != NSNotFound, contentRange.length > 0 {
                applyInline(line: line, lineStart: lineStart, range: contentRange, headingLevel: level, storage: storage, palette: palette, fonts: fonts)
            }
            return
        }

        let lineText = line as String
        if Self.rxHorizontalRule.firstMatch(in: lineText, range: fullLocal) != nil {
            storage.addAttribute(.foregroundColor, value: palette.secondaryText, range: fullGlobal)
            return
        }

        if Self.rxTableSeparator.firstMatch(in: lineText, range: fullLocal) != nil {
            storage.addAttribute(.foregroundColor, value: palette.secondaryText, range: fullGlobal)
            return
        }

        if let quoteMatch = Self.rxBlockquote.firstMatch(in: lineText, range: fullLocal) {
            storage.addAttribute(.foregroundColor, value: palette.secondaryText, range: fullGlobal)
            let marker = quoteMatch.range
            storage.addAttribute(.foregroundColor, value: palette.syntaxComment, range: NSRange(location: lineStart + marker.location, length: marker.length))
            let restStart = marker.location + marker.length
            if restStart < length {
                applyInline(line: line, lineStart: lineStart, range: NSRange(location: restStart, length: length - restStart), headingLevel: nil, storage: storage, palette: palette, fonts: fonts)
            }
            return
        }

        if let listMatch = Self.rxListMarker.firstMatch(in: lineText, range: fullLocal) {
            let marker = listMatch.range(at: 2)
            storage.addAttribute(.foregroundColor, value: palette.accent, range: NSRange(location: lineStart + marker.location, length: marker.length))
            let task = listMatch.range(at: 4)
            if task.location != NSNotFound, task.length > 0 {
                storage.addAttribute(.foregroundColor, value: palette.accent, range: NSRange(location: lineStart + task.location, length: task.length))
            }
            let contentStart = listMatch.range.location + listMatch.range.length
            if contentStart < length {
                applyInline(line: line, lineStart: lineStart, range: NSRange(location: contentStart, length: length - contentStart), headingLevel: nil, storage: storage, palette: palette, fonts: fonts)
            }
            return
        }

        applyInline(line: line, lineStart: lineStart, range: fullLocal, headingLevel: nil, storage: storage, palette: palette, fonts: fonts)
    }

    private func applyInline(
        line: NSString,
        lineStart: Int,
        range: NSRange,
        headingLevel: Int?,
        storage: NSTextStorage,
        palette: Palette,
        fonts: EditorFontSet
    ) {
        guard range.length > 0 else { return }
        let text = line as String
        var occupied: [NSRange] = []
        let contentFont: NSFont = headingLevel.map { fonts.headingBold[$0 - 1] } ?? fonts.bold

        func global(_ local: NSRange) -> NSRange {
            NSRange(location: lineStart + local.location, length: local.length)
        }

        func isOccupied(_ candidate: NSRange) -> Bool {
            for existing in occupied where NSIntersectionRange(existing, candidate).length > 0 {
                return true
            }
            return false
        }

        func markOccupied(_ candidate: NSRange) {
            occupied.append(candidate)
        }

        // Inline code
        for match in Self.rxInlineCode.matches(in: text, range: range) {
            let full = match.range
            guard !isOccupied(full) else { continue }
            let g = global(full)
            storage.addAttributes([
                .font: fonts.regular,
                .foregroundColor: palette.accent,
                .backgroundColor: palette.codeBackground,
            ], range: g)
            markOccupied(full)
        }

        // Links and images
        for match in Self.rxLink.matches(in: text, range: range) {
            let full = match.range
            guard !isOccupied(full) else { continue }
            storage.addAttribute(.foregroundColor, value: palette.secondaryText, range: global(full))
            let label = match.range(at: 2)
            if label.location != NSNotFound, label.length > 0 {
                storage.addAttribute(.foregroundColor, value: palette.accent, range: global(label))
            }
            let url = match.range(at: 3)
            if url.location != NSNotFound, url.length > 0 {
                storage.addAttribute(.foregroundColor, value: palette.syntaxString, range: global(url))
            }
            markOccupied(full)
        }

        // Autolinks
        for match in Self.rxAutolink.matches(in: text, range: range) {
            let full = match.range
            guard !isOccupied(full) else { continue }
            storage.addAttribute(.foregroundColor, value: palette.accent, range: global(full))
            markOccupied(full)
        }

        func applyDelimited(_ regex: NSRegularExpression, markerColor: Palette? = nil, contentAttributes: [NSAttributedString.Key: Any]) {
            for match in regex.matches(in: text, range: range) {
                let full = match.range
                guard !isOccupied(full) else { continue }
                let content = match.range(at: 1)
                guard content.location != NSNotFound, content.length > 0 else { continue }
                if markerColor != nil {
                    let prefix = NSRange(location: full.location, length: content.location - full.location)
                    let suffixStart = content.location + content.length
                    let suffix = NSRange(location: suffixStart, length: full.location + full.length - suffixStart)
                    if prefix.length > 0 {
                        storage.addAttribute(.foregroundColor, value: palette.secondaryText, range: global(prefix))
                    }
                    if suffix.length > 0 {
                        storage.addAttribute(.foregroundColor, value: palette.secondaryText, range: global(suffix))
                    }
                }
                storage.addAttributes(contentAttributes, range: global(content))
                markOccupied(full)
            }
        }

        applyDelimited(Self.rxBoldItalic, markerColor: palette, contentAttributes: [.font: contentFont, .obliqueness: 0.18])
        applyDelimited(Self.rxBoldStar, markerColor: palette, contentAttributes: [.font: contentFont])
        applyDelimited(Self.rxBoldUnderscore, markerColor: palette, contentAttributes: [.font: contentFont])
        applyDelimited(Self.rxStrike, markerColor: palette, contentAttributes: [.foregroundColor: palette.secondaryText, .strikethroughStyle: NSUnderlineStyle.single.rawValue])
        applyDelimited(Self.rxItalicStar, markerColor: palette, contentAttributes: [.obliqueness: 0.18])
        applyDelimited(Self.rxItalicUnderscore, markerColor: palette, contentAttributes: [.obliqueness: 0.18])
    }
}

import AppKit

final class MarkdownTextView: NSTextView {
    var showLineNumbers = true {
        didSet {
            needsDisplay = true
        }
    }
    var lineNumberFont: NSFont = .monospacedDigitSystemFont(ofSize: 11, weight: .regular) {
        didSet { needsDisplay = true }
    }
    var lineNumberColor: NSColor = .secondaryLabelColor {
        didSet { needsDisplay = true }
    }
    var lineIndexProvider: (() -> LineIndex?)?
    var onDropFiles: (([URL]) -> Void)?
    var onDropImages: (([URL], Int) -> Void)?

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        drawLineNumbers()
        super.draw(dirtyRect)
    }

    private func drawLineNumbers() {
        guard showLineNumbers,
              let layoutManager,
              let textContainer,
              let lineIndex = lineIndexProvider?()
        else { return }

        let visible = visibleRect
        guard visible.height > 0, visible.width > 0 else { return }

        let containerVisible = NSRect(
            x: 0,
            y: visible.minY - textContainerOrigin.y,
            width: max(1, visible.width - textContainerInset.width),
            height: visible.height
        )
        let glyphRange = layoutManager.glyphRange(forBoundingRect: containerVisible, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let textLength = textStorage?.length ?? 0

        let firstLine = lineIndex.lineNumber(forCharacter: charRange.location)
        let lastLine = lineIndex.lineNumber(forCharacter: min(NSMaxRange(charRange), textLength))
        guard firstLine <= lastLine else { return }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: lineNumberFont,
            .foregroundColor: lineNumberColor,
        ]
        let maxX = textContainerInset.width - 14
        let ascentDelta = (font?.ascender ?? 0) - lineNumberFont.ascender
        let numberLineHeight = lineNumberFont.ascender - lineNumberFont.descender + lineNumberFont.leading

        for line in firstLine...lastLine {
            let lineRange = lineIndex.lineRange(line)
            let charIndex = lineRange.lowerBound
            let y: CGFloat

            if charIndex >= textLength {
                let extra = layoutManager.extraLineFragmentRect
                guard extra.height > 0 else { continue }
                y = extra.minY + textContainerOrigin.y
            } else {
                let glyphIndex = layoutManager.glyphIndexForCharacter(at: charIndex)
                let rect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
                y = rect.minY + textContainerOrigin.y
            }

            if y > visible.maxY + 4 || y + numberLineHeight < visible.minY - 4 { continue }

            let label = String(line + 1) as NSString
            let size = label.size(withAttributes: attributes)
            let point = NSPoint(x: maxX - size.width, y: y + ascentDelta + 1)
            label.draw(at: point, withAttributes: attributes)
        }
    }

    private func droppedFileURLs(from info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
        ]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !droppedFileURLs(from: sender).isEmpty { return .copy }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !droppedFileURLs(from: sender).isEmpty { return .copy }
        return super.draggingUpdated(sender)
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general

        let urlOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: urlOptions) as? [URL] {
            let images = urls.filter { ImageDropHandler.isImage($0) }
            if !images.isEmpty {
                onDropImages?(images, selectedRange().location)
                return
            }
        }

        let hasPlainText = !(pasteboard.string(forType: .string) ?? "").isEmpty
        if !hasPlainText, let pngData = Self.pastedImagePNGData(from: pasteboard),
           let url = ImageDropHandler.writePastedImage(pngData: pngData) {
            onDropImages?([url], selectedRange().location)
            return
        }

        super.paste(sender)
    }

    private static func pastedImagePNGData(from pasteboard: NSPasteboard) -> Data? {
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            return png
        }
        if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        return nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFileURLs(from: sender)
        if !urls.isEmpty {
            let images = urls.filter { ImageDropHandler.isImage($0) }
            let others = urls.filter { !ImageDropHandler.isImage($0) }
            if !images.isEmpty {
                let point = convert(sender.draggingLocation, from: nil)
                let index = characterIndexForInsertion(at: point)
                onDropImages?(images, index)
            }
            if !others.isEmpty {
                onDropFiles?(others)
            }
            return true
        }
        return super.performDragOperation(sender)
    }
}

import AppKit
import SwiftUI

extension NSPasteboard.PasteboardType {
    static let mymdTab = NSPasteboard.PasteboardType("com.korenskoy.mymdapp.tab")
}

struct TabDragPayload: Codable {
    let docID: String
    let sessionID: String
}

enum TabDragPayloadCoder {
    static func encode(docID: UUID, sessionID: UUID) -> Data {
        let payload = TabDragPayload(docID: docID.uuidString, sessionID: sessionID.uuidString)
        return (try? JSONEncoder().encode(payload)) ?? Data()
    }

    static func decode(_ data: Data) -> (docID: UUID, sessionID: UUID)? {
        guard let payload = try? JSONDecoder().decode(TabDragPayload.self, from: data),
              let docID = UUID(uuidString: payload.docID),
              let sessionID = UUID(uuidString: payload.sessionID)
        else { return nil }
        return (docID, sessionID)
    }
}

enum TabDragImage {
    static func make(title: String) -> NSImage {
        let font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let textSize = (title as NSString).size(withAttributes: attributes)
        let width = min(210, max(112, ceil(textSize.width) + 32))
        let size = NSSize(width: width, height: 32)

        return NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
            NSColor.windowBackgroundColor.withAlphaComponent(0.96).setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
            path.stroke()
            let drawRect = NSRect(x: 14, y: (rect.height - textSize.height) / 2, width: rect.width - 28, height: textSize.height)
            (title as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
            return true
        }
    }
}

/// Transparent overlay for a tab's title area. A click selects the tab; dragging starts
/// an AppKit dragging session whose tab payload can be dropped on another window's tab
/// bar or outside all windows to detach the tab into a new window.
final class TabDragView: NSView, NSDraggingSource {
    var payloadData = Data()
    var makeDragImage: (() -> NSImage?)?
    var onTap: (() -> Void)?
    var onDropData: ((Data) -> Void)?
    var onDragEndedWithoutDestination: ((NSPoint) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var isDragging = false
    private var suppressNextClick = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.mymdTab])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.mymdTab])
    }

    override var acceptsFirstResponder: Bool { false }
    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
        isDragging = false
        suppressNextClick = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let start = mouseDownPoint else { return }
        let current = event.locationInWindow
        guard hypot(current.x - start.x, current.y - start.y) >= 4 else { return }
        isDragging = true
        suppressNextClick = true
        guard !payloadData.isEmpty else { return }

        let item = NSPasteboardItem()
        item.setData(payloadData, forType: .mymdTab)
        let draggingItem = NSDraggingItem(pasteboardWriter: item)
        let image = makeDragImage?() ?? NSImage(size: NSSize(width: 120, height: 30))
        let local = convert(event.locationInWindow, from: nil)
        let size = image.size
        let frame = NSRect(x: local.x - 18, y: local.y - size.height / 2, width: size.width, height: size.height)
        draggingItem.setDraggingFrame(frame, contents: image)
        let session = beginDraggingSession(with: [draggingItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    override func mouseUp(with event: NSEvent) {
        let wasDragging = isDragging
        let wasSuppressed = suppressNextClick
        isDragging = false
        mouseDownPoint = nil
        suppressNextClick = false
        if !wasDragging, !wasSuppressed {
            onTap?()
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        mouseDownPoint = nil
        if operation.isEmpty {
            onDragEndedWithoutDestination?(screenPoint)
        }
    }

    // MARK: - Drop destination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.data(forType: .mymdTab) != nil ? .move : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.data(forType: .mymdTab) != nil ? .move : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let data = sender.draggingPasteboard.data(forType: .mymdTab) else { return false }
        onDropData?(data)
        return true
    }
}

struct TabDragOverlay: NSViewRepresentable {
    let payload: Data
    let makeDragImage: () -> NSImage?
    let onTap: () -> Void
    let onDropData: (Data) -> Void
    let onDragEnded: (NSPoint) -> Void

    func makeNSView(context: Context) -> TabDragView {
        TabDragView()
    }

    func updateNSView(_ nsView: TabDragView, context: Context) {
        nsView.payloadData = payload
        nsView.makeDragImage = makeDragImage
        nsView.onTap = onTap
        nsView.onDropData = onDropData
        nsView.onDragEndedWithoutDestination = onDragEnded
    }
}

/// Background view registered as a drop destination for tabs dragged onto a window's
/// toolbar area.
struct TabBarDropTarget: NSViewRepresentable {
    final class DropView: NSView {
        var onDropData: ((Data) -> Void)?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            registerForDraggedTypes([.mymdTab])
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            sender.draggingPasteboard.data(forType: .mymdTab) != nil ? .move : []
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            sender.draggingPasteboard.data(forType: .mymdTab) != nil ? .move : []
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard let data = sender.draggingPasteboard.data(forType: .mymdTab) else { return false }
            onDropData?(data)
            return true
        }
    }

    let onDrop: (Data) -> Void

    func makeNSView(context: Context) -> DropView {
        let view = DropView()
        view.onDropData = onDrop
        return view
    }

    func updateNSView(_ nsView: DropView, context: Context) {
        nsView.onDropData = onDrop
        nsView.registerForDraggedTypes([.mymdTab])
    }
}

import AppKit
import SwiftUI

struct MarkdownEditorView: NSViewRepresentable {
    let document: MarkdownDocument

    func makeNSView(context: Context) -> NSScrollView {
        document.flushNativeWysiwyg()
        return document.editorController.scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        document.flushNativeWysiwyg()
    }
}

import AppKit
import SwiftUI
import WebKit

struct PreviewWebView: NSViewRepresentable {
    let document: MarkdownDocument

    func makeNSView(context: Context) -> WKWebView {
        let controller = document.previewController
        controller.renderNow()
        return controller.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

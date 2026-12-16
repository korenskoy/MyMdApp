import AppKit
import Foundation
import SwiftUI
import WebKit

/// Hosts the Vditor (Lute) based instant-rendering editor used by the WYSIWYG mode.
/// The source `NSTextView` remains the document's storage: WYSIWYG edits are pushed
/// into it as Markdown text, and external reloads are pushed back into the web view.
final class WysiwygController: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private static let messageNames = ["pageReady", "editorReady", "wysiwygChange", "wysiwygError", "openLink", "openLocalFile"]

    weak var document: MarkdownDocument?
    let webView: WKWebView

    private let schemeHandler = LocalFileSchemeHandler()
    private var userContentController: WKUserContentController?
    private var isPageReady = false
    private var isEditorReady = false
    private var pendingSync = false
    private var observers: [NSObjectProtocol] = []

    init(document: MarkdownDocument) {
        self.document = document

        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: "mymd-file")
        let controller = WKUserContentController()
        configuration.userContentController = controller

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 600), configuration: configuration)
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.underPageBackgroundColor = ThemeManager.shared.palette.background
        self.webView = webView
        userContentController = controller

        super.init()

        webView.navigationDelegate = self
        let proxy = WeakScriptMessageHandler(target: self)
        for name in Self.messageNames {
            controller.add(proxy, name: name)
        }

        observeNotifications()
        loadPage()
    }

    deinit {
        teardown()
    }

    func teardown() {
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        if let userContentController {
            for name in Self.messageNames {
                userContentController.removeScriptMessageHandler(forName: name)
            }
        }
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    private func loadPage() {
        let bundle = Bundle.main
        var webDir = bundle.url(forResource: "web", withExtension: nil)
        if webDir == nil {
            webDir = bundle.resourceURL?.appendingPathComponent("web")
        }
        guard let webDir, let indexURL = Optional(webDir.appendingPathComponent("wysiwyg.html")),
              FileManager.default.fileExists(atPath: indexURL.path)
        else {
            webView.loadHTMLString("<html><body style='font-family:-apple-system;padding:24px'>WYSIWYG resources are missing.</body></html>", baseURL: nil)
            return
        }
        webView.loadFileURL(indexURL, allowingReadAccessTo: webDir)
    }

    private func observeNotifications() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .settingsDidChange, object: nil, queue: .main) { [weak self] notification in
            guard let self else { return }
            let key = notification.userInfo?["key"] as? String
            if ["theme", "preview", "editor", "language"].contains(key ?? "") {
                self.applyTheme()
            }
        })
        observers.append(center.addObserver(forName: .themeDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.applyTheme()
        })
    }

    // MARK: - Bridge

    private func evaluate(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func applyTheme() {
        guard isPageReady else { return }
        webView.underPageBackgroundColor = ThemeManager.shared.palette.background
        guard let json = WebBridge.jsonString(WebBridge.themePayload()) else { return }
        evaluate("window.mymdApplyTheme(\(json))")
    }

    /// Pushes the current document Markdown into the web editor (used when the
    /// WYSIWYG view appears or after switching modes).
    func syncFromDocument() {
        guard let document else { return }
        guard isPageReady else {
            pendingSync = true
            return
        }
        let baseDir = document.fileURL?.deletingLastPathComponent().path ?? ""
        var payload: [String: Any] = [
            "value": document.currentText,
            "baseDir": baseDir,
        ]
        if !isEditorReady {
            payload["theme"] = WebBridge.themePayload()
        }
        guard let json = WebBridge.jsonString(payload) else { return }
        if isEditorReady {
            evaluate("window.mymdSetValue(\(json))")
        } else {
            evaluate("window.mymdInit(\(json))")
        }
    }

    /// Called after the document text was replaced from disk or reverted.
    func applyExternalText(_ text: String) {
        guard isPageReady, isEditorReady else { return }
        let baseDir = document?.fileURL?.deletingLastPathComponent().path ?? ""
        guard let json = WebBridge.jsonString(["value": text, "baseDir": baseDir]) else { return }
        evaluate("window.mymdSetValue(\(json))")
    }

    /// Applies a formatting toolbar / menu command inside the web editor.
    func apply(_ command: FormatCommand) {
        guard isPageReady, isEditorReady else { return }
        let kind: String
        var arg = ""
        switch command {
        case .bold: kind = "bold"
        case .italic: kind = "italic"
        case .strikethrough: kind = "strikethrough"
        case .inlineCode: kind = "inlineCode"
        case .heading(let level):
            kind = "heading"
            arg = String(level)
        case .bulletList: kind = "bulletList"
        case .numberedList: kind = "numberedList"
        case .taskList: kind = "taskList"
        case .quote: kind = "quote"
        case .link: kind = "link"
        case .image: kind = "image"
        case .codeBlock: kind = "codeBlock"
        case .table: kind = "table"
        case .horizontalRule: kind = "horizontalRule"
        }
        evaluate("window.mymdFormat(\(WebBridge.jsString(kind)), \(WebBridge.jsString(arg)))")
    }

    func undo() {
        guard isPageReady, isEditorReady else { return }
        evaluate("window.mymdHistory('undo')")
    }

    func redo() {
        guard isPageReady, isEditorReady else { return }
        evaluate("window.mymdHistory('redo')")
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "pageReady":
            isPageReady = true
            applyTheme()
            if pendingSync || document != nil {
                pendingSync = false
                syncFromDocument()
            }
        case "editorReady":
            isEditorReady = true
        case "wysiwygChange":
            guard let body = message.body as? [String: Any], let markdown = body["markdown"] as? String else { return }
            guard let document else { return }
            guard markdown != document.currentText else { return }
            document.applyWysiwygText(markdown)
        case "wysiwygError":
            // Errors are non-fatal: the source editor still holds the document.
            break
        case "openLink":
            if let string = message.body as? String, let url = URL(string: string) {
                NSWorkspace.shared.open(url)
            }
        case "openLocalFile":
            if let path = message.body as? String {
                let url = URL(fileURLWithPath: path)
                let ext = url.pathExtension.lowercased()
                if ["md", "markdown", "mdx"].contains(ext) {
                    WindowManager.shared.openFiles([url], preferredWindow: document?.session?.windowController)
                } else {
                    NSWorkspace.shared.open(url)
                }
            }
        default:
            break
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if url.isFileURL || scheme == "mymd-file" || scheme == "about" || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow)
            return
        }
        if navigationAction.navigationType == .linkActivated, scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }
}

struct WysiwygView: NSViewRepresentable {
    let document: MarkdownDocument

    func makeNSView(context: Context) -> WKWebView {
        let controller = document.wysiwygController
        controller.syncFromDocument()
        return controller.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

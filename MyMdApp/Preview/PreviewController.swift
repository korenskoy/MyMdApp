import AppKit
import Foundation
import WebKit

final class LocalFileSchemeHandler: NSObject, WKURLSchemeHandler {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tiff", "tif", "ico", "avif", "heic", "pdf"]

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            fail(urlSchemeTask, code: NSURLErrorBadURL)
            return
        }
        let path = url.path
        let fileURL = URL(fileURLWithPath: path)
        guard Self.imageExtensions.contains(fileURL.pathExtension.lowercased()) else {
            fail(urlSchemeTask, code: NSURLErrorFileDoesNotExist)
            return
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            fail(urlSchemeTask, code: NSURLErrorFileDoesNotExist)
            return
        }
        let mime = Self.mimeType(for: fileURL.pathExtension.lowercased())
        let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil)
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask, code: Int) {
        task.didFailWithError(NSError(domain: NSURLErrorDomain, code: code))
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "bmp": return "image/bmp"
        case "tiff", "tif": return "image/tiff"
        case "ico": return "image/x-icon"
        case "avif": return "image/avif"
        case "heic": return "image/heic"
        case "pdf": return "application/pdf"
        default: return "application/octet-stream"
        }
    }
}

final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

enum WebBridge {
    static func jsonString(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              var string = String(data: data, encoding: .utf8)
        else { return nil }
        string = string.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
        string = string.replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return string
    }

    /// Encodes a Swift string as a JavaScript string literal.
    static func jsString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let array = String(data: data, encoding: .utf8),
              array.count >= 2
        else { return "\"\"" }
        return String(array.dropFirst().dropLast())
    }

    static func cssEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\"", with: "")
    }

    /// Palette, fonts and language shared by the preview and WYSIWYG web views.
    static func themePayload() -> [String: Any] {
        let palette = ThemeManager.shared.palette
        let settings = SettingsStore.shared
        let mono: String
        if settings.editorFontName.isEmpty {
            mono = "ui-monospace, 'SF Mono', Menlo, Monaco, monospace"
        } else {
            mono = "'\(cssEscape(settings.editorFontName))', Menlo, Monaco, monospace"
        }
        let primaryFont: String
        if settings.previewFontName.isEmpty {
            primaryFont = "-apple-system, BlinkMacSystemFont, 'Helvetica Neue', sans-serif"
        } else {
            primaryFont = "'\(cssEscape(settings.previewFontName))', -apple-system, BlinkMacSystemFont, sans-serif"
        }
        return [
            "bg": palette.background.hexString,
            "surface": palette.surface.hexString,
            "text": palette.text.hexString,
            "secondary": palette.secondaryText.hexString,
            "accent": palette.accent.hexString,
            "accentSoft": palette.accentSoft.hexString,
            "border": palette.border.hexString,
            "codeBg": palette.codeBackground.hexString,
            "selection": palette.selection.hexString,
            "isDark": palette.isDark,
            "language": L10n.effectiveLanguage == .russian ? "ru" : "en",
            "fontFamily": primaryFont,
            "fontSize": settings.previewFontSize,
            "monoFamily": mono,
            "synKeyword": palette.syntaxKeyword.hexString,
            "synString": palette.syntaxString.hexString,
            "synNumber": palette.syntaxNumber.hexString,
            "synComment": palette.syntaxComment.hexString,
            "synTag": palette.syntaxTag.hexString,
            "synAttr": palette.syntaxAttribute.hexString,
            "synFunction": palette.syntaxFunction.hexString,
            "synMeta": palette.syntaxMeta.hexString,
        ]
    }
}

final class PreviewController: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    weak var document: MarkdownDocument?
    let webView: WKWebView

    private let schemeHandler = LocalFileSchemeHandler()
    private var userContentController: WKUserContentController?
    private var isReady = false
    private var hasRendered = false
    private var pendingRender = false
    private var renderWork: DispatchWorkItem?
    private var suppressPreviewSyncUntil = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var webDirectory: URL?

    init(document: MarkdownDocument) {
        self.document = document

        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: "mymd-file")
        let controller = WKUserContentController()
        configuration.userContentController = controller

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), configuration: configuration)
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.underPageBackgroundColor = ThemeManager.shared.palette.background
        self.webView = webView
        userContentController = controller

        super.init()

        webView.navigationDelegate = self
        let proxy = WeakScriptMessageHandler(target: self)
        controller.add(proxy, name: "ready")
        controller.add(proxy, name: "scrollSync")
        controller.add(proxy, name: "openLink")
        controller.add(proxy, name: "openLocalFile")
        controller.add(proxy, name: "toggleTask")
        controller.add(proxy, name: "copyText")

        observeNotifications()
        loadPage()
    }

    deinit {
        teardown()
    }

    func teardown() {
        renderWork?.cancel()
        renderWork = nil
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        if let userContentController {
            for name in ["ready", "scrollSync", "openLink", "openLocalFile", "toggleTask", "copyText"] {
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
        guard let webDir, let indexURL = Optional(webDir.appendingPathComponent("index.html")),
              FileManager.default.fileExists(atPath: indexURL.path)
        else {
            webView.loadHTMLString("<html><body style='font-family:-apple-system;padding:24px'>Preview resources are missing.</body></html>", baseURL: nil)
            return
        }
        webDirectory = webDir
        webView.loadFileURL(indexURL, allowingReadAccessTo: webDir)
    }

    private func observeNotifications() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .settingsDidChange, object: nil, queue: .main) { [weak self] notification in
            guard let self else { return }
            let key = notification.userInfo?["key"] as? String
            if key == "preview" {
                self.applyTheme()
            } else if key == "markdown" {
                self.renderNow()
            } else if key == "language" {
                self.applyTheme()
                self.renderNow()
            }
        })
        observers.append(center.addObserver(forName: .themeDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.applyTheme()
        })
        observers.append(center.addObserver(forName: .documentDidSave, object: nil, queue: .main) { [weak self] notification in
            guard let self, let saved = notification.object as? MarkdownDocument, saved === self.document else { return }
            self.renderNow()
        })
    }

    // MARK: - Rendering

    func scheduleRender() {
        renderWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.renderNow() }
        renderWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    func renderNow() {
        renderWork?.cancel()
        renderWork = nil
        guard let document else { return }
        guard isReady else {
            pendingRender = true
            return
        }
        pendingRender = false
        hasRendered = true
        let baseDir = document.fileURL?.deletingLastPathComponent().path ?? ""
        let payload: [String: Any] = [
            "markdown": document.currentText,
            "flavor": SettingsStore.shared.markdownFlavor.rawValue,
            "baseDir": baseDir,
        ]
        guard let json = WebBridge.jsonString(payload) else { return }
        evaluate("window.renderMarkdown(\(json))")
    }

    private func applyTheme() {
        let palette = ThemeManager.shared.palette
        webView.underPageBackgroundColor = palette.background
        guard let json = WebBridge.jsonString(WebBridge.themePayload()) else { return }
        evaluate("window.applyTheme(\(json))")
    }

    private func evaluate(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: - Scroll sync

    func scrollPreview(toLine line: Double) {
        guard isReady, webView.window != nil else { return }
        suppressPreviewSyncUntil = Date().addingTimeInterval(0.26)
        let value = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), line)
        evaluate("window.scrollToLine(\(value))")
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "ready":
            isReady = true
            applyTheme()
            if pendingRender || !hasRendered {
                renderNow()
            }
        case "scrollSync":
            guard Date() >= suppressPreviewSyncUntil else { return }
            if let body = message.body as? [String: Any], let line = body["line"] as? Double {
                document?.existingEditorController?.scrollEditor(toLine: line)
            } else if let number = message.body as? NSNumber {
                document?.existingEditorController?.scrollEditor(toLine: number.doubleValue)
            }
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
        case "toggleTask":
            if let body = message.body as? [String: Any], let line = body["line"] as? NSNumber {
                document?.toggleTask(atLine: line.intValue)
            } else if let number = message.body as? NSNumber {
                document?.toggleTask(atLine: number.intValue)
            }
        case "copyText":
            if let text = message.body as? String {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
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

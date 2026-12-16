import AppKit
import Quartz
import WebKit

// MARK: - Palette

private extension NSColor {
    convenience init?(qlHex hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let number = UInt64(value, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((number >> 16) & 0xFF) / 255,
            green: CGFloat((number >> 8) & 0xFF) / 255,
            blue: CGFloat(number & 0xFF) / 255,
            alpha: 1
        )
    }

    var qlHexString: String {
        let color = usingColorSpace(.sRGB) ?? self
        return String(
            format: "#%02X%02X%02X",
            Int(round(color.redComponent * 255)),
            Int(round(color.greenComponent * 255)),
            Int(round(color.blueComponent * 255))
        )
    }

    func qlMixed(with other: NSColor, fraction: CGFloat) -> NSColor {
        let a = usingColorSpace(.sRGB) ?? self
        let b = other.usingColorSpace(.sRGB) ?? other
        let f = max(0, min(1, fraction))
        return NSColor(
            srgbRed: a.redComponent + (b.redComponent - a.redComponent) * f,
            green: a.greenComponent + (b.greenComponent - a.greenComponent) * f,
            blue: a.blueComponent + (b.blueComponent - a.blueComponent) * f,
            alpha: 1
        )
    }
}

// MARK: - Local image scheme

private final class QuickLookSchemeHandler: NSObject, WKURLSchemeHandler {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tiff", "tif", "ico", "avif", "heic", "pdf"]

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            fail(urlSchemeTask, code: NSURLErrorBadURL)
            return
        }
        let fileURL = URL(fileURLWithPath: url.path)
        guard Self.imageExtensions.contains(fileURL.pathExtension.lowercased()),
              let data = try? Data(contentsOf: fileURL)
        else {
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

/// Serves the bundled web preview page and all of its subresources through a custom
/// scheme. Quick Look runs the extension in a strict sandbox where the WebContent
/// process cannot read files from the appex bundle directly.
private final class QuickLookWebSchemeHandler: NSObject, WKURLSchemeHandler {
    private let rootDir: URL

    init(rootDir: URL) {
        self.rootDir = rootDir.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            fail(urlSchemeTask, code: NSURLErrorBadURL)
            return
        }
        var relative = url.path
        while relative.hasPrefix("/") { relative.removeFirst() }
        if relative.isEmpty { relative = "index.html" }
        let decoded = relative.removingPercentEncoding ?? relative
        let fileURL = rootDir.appendingPathComponent(decoded).standardizedFileURL
        guard fileURL.path.hasPrefix(rootDir.path + "/"),
              let data = try? Data(contentsOf: fileURL)
        else {
            fail(urlSchemeTask, code: NSURLErrorFileDoesNotExist)
            return
        }
        let ext = fileURL.pathExtension.lowercased()
        let mime = Self.mimeType(for: ext)
        let encoding: String? = Self.isText(ext) ? "utf-8" : nil
        let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: encoding)
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask, code: Int) {
        task.didFailWithError(NSError(domain: NSURLErrorDomain, code: code))
    }

    private static func isText(_ ext: String) -> Bool {
        switch ext {
        case "html", "htm", "js", "mjs", "css", "json", "svg", "txt", "map": return true
        default: return false
        }
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html"
        case "js", "mjs": return "text/javascript"
        case "css": return "text/css"
        case "json", "map": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "ico": return "image/x-icon"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "wasm": return "application/wasm"
        case "txt": return "text/plain"
        default: return "application/octet-stream"
        }
    }
}

private final class QuickLookWeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Preview controller

final class PreviewViewController: NSViewController, QLPreviewingController, WKScriptMessageHandler, WKNavigationDelegate {
    private var webView: WKWebView!
    private let schemeHandler = QuickLookSchemeHandler()
    private var webSchemeHandler: QuickLookWebSchemeHandler?
    private var webDirectory: URL?
    private var isReady = false
    private var pendingMarkdown: String?
    private var pendingBaseDir = ""

    override func loadView() {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: "mymd-file")
        if let webDir = locateWebDirectory() {
            let handler = QuickLookWebSchemeHandler(rootDir: webDir)
            webSchemeHandler = handler
            webDirectory = webDir
            configuration.setURLSchemeHandler(handler, forURLScheme: "mymd-web")
        }
        let controller = WKUserContentController()
        configuration.userContentController = controller

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.navigationDelegate = self
        webView.underPageBackgroundColor = NSColor(qlHex: "#F8F8F6")
        self.webView = webView

        let proxy = QuickLookWeakScriptHandler(target: self)
        controller.add(proxy, name: "ready")

        view = webView
        loadPreviewPage()
    }

    private func locateWebDirectory() -> URL? {
        if let direct = Bundle.main.url(forResource: "web", withExtension: nil),
           FileManager.default.fileExists(atPath: direct.appendingPathComponent("index.html").path) {
            return direct
        }
        // The extension lives at MyMdApp.app/Contents/PlugIns/<extension>.appex and reuses
        // the preview resources bundled with the host application.
        let hostContents = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let candidate = hostContents.appendingPathComponent("Resources/web", isDirectory: true)
        if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("index.html").path) {
            return candidate
        }
        return nil
    }

    private func loadPreviewPage() {
        guard webDirectory != nil, let url = URL(string: "mymd-web://app/index.html") else {
            webView.loadHTMLString(
                "<html><body style='font-family:-apple-system;padding:24px'>Preview resources are missing.</body></html>",
                baseURL: nil
            )
            return
        }
        webView.load(URLRequest(url: url))
    }

    // MARK: - QLPreviewingController

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            pendingMarkdown = Self.decode(data)
            pendingBaseDir = url.deletingLastPathComponent().path
            if isReady { renderPending() }
            handler(nil)
        } catch {
            handler(error)
        }
    }

    private static func decode(_ data: Data) -> String {
        let body: Data
        if data.count >= 3, data[data.startIndex] == 0xEF, data[data.startIndex + 1] == 0xBB, data[data.startIndex + 2] == 0xBF {
            body = data.dropFirst(3)
        } else {
            body = data
        }
        return String(data: body, encoding: .utf8) ?? String(decoding: body, as: UTF8.self)
    }

    private func renderPending() {
        guard isReady, let markdown = pendingMarkdown else { return }
        let theme = themePayload()
        guard let themeJSON = Self.jsonString(theme),
              let payloadJSON = Self.jsonString([
                  "markdown": markdown,
                  "flavor": "gfm",
                  "baseDir": pendingBaseDir,
              ])
        else { return }
        webView.evaluateJavaScript("window.applyTheme(\(themeJSON)); window.renderMarkdown(\(payloadJSON));", completionHandler: nil)
    }

    // MARK: - Theme

    private func themePayload() -> [String: Any] {
        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let background = NSColor(qlHex: isDark ? "#1E2127" : "#F8F8F6")!
        let text = NSColor(qlHex: isDark ? "#D7DAE0" : "#24292F")!
        let accent = NSColor(qlHex: isDark ? "#6CB6FF" : "#2563EB")!
        let darkBackground = isDark
        let surface = background.qlMixed(with: text, fraction: darkBackground ? 0.055 : 0.035)
        let border = background.qlMixed(with: text, fraction: darkBackground ? 0.16 : 0.13)
        let secondary = background.qlMixed(with: text, fraction: darkBackground ? 0.56 : 0.58)
        let codeBackground = background.qlMixed(with: text, fraction: darkBackground ? 0.075 : 0.045)
        let selection = background.qlMixed(with: accent, fraction: darkBackground ? 0.34 : 0.22)
        let accentSoft = background.qlMixed(with: accent, fraction: darkBackground ? 0.20 : 0.14)

        let syntax: [String]
        if darkBackground {
            syntax = ["#C792EA", "#C3E88D", "#F78C6C", "#7A8494", "#F07178", "#FFCB6B", "#82AAFF", "#89DDFF"]
        } else {
            syntax = ["#A626A4", "#50A14F", "#986801", "#9CA0A8", "#E45649", "#986801", "#4078F2", "#0184BC"]
        }
        let language = Locale.preferredLanguages.first?.lowercased().hasPrefix("ru") == true ? "ru" : "en"

        return [
            "bg": background.qlHexString,
            "surface": surface.qlHexString,
            "text": text.qlHexString,
            "secondary": secondary.qlHexString,
            "accent": accent.qlHexString,
            "accentSoft": accentSoft.qlHexString,
            "border": border.qlHexString,
            "codeBg": codeBackground.qlHexString,
            "selection": selection.qlHexString,
            "isDark": isDark,
            "language": language,
            "fontFamily": "-apple-system, BlinkMacSystemFont, 'Helvetica Neue', sans-serif",
            "fontSize": 15,
            "monoFamily": "ui-monospace, 'SF Mono', Menlo, Monaco, monospace",
            "synKeyword": syntax[0],
            "synString": syntax[1],
            "synNumber": syntax[2],
            "synComment": syntax[3],
            "synTag": syntax[4],
            "synAttr": syntax[5],
            "synFunction": syntax[6],
            "synMeta": syntax[7],
        ]
    }

    private static func jsonString(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              var string = String(data: data, encoding: .utf8)
        else { return nil }
        string = string.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
        string = string.replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return string
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "ready" {
            isReady = true
            renderPending()
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if url.isFileURL || scheme == "mymd-file" || scheme == "mymd-web" || scheme == "about" || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow)
            return
        }
        if navigationAction.navigationType == .linkActivated, scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }
}

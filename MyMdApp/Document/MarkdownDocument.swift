import AppKit
import Combine
import Foundation

enum LineEnding {
    case lf
    case crlf
}

enum ExternalChangeState: Equatable {
    case none
    case changed
    case deleted
}

final class MarkdownDocument: ObservableObject, Identifiable {
    let id = UUID()

    @Published private(set) var fileURL: URL?
    @Published private(set) var isDirty = false
    @Published var externalState: ExternalChangeState = .none

    weak var session: WindowSession?

    private(set) var lineEnding: LineEnding = .lf
    private var hasBOM = false
    private var storedText = ""
    private var baselineSignature: FileSignature?
    private var pendingExternalSignature: FileSignature?
    private var fileWatcher: FileWatcher?

    private var _editorController: EditorController?
    private var _previewController: PreviewController?
    private var _nativeWysiwygModel: NativeWysiwygModel?

    var displayName: String {
        fileURL?.lastPathComponent ?? L10n.t("untitled")
    }

    var editorController: EditorController {
        if let existing = _editorController { return existing }
        let controller = EditorController(document: self)
        _editorController = controller
        return controller
    }

    var existingEditorController: EditorController? { _editorController }

    var previewController: PreviewController {
        if let existing = _previewController { return existing }
        let controller = PreviewController(document: self)
        _previewController = controller
        return controller
    }

    var existingPreviewController: PreviewController? { _previewController }

    var nativeWysiwygModel: NativeWysiwygModel {
        if let existing = _nativeWysiwygModel { return existing }
        let model = NativeWysiwygModel(document: self)
        _nativeWysiwygModel = model
        return model
    }

    var existingNativeWysiwygModel: NativeWysiwygModel? { _nativeWysiwygModel }

    /// Text held by the source editor (or the last known text when no editor exists yet).
    var sourceText: String {
        _editorController?.currentText ?? storedText
    }

    var currentText: String {
        if let model = _nativeWysiwygModel, model.isActive {
            return model.text
        }
        return sourceText
    }

    init(url: URL, recordRecent: Bool = true) throws {
        let data = try Data(contentsOf: url)
        let decoded = Self.decode(data)
        storedText = Self.normalized(decoded.text)
        lineEnding = Self.detectLineEnding(decoded.text)
        hasBOM = decoded.hasBOM
        fileURL = url
        baselineSignature = FileSignature(url: url)
        startWatcher()
        if recordRecent { RecentFilesStore.shared.add(url) }
    }

    init(untitled: Bool = true) {
        storedText = ""
        lineEnding = .lf
        fileURL = nil
    }

    deinit {
        fileWatcher?.stop()
        _previewController?.teardown()
    }

    private static func decode(_ data: Data) -> (text: String, hasBOM: Bool) {
        if data.count >= 3, data[data.startIndex] == 0xEF, data[data.startIndex + 1] == 0xBB, data[data.startIndex + 2] == 0xBF {
            let body = data.dropFirst(3)
            return (String(data: Data(body), encoding: .utf8) ?? String(decoding: body, as: UTF8.self), true)
        }
        return (String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self), false)
    }

    private static func detectLineEnding(_ text: String) -> LineEnding {
        var crlf = 0
        var lf = 0
        let chars = Array(text.utf16)
        var index = 0
        while index < chars.count {
            if chars[index] == 13, index + 1 < chars.count, chars[index + 1] == 10 {
                crlf += 1
                index += 2
                continue
            }
            if chars[index] == 10 { lf += 1 }
            index += 1
        }
        return crlf > lf ? .crlf : .lf
    }

    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private func startWatcher() {
        guard let url = fileURL else { return }
        fileWatcher?.stop()
        let watcher = FileWatcher(url: url)
        watcher.onChange = { [weak self] in self?.checkExternalChange() }
        fileWatcher = watcher
        watcher.start()
    }

    // MARK: - Editing state

    func editorDidChangeText() {
        if !isDirty {
            isDirty = true
            session?.documentStateDidChange()
        }
        existingPreviewController?.scheduleRender()
    }

    /// Toggles a task list checkbox on a zero-based source line (used by clickable
    /// checkboxes in the preview).
    func toggleTask(atLine line: Int) {
        editorController.toggleTask(atLine: line)
    }

    /// Called by the native WYSIWYG editor as soon as the user changes the text.
    func nativeWysiwygDidChange() {
        if !isDirty {
            isDirty = true
            session?.documentStateDidChange()
        }
    }

    /// Pushes the native WYSIWYG text into the source editor without marking the
    /// document dirty (the WYSIWYG editor already did that).
    func applyWysiwygTextToSource(_ text: String) {
        if let editor = _editorController {
            editor.replaceTextFromWYSIWYG(text)
        } else {
            storedText = text
        }
    }

    /// Flushes pending WYSIWYG edits before switching back to the source editor.
    func flushNativeWysiwyg() {
        _nativeWysiwygModel?.flushNow()
    }

    // MARK: - Saving

    @discardableResult
    func save() -> Bool {
        guard let url = fileURL else { return saveAs() }
        return write(to: url, isSaveAs: false)
    }

    @discardableResult
    func saveAs() -> Bool {
        let panel = NSSavePanel()
        panel.title = L10n.t("dialog.saveAsTitle")
        panel.nameFieldStringValue = fileURL?.lastPathComponent ?? "Untitled.md"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        guard panel.runModal() == .OK, var url = panel.url else { return false }
        if url.pathExtension.isEmpty { url = url.appendingPathExtension("md") }
        return write(to: url, isSaveAs: true)
    }

    @discardableResult
    private func write(to url: URL, isSaveAs: Bool) -> Bool {
        let text = currentText
        _nativeWysiwygModel?.flushNow()
        let output = lineEnding == .crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
        var data = Data()
        if hasBOM { data.append(contentsOf: [0xEF, 0xBB, 0xBF]) }
        data.append(output.data(using: .utf8) ?? Data())

        do {
            try data.write(to: url, options: .atomic)
        } catch {
            Alerts.showError(title: L10n.t("dialog.errorTitle"), message: L10n.t("dialog.couldNotSave", url.lastPathComponent) + "\n" + error.localizedDescription)
            return false
        }

        let previousURL = fileURL
        fileURL = url
        if _editorController == nil { storedText = text }
        baselineSignature = FileSignature(url: url)
        pendingExternalSignature = nil
        externalState = .none
        if isDirty { isDirty = false }
        RecentFilesStore.shared.add(url)

        if previousURL != url {
            startWatcher()
        } else {
            fileWatcher?.restart()
        }

        session?.tabDidChange()
        NotificationCenter.default.post(name: .documentDidSave, object: self)
        return true
    }

    // MARK: - External changes

    func checkExternalChange() {
        guard let url = fileURL else { return }
        let current = FileSignature(url: url)
        if current == baselineSignature { return }

        guard let current else {
            if externalState != .deleted {
                externalState = .deleted
                session?.documentStateDidChange()
            }
            return
        }

        if isDirty {
            pendingExternalSignature = current
            if externalState != .changed {
                externalState = .changed
                session?.documentStateDidChange()
            }
        } else {
            applyDiskContents(signature: current)
        }
    }

    func reloadFromDisk() {
        guard let url = fileURL, let current = FileSignature(url: url) else {
            externalState = .deleted
            session?.documentStateDidChange()
            return
        }
        applyDiskContents(signature: current)
    }

    func keepLocalChanges() {
        if let pending = pendingExternalSignature {
            baselineSignature = pending
        }
        pendingExternalSignature = nil
        externalState = .none
        session?.documentStateDidChange()
    }

    private func applyDiskContents(signature: FileSignature) {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else {
            externalState = .deleted
            session?.documentStateDidChange()
            return
        }

        let decoded = Self.decode(data)
        let text = Self.normalized(decoded.text)
        lineEnding = Self.detectLineEnding(decoded.text)
        hasBOM = decoded.hasBOM
        storedText = text
        baselineSignature = signature
        pendingExternalSignature = nil
        externalState = .none
        if isDirty { isDirty = false }

        _editorController?.replaceTextFromDisk(text)
        _nativeWysiwygModel?.applyExternalText(text)
        _previewController?.renderNow()
        session?.documentStateDidChange()
    }

    func revertToSaved() {
        guard fileURL != nil else { return }
        reloadFromDisk()
    }
}

extension Notification.Name {
    static let documentDidSave = Notification.Name("MyMdApp.documentDidSave")
}

import AppKit
import Foundation

enum Alerts {
    static func showError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

final class WindowManager {
    static let shared = WindowManager()

    private(set) var windows: [MainWindowController] = []
    private var pendingURLs: [URL] = []
    private var isStarted = false
    var isTerminating = false
    private var sessionSaveWork: DispatchWorkItem?

    var activeController: MainWindowController? {
        if let key = NSApp.keyWindow?.windowController as? MainWindowController {
            return key
        }
        return windows.last(where: { $0.window?.isVisible == true }) ?? windows.last
    }

    var activeSession: WindowSession? {
        activeController?.session
    }

    var activeDocument: MarkdownDocument? {
        activeSession?.activeDocument
    }

    var activeEditor: EditorController? {
        activeDocument?.existingEditorController
    }

    // MARK: - Launch & session

    func handleOpenFromSystem(_ urls: [URL]) {
        if !isStarted {
            pendingURLs.append(contentsOf: urls)
        } else {
            openFiles(urls, preferredWindow: activeController, newWindowIfNone: true)
        }
    }

    func start() {
        isStarted = true
        RecentFilesStore.shared.pruneMissing()
        restoreSession()

        let toOpen = pendingURLs
        pendingURLs.removeAll()
        if !toOpen.isEmpty {
            openFiles(toOpen, preferredWindow: activeController, newWindowIfNone: true, recordRecent: true)
        }
        if windows.isEmpty {
            showStartWindow()
        } else if let active = activeController, active.window?.isKeyWindow != true {
            active.window?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func restoreSession() {
        guard let snapshot = SessionStore.shared.load() else { return }
        var active: MainWindowController?

        for (index, windowSnapshot) in snapshot.windows.enumerated() {
            var docs: [MarkdownDocument] = []
            for path in windowSnapshot.files {
                guard FileManager.default.fileExists(atPath: path) else { continue }
                if let doc = try? MarkdownDocument(url: URL(fileURLWithPath: path), recordRecent: false) {
                    docs.append(doc)
                }
            }
            guard !docs.isEmpty else { continue }

            let session = WindowSession(tabs: docs)
            if let selectedFile = windowSnapshot.selectedFile,
               let match = docs.first(where: { $0.fileURL?.path == selectedFile }) {
                session.selectedTabID = match.id
            } else {
                session.selectedTabID = docs.last?.id
            }

            let controller = MainWindowController(session: session)
            if let frameString = windowSnapshot.frame, !frameString.isEmpty {
                let frame = NSRectFromString(frameString)
                if frame.width >= 500, frame.height >= 350 {
                    let screen = NSScreen.screens.first { $0.visibleFrame.intersects(frame) } ?? NSScreen.main
                    if let visible = screen?.visibleFrame {
                        var fitted = frame
                        fitted.size.width = min(fitted.width, visible.width)
                        fitted.size.height = min(fitted.height, visible.height)
                        fitted.origin.x = max(visible.minX, min(fitted.origin.x, visible.maxX - fitted.width))
                        fitted.origin.y = max(visible.minY, min(fitted.origin.y, visible.maxY - fitted.height))
                        controller.window?.setFrame(fitted, display: false)
                    }
                }
            }
            windows.append(controller)
            controller.showWindow(nil)
            if index == snapshot.activeIndex { active = controller }
        }

        if active == nil, let last = windows.last { active = last }
        active?.window?.makeKeyAndOrderFront(nil)
    }

    func saveSessionNow() {
        sessionSaveWork?.cancel()
        sessionSaveWork = nil

        var windowSnapshots: [WindowSnapshot] = []
        let keyController = NSApp.keyWindow?.windowController as? MainWindowController
        var activeIndex: Int?

        for controller in windows {
            let session = controller.session
            let savedDocs = session.tabs.filter { $0.fileURL != nil }
            let files = savedDocs.compactMap { $0.fileURL?.path }
            guard !files.isEmpty else { continue }
            let selected = session.activeDocument?.fileURL?.path
            let frame = controller.window.map { NSStringFromRect($0.frame) }
            windowSnapshots.append(WindowSnapshot(files: files, selectedFile: selected, frame: frame))
            if controller === keyController {
                activeIndex = windowSnapshots.count - 1
            }
        }
        if activeIndex == nil, !windowSnapshots.isEmpty {
            activeIndex = windowSnapshots.count - 1
        }
        SessionStore.shared.save(SessionSnapshot(windows: windowSnapshots, activeIndex: activeIndex))
    }

    func scheduleSessionSave() {
        sessionSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveSessionNow() }
        sessionSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    // MARK: - Windows

    @discardableResult
    func createWindow(session: WindowSession) -> MainWindowController {
        let controller = MainWindowController(session: session)
        windows.append(controller)
        if let source = activeController?.window, source !== controller.window {
            let sourceFrame = source.frame
            let visible = (source.screen ?? NSScreen.main)?.visibleFrame ?? sourceFrame
            var origin = NSPoint(x: sourceFrame.minX + 26, y: sourceFrame.minY - 26)
            if origin.x + sourceFrame.width > visible.maxX || origin.y < visible.minY {
                origin = NSPoint(x: visible.minX + 48, y: visible.maxY - sourceFrame.height - 48)
            }
            controller.window?.setFrameOrigin(origin)
        } else {
            controller.window?.center()
        }
        controller.showWindow(nil)
        return controller
    }

    @discardableResult
    func showStartWindow() -> MainWindowController {
        let controller = createWindow(session: WindowSession())
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return controller
    }

    func newWindow() {
        if let active = activeController, active.session.tabs.isEmpty, active.window?.isVisible == true {
            active.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = createWindow(session: WindowSession())
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func newDocument(in session: WindowSession? = nil) {
        let targetSession: WindowSession
        let targetController: MainWindowController
        if let session, let controller = session.windowController {
            targetSession = session
            targetController = controller
        } else if let active = activeController {
            targetSession = active.session
            targetController = active
        } else {
            targetController = showStartWindow()
            targetSession = targetController.session
        }
        let doc = MarkdownDocument(untitled: true)
        targetSession.add(doc)
        targetController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak targetController] in
            if let editor = targetController?.session.activeDocument?.existingEditorController {
                targetController?.window?.makeFirstResponder(editor.textView)
            }
        }
    }

    func windowDidClose(_ controller: MainWindowController) {
        windows.removeAll { $0 === controller }
        if !isTerminating {
            saveSessionNow()
        }
    }

    // MARK: - Opening files

    func findOpenDocument(url: URL) -> MarkdownDocument? {
        let target = url.standardizedFileURL.path
        for controller in windows {
            if let match = controller.session.tabs.first(where: { $0.fileURL?.standardizedFileURL.path == target }) {
                return match
            }
        }
        return nil
    }

    func openFiles(_ urls: [URL], preferredWindow: MainWindowController? = nil, newWindowIfNone: Bool = true, recordRecent: Bool = true) {
        let fileURLs = urls.filter { $0.isFileURL }
        guard !fileURLs.isEmpty else { return }

        var toOpen: [URL] = []
        var focusedExisting = false
        for url in fileURLs {
            let standardized = url.standardizedFileURL
            if let existing = findOpenDocument(url: standardized) {
                existing.session?.select(existing)
                existing.session?.windowController?.window?.makeKeyAndOrderFront(nil)
                focusedExisting = true
                continue
            }
            if !toOpen.contains(where: { $0.path == standardized.path }) {
                toOpen.append(standardized)
            }
        }

        guard !toOpen.isEmpty else {
            if focusedExisting { NSApp.activate(ignoringOtherApps: true) }
            return
        }

        let target: MainWindowController
        if let preferred = preferredWindow {
            target = preferred
        } else if let active = activeController {
            target = active
        } else if newWindowIfNone {
            target = createWindow(session: WindowSession())
        } else {
            return
        }

        var openedCount = 0
        for url in toOpen {
            do {
                let doc = try MarkdownDocument(url: url, recordRecent: recordRecent)
                target.session.add(doc)
                openedCount += 1
            } catch {
                Alerts.showError(title: L10n.t("dialog.errorTitle"), message: L10n.t("dialog.couldNotOpen", url.lastPathComponent) + "\n" + error.localizedDescription)
            }
        }

        if openedCount > 0 {
            target.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            saveSessionNow()
        }
    }

    func openFilePanel() {
        let panel = NSOpenPanel()
        panel.title = L10n.t("menu.open")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        openFiles(panel.urls, preferredWindow: activeController, newWindowIfNone: true)
    }

    // MARK: - Closing

    @discardableResult
    func confirmCloseDocuments(_ documents: [MarkdownDocument], window: NSWindow?) -> Bool {
        for doc in documents where doc.isDirty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t("dialog.saveTitle")
            alert.informativeText = L10n.t("dialog.saveMessage", doc.displayName)
            alert.addButton(withTitle: L10n.t("dialog.save"))
            alert.addButton(withTitle: L10n.t("dialog.cancel"))
            alert.addButton(withTitle: L10n.t("dialog.dontSave"))
            let response = alert.runModal()
            switch response {
            case .alertFirstButtonReturn:
                if !doc.save() { return false }
            case .alertSecondButtonReturn:
                return false
            default:
                break
            }
        }
        return true
    }

    func closeTab(_ doc: MarkdownDocument, in session: WindowSession) {
        if doc.isDirty, !confirmCloseDocuments([doc], window: session.windowController?.window) {
            return
        }
        doc.existingPreviewController?.teardown()
        doc.existingWysiwygController?.teardown()
        session.remove(doc)
        if session.tabs.isEmpty {
            RecentFilesStore.shared.pruneMissing()
        }
    }

    // MARK: - Tab dragging

    private func controller(forSessionID id: UUID) -> MainWindowController? {
        windows.first { $0.session.id == id }
    }

    /// Moves a tab to another window (dropped on its tab bar).
    func moveTab(docID: UUID, fromSessionID: UUID, to target: WindowSession) {
        guard let sourceController = controller(forSessionID: fromSessionID) else { return }
        let source = sourceController.session
        guard source !== target, let doc = source.tabs.first(where: { $0.id == docID }) else { return }

        source.remove(doc)
        target.add(doc)
        target.windowController?.window?.makeKeyAndOrderFront(nil)
        if source.tabs.isEmpty {
            sourceController.window?.close()
        }
        saveSessionNow()
    }

    /// Detaches a tab into a brand new window positioned where the drag ended.
    func handleTabDragEnded(docID: UUID, sessionID: UUID, at screenPoint: NSPoint) {
        guard !isTerminating, let sourceController = controller(forSessionID: sessionID) else { return }
        let source = sourceController.session
        guard let doc = source.tabs.first(where: { $0.id == docID }) else { return }

        let sourceFrame = sourceController.window?.frame
        source.remove(doc)
        let newSession = WindowSession(tabs: [doc])
        let controller = createWindow(session: newSession)

        if let sourceFrame, let window = controller.window {
            let size = sourceFrame.size
            let screen = NSScreen.screens.first { $0.frame.contains(screenPoint) } ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            var origin = NSPoint(x: screenPoint.x - 150, y: screenPoint.y - size.height + 36)
            origin.x = max(visible.minX, min(origin.x, visible.maxX - size.width))
            origin.y = max(visible.minY, min(origin.y, visible.maxY - size.height))
            window.setFrame(NSRect(origin: origin, size: size), display: true)
        }

        controller.window?.makeKeyAndOrderFront(nil)
        if source.tabs.isEmpty {
            sourceController.window?.close()
        }
        NSApp.activate(ignoringOtherApps: true)
        saveSessionNow()
    }

    func closeActiveTab() {
        guard let session = activeSession else { return }
        if let doc = session.activeDocument {
            closeTab(doc, in: session)
        } else if let controller = session.windowController {
            controller.window?.performClose(nil)
        }
    }

    func closeActiveWindow() {
        activeController?.window?.performClose(nil)
    }

    func applicationShouldTerminate() -> NSApplication.TerminateReply {
        let allDirty = windows.flatMap { $0.session.dirtyDocuments }
        if !confirmCloseDocuments(allDirty, window: NSApp.keyWindow) {
            return .terminateCancel
        }
        isTerminating = true
        return .terminateNow
    }

    // MARK: - Menu actions

    func saveActiveDocument() {
        guard let doc = activeDocument else { return }
        _ = doc.save()
    }

    func saveActiveDocumentAs() {
        guard let doc = activeDocument else { return }
        _ = doc.saveAs()
    }

    func revertActiveDocument() {
        guard let doc = activeDocument else { return }
        if doc.isDirty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.t("menu.revert")
            alert.informativeText = doc.displayName
            alert.addButton(withTitle: L10n.t("menu.revert"))
            alert.addButton(withTitle: L10n.t("dialog.cancel"))
            if alert.runModal() != .alertFirstButtonReturn { return }
        }
        doc.revertToSaved()
    }

    func performUndo() {
        if SettingsStore.shared.viewMode == .wysiwyg {
            activeDocument?.existingWysiwygController?.undo()
            return
        }
        if let responder = NSApp.keyWindow?.firstResponder as? NSResponder,
           responder.tryToPerform(NSSelectorFromString("undo:"), with: nil) {
            return
        }
        activeEditor?.textView.undoManager?.undo()
    }

    func performRedo() {
        if SettingsStore.shared.viewMode == .wysiwyg {
            activeDocument?.existingWysiwygController?.redo()
            return
        }
        if let responder = NSApp.keyWindow?.firstResponder as? NSResponder,
           responder.tryToPerform(NSSelectorFromString("redo:"), with: nil) {
            return
        }
        activeEditor?.textView.undoManager?.redo()
    }

    func performFormat(_ command: FormatCommand) {
        if SettingsStore.shared.viewMode == .wysiwyg {
            activeDocument?.existingWysiwygController?.apply(command)
            return
        }
        activeEditor?.apply(command)
    }

    func setViewMode(_ mode: ViewMode) {
        SettingsStore.shared.viewMode = mode
    }

    func toggleWordWrap() {
        SettingsStore.shared.wrapLines.toggle()
    }

    func toggleLineNumbers() {
        SettingsStore.shared.showLineNumbers.toggle()
    }
}

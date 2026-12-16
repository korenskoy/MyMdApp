import AppKit
import SwiftUI

final class MainWindowController: NSWindowController, NSWindowDelegate {
    let session: WindowSession
    private var observers: [NSObjectProtocol] = []

    init(session: WindowSession) {
        self.session = session

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "MyMdApp"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = ThemeManager.shared.palette.background
        window.minSize = NSSize(width: 780, height: 460)
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenPrimary]

        super.init(window: window)

        session.windowController = self
        window.delegate = self

        let root = WindowRootView(session: session)
            .environmentObject(SettingsStore.shared)
            .environmentObject(ThemeManager.shared)
        let hosting = NSHostingController(rootView: root)
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 1120, height: 760))

        updateWindowTitle()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .languageDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.updateWindowTitle()
        })
        observers.append(center.addObserver(forName: .themeDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.window?.backgroundColor = ThemeManager.shared.palette.background
        })
    }

    deinit {
        for token in observers { NotificationCenter.default.removeObserver(token) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateWindowTitle() {
        if let doc = session.activeDocument {
            window?.title = doc.displayName + (doc.isDirty ? " •" : "")
        } else {
            window?.title = "MyMdApp"
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        updateWindowTitle()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard SettingsStore.shared.autosaveOnBlur else { return }
        for doc in session.tabs where doc.isDirty && doc.fileURL != nil {
            _ = doc.save()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if WindowManager.shared.isTerminating { return true }
        return WindowManager.shared.confirmCloseDocuments(session.dirtyDocuments, window: window)
    }

    func windowWillClose(_ notification: Notification) {
        WindowManager.shared.windowDidClose(self)
    }
}

import Combine
import Foundation

final class WindowSession: ObservableObject {
    let id = UUID()
    weak var windowController: MainWindowController?

    @Published var tabs: [MarkdownDocument] = []
    @Published var selectedTabID: UUID?
    @Published var splitRatio: Double

    var activeDocument: MarkdownDocument? {
        if let selectedTabID, let match = tabs.first(where: { $0.id == selectedTabID }) {
            return match
        }
        return tabs.first
    }

    var dirtyDocuments: [MarkdownDocument] {
        tabs.filter { $0.isDirty }
    }

    init(tabs: [MarkdownDocument] = []) {
        let savedRatio = UserDefaults.standard.object(forKey: "splitRatio") as? Double ?? 0.5
        splitRatio = min(0.85, max(0.15, savedRatio))
        self.tabs = tabs
        for tab in tabs { tab.session = self }
        selectedTabID = tabs.last?.id
    }

    func setSplitRatio(_ value: Double) {
        let clamped = min(0.85, max(0.15, value))
        if abs(clamped - splitRatio) > 0.0005 {
            splitRatio = clamped
            UserDefaults.standard.set(clamped, forKey: "splitRatio")
        }
    }

    func select(_ document: MarkdownDocument) {
        guard tabs.contains(where: { $0.id == document.id }) else { return }
        if selectedTabID != document.id {
            selectedTabID = document.id
            windowController?.updateWindowTitle()
            scheduleSessionSave()
        }
    }

    func add(_ document: MarkdownDocument, select: Bool = true) {
        document.session = self
        tabs.append(document)
        if select {
            selectedTabID = document.id
        }
        windowController?.updateWindowTitle()
        scheduleSessionSave()
    }

    func remove(_ document: MarkdownDocument) {
        guard let index = tabs.firstIndex(where: { $0.id == document.id }) else { return }
        tabs.remove(at: index)
        document.session = nil
        if selectedTabID == document.id {
            if tabs.isEmpty {
                selectedTabID = nil
            } else {
                selectedTabID = tabs[min(index, tabs.count - 1)].id
            }
        }
        windowController?.updateWindowTitle()
        scheduleSessionSave()
    }

    func tabDidChange() {
        windowController?.updateWindowTitle()
        scheduleSessionSave()
    }

    func documentStateDidChange() {
        windowController?.updateWindowTitle()
        scheduleSessionSave()
    }

    private func scheduleSessionSave() {
        WindowManager.shared.scheduleSessionSave()
    }
}

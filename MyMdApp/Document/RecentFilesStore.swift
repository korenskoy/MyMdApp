import Foundation
import Combine

struct RecentFile: Codable, Identifiable, Equatable {
    let path: String
    let date: Date

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
    var directory: String { url.deletingLastPathComponent().path }
}

final class RecentFilesStore: ObservableObject {
    static let shared = RecentFilesStore()
    private let key = "recentFiles"
    private let maxCount = 12

    @Published private(set) var items: [RecentFile] = []

    private init() {
        load()
    }

    func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        var updated = items.filter { $0.path != path }
        updated.insert(RecentFile(path: path, date: Date()), at: 0)
        if updated.count > maxCount { updated = Array(updated.prefix(maxCount)) }
        items = updated
        save()
    }

    func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        let updated = items.filter { $0.path != path }
        if updated.count != items.count {
            items = updated
            save()
        }
    }

    func clear() {
        items = []
        save()
    }

    func pruneMissing() {
        let existing = items.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.count != items.count {
            items = existing
            save()
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([RecentFile].self, from: data)
        else { return }
        items = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

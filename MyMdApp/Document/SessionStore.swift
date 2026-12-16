import Foundation

struct WindowSnapshot: Codable {
    var files: [String]
    var selectedFile: String?
    var frame: String?
}

struct SessionSnapshot: Codable {
    var windows: [WindowSnapshot]
    var activeIndex: Int?
}

final class SessionStore {
    static let shared = SessionStore()
    private let key = "sessionSnapshot"

    private init() {}

    func load() -> SessionSnapshot? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(SessionSnapshot.self, from: data)
    }

    func save(_ snapshot: SessionSnapshot) {
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

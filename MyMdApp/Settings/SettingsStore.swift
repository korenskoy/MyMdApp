import AppKit
import Combine
import Foundation

extension Notification.Name {
    static let settingsDidChange = Notification.Name("MyMdApp.settingsDidChange")
    static let themeDidChange = Notification.Name("MyMdApp.themeDidChange")
    static let languageDidChange = Notification.Name("MyMdApp.languageDidChange")
}

enum ThemeMode: String, CaseIterable, Codable {
    case light
    case dark
    case system
}

enum MarkdownFlavor: String, CaseIterable, Codable {
    case gfm
    case commonmark
    case extra
}

enum ViewMode: String, CaseIterable, Codable {
    case source
    case split
    case wysiwyg
}

final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private let defaults = UserDefaults.standard

    @Published var language: AppLanguage {
        didSet { persist(language.rawValue, "language"); notify("language") }
    }
    @Published var themeMode: ThemeMode {
        didSet { persist(themeMode.rawValue, "themeMode"); notify("theme") }
    }
    @Published var customTextHex: String {
        didSet { persist(customTextHex, "customTextHex"); notify("theme") }
    }
    @Published var customBackgroundHex: String {
        didSet { persist(customBackgroundHex, "customBackgroundHex"); notify("theme") }
    }
    @Published var customAccentHex: String {
        didSet { persist(customAccentHex, "customAccentHex"); notify("theme") }
    }
    @Published var editorFontName: String {
        didSet { persist(editorFontName, "editorFontName"); notify("editor") }
    }
    @Published var editorFontSize: Double {
        didSet { persist(editorFontSize, "editorFontSize"); notify("editor") }
    }
    @Published var previewFontName: String {
        didSet { persist(previewFontName, "previewFontName"); notify("preview") }
    }
    @Published var previewFontSize: Double {
        didSet { persist(previewFontSize, "previewFontSize"); notify("preview") }
    }
    @Published var showLineNumbers: Bool {
        didSet { persist(showLineNumbers, "showLineNumbers"); notify("editor") }
    }
    @Published var wrapLines: Bool {
        didSet { persist(wrapLines, "wrapLines"); notify("editor") }
    }
    @Published var autosaveOnBlur: Bool {
        didSet { persist(autosaveOnBlur, "autosaveOnBlur"); notify("general") }
    }
    @Published var markdownFlavor: MarkdownFlavor {
        didSet { persist(markdownFlavor.rawValue, "markdownFlavor"); notify("markdown") }
    }
    @Published var viewMode: ViewMode {
        didSet { persist(viewMode.rawValue, "viewMode"); notify("view") }
    }

    private init() {
        let d = UserDefaults.standard
        language = AppLanguage(rawValue: d.string(forKey: "language") ?? "") ?? .system
        themeMode = ThemeMode(rawValue: d.string(forKey: "themeMode") ?? "") ?? .system
        customTextHex = d.string(forKey: "customTextHex") ?? ""
        customBackgroundHex = d.string(forKey: "customBackgroundHex") ?? ""
        customAccentHex = d.string(forKey: "customAccentHex") ?? ""
        editorFontName = d.string(forKey: "editorFontName") ?? ""
        editorFontSize = d.object(forKey: "editorFontSize") as? Double ?? 14
        previewFontName = d.string(forKey: "previewFontName") ?? ""
        previewFontSize = d.object(forKey: "previewFontSize") as? Double ?? 15
        showLineNumbers = d.object(forKey: "showLineNumbers") as? Bool ?? true
        wrapLines = d.object(forKey: "wrapLines") as? Bool ?? true
        autosaveOnBlur = d.object(forKey: "autosaveOnBlur") as? Bool ?? false
        markdownFlavor = MarkdownFlavor(rawValue: d.string(forKey: "markdownFlavor") ?? "") ?? .gfm
        viewMode = ViewMode(rawValue: d.string(forKey: "viewMode") ?? "") ?? .split
    }

    private func persist(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }

    private func notify(_ key: String) {
        NotificationCenter.default.post(name: .settingsDidChange, object: self, userInfo: ["key": key])
        if key == "language" {
            NotificationCenter.default.post(name: .languageDidChange, object: self)
        }
    }

    func resetColors() {
        customTextHex = ""
        customBackgroundHex = ""
        customAccentHex = ""
    }

    static var editorFontFamilies: [String] {
        let families = NSFontManager.shared.availableFontFamilies
        let keywords = ["Mono", "Menlo", "Monaco", "Courier", "Andale", "PT Mono"]
        return families.filter { family in keywords.contains { family.localizedCaseInsensitiveContains($0) } }.sorted()
    }

    static var previewFontFamilies: [String] {
        let available = Set(NSFontManager.shared.availableFontFamilies)
        let candidates = ["Helvetica Neue", "Helvetica", "Avenir Next", "Avenir", "Georgia", "Palatino", "Times New Roman", "Optima", "Charter"]
        return candidates.filter { available.contains($0) }
    }
}

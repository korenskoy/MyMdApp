import Combine
import Foundation

/// Registers the bundled Quick Look extension and toggles it on or off through
/// `pluginkit`. The preference is stored in UserDefaults and applied on launch.
final class QuickLookManager: ObservableObject {
    static let shared = QuickLookManager()

    static let extensionBundleID = "com.korenskoy.mymdapp.quicklook"
    static let extensionPoint = "com.apple.quicklook.preview"
    /// Obsidian's Quick Look extension claims net.daringfireball.markdown too and
    /// otherwise wins the tie, so enabling our extension disables it temporarily.
    static let competitorBundleID = "md.obsidian.quicklook"

    private let defaultsKey = "quickLookEnabled"
    private let disabledCompetitorKey = "quickLookDisabledObsidian"
    private let pluginkitPath = "/usr/bin/pluginkit"

    @Published private(set) var isEnabled: Bool
    @Published private(set) var isAvailable: Bool
    @Published private(set) var lastError: String?

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: defaultsKey) == nil {
            isEnabled = true
        } else {
            isEnabled = defaults.bool(forKey: defaultsKey)
        }
        isAvailable = Self.extensionURL() != nil
    }

    static func extensionURL() -> URL? {
        guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("MyMdAppQuickLook.appex"),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        return url
    }

    var subtitle: String {
        if !isAvailable {
            return L10n.t("settings.general.quickLookUnavailable")
        }
        if let lastError, !lastError.isEmpty {
            return L10n.t("settings.general.quickLookError", lastError)
        }
        return isEnabled
            ? L10n.t("settings.general.quickLookOn")
            : L10n.t("settings.general.quickLookOff")
    }

    /// Applies the stored preference. Called once at launch so a fresh install
    /// registers its bundled Quick Look extension without using Terminal.
    func activateIfNeeded() {
        guard isAvailable else { return }
        apply(isEnabled)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: defaultsKey)
        apply(enabled)
    }

    private func apply(_ enabled: Bool) {
        guard let appex = Self.extensionURL() else { return }
        lastError = nil
        if enabled {
            let query = run(["-m", "-A", "-D", "-v", "-p", Self.extensionPoint, "-i", Self.extensionBundleID])
            if !query.output.contains(appex.path) {
                let registration = run(["-a", appex.path])
                if registration.status != 0 {
                    lastError = Self.describe(registration)
                    return
                }
            }
            let election = run(["-e", "use", "-p", Self.extensionPoint, "-i", Self.extensionBundleID])
            if election.status != 0 {
                lastError = Self.describe(election)
            }
            disableCompetitorIfNeeded()
        } else {
            let election = run(["-e", "ignore", "-p", Self.extensionPoint, "-i", Self.extensionBundleID])
            if election.status != 0 {
                lastError = Self.describe(election)
            }
            restoreCompetitorIfNeeded()
        }
    }

    private func disableCompetitorIfNeeded() {
        guard let state = electionState(for: Self.competitorBundleID), state != "-" else { return }
        let result = run(["-e", "ignore", "-p", Self.extensionPoint, "-i", Self.competitorBundleID])
        if result.status == 0 {
            UserDefaults.standard.set(true, forKey: disabledCompetitorKey)
        }
    }

    private func restoreCompetitorIfNeeded() {
        guard UserDefaults.standard.bool(forKey: disabledCompetitorKey) else { return }
        let result = run(["-e", "default", "-p", Self.extensionPoint, "-i", Self.competitorBundleID])
        if result.status == 0 {
            UserDefaults.standard.removeObject(forKey: disabledCompetitorKey)
        }
    }

    /// Returns "+" (use), "-" (ignore) or nil if the extension is not registered.
    private func electionState(for identifier: String) -> String? {
        let query = run(["-m", "-A", "-D", "-v", "-p", Self.extensionPoint, "-i", identifier])
        guard let line = query.output.split(separator: "\n").first(where: { $0.contains(identifier) }) else {
            return nil
        }
        if line.hasPrefix("+") { return "+" }
        if line.hasPrefix("-") { return "-" }
        return " "
    }

    private static func describe(_ result: (status: Int32, output: String)) -> String {
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if output.isEmpty {
            return "pluginkit exit code \(result.status)"
        }
        return output
    }

    @discardableResult
    private func run(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: pluginkitPath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""
            return (process.terminationStatus, output)
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}

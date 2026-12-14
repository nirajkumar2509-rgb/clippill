import Foundation
import ServiceManagement

/// User preferences, saved in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    @Published var paused: Bool { didSet { save(paused, "paused") } }
    @Published var showPill: Bool { didSet { save(showPill, "showPill") } }
    @Published var autoHidePill: Bool { didSet { save(autoHidePill, "autoHidePill") } }
    @Published var holdToPick: Bool { didSet { save(holdToPick, "holdToPick") } }
    @Published var holdDelay: Double { didSet { save(holdDelay, "holdDelay") } }
    @Published var maxItems: Int { didSet { save(maxItems, "maxItems") } }
    /// ⌥V opens the history. Can be turned off for people who type with that key.
    @Published var historyShortcut: Bool { didSet { save(historyShortcut, "historyShortcut") } }
    /// Off: only the location of copied files is saved, and their contents are never read.
    @Published var keepFileCopies: Bool { didSet { save(keepFileCopies, "keepFileCopies") } }
    /// One app bundle identifier per line. Copies made in these apps are never saved.
    @Published var excludedAppsText: String { didSet { save(excludedAppsText, "excludedApps") } }
    @Published var hasSeenOnboarding: Bool { didSet { save(hasSeenOnboarding, "hasSeenOnboarding") } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "paused": false,
            "showPill": true,
            "autoHidePill": false,
            "holdToPick": true,
            "historyShortcut": true,
            "keepFileCopies": false,
            "holdDelay": 0.25,
            "maxItems": 500,
            "excludedApps": Self.passwordApps.map(\.id).joined(separator: "\n"),
            "hasSeenOnboarding": false,
        ])
        _paused = Published(initialValue: defaults.bool(forKey: "paused"))
        _showPill = Published(initialValue: defaults.bool(forKey: "showPill"))
        _autoHidePill = Published(initialValue: defaults.bool(forKey: "autoHidePill"))
        _holdToPick = Published(initialValue: defaults.bool(forKey: "holdToPick"))
        _holdDelay = Published(initialValue: defaults.double(forKey: "holdDelay"))
        _historyShortcut = Published(initialValue: defaults.bool(forKey: "historyShortcut"))
        _keepFileCopies = Published(initialValue: defaults.bool(forKey: "keepFileCopies"))
        _maxItems = Published(initialValue: min(max(defaults.integer(forKey: "maxItems"), Self.itemLimits[0]), Self.itemLimits.last!))
        // People who edited the list before more password apps were added get those once.
        var excluded = defaults.string(forKey: "excludedApps") ?? ""
        if defaults.integer(forKey: "excludedAppsVersion") < 2 {
            let current = Set(excluded.components(separatedBy: .newlines))
            let missing = Self.passwordApps.filter { $0.addedLater && !current.contains($0.id) }.map(\.id)
            if !missing.isEmpty {
                excluded = ([excluded] + missing).joined(separator: "\n")
                defaults.set(excluded, forKey: "excludedApps")
            }
            defaults.set(2, forKey: "excludedAppsVersion")
        }
        _excludedAppsText = Published(initialValue: excluded)
        _hasSeenOnboarding = Published(initialValue: defaults.bool(forKey: "hasSeenOnboarding"))
    }

    /// What the history limit can be set to.
    nonisolated static let itemLimits = [50, 100, 200, 500, 1000, 2000]

    /// The limits to choose from, plus the current one if it was set to something else.
    nonisolated static func itemLimits(including current: Int) -> [Int] {
        itemLimits.contains(current) ? itemLimits : (itemLimits + [current]).sorted()
    }

    /// ClipPill's bundle identifier until December 2026.
    nonisolated static let oldBundleID = "app.clippill.ClipPill"
    nonisolated static let bundleID = "com.neerajkumar.ClipPill"

    /// Brings the settings saved under the old identifier over, once, at the first start
    /// under the new one.
    static func moveOldSettings(_ old: [String: Any]?, to defaults: UserDefaults) {
        guard !defaults.bool(forKey: "movedOldSettings") else { return }
        defaults.set(true, forKey: "movedOldSettings")
        let keys = ["paused", "showPill", "autoHidePill", "holdToPick", "holdDelay", "maxItems", "historyShortcut",
                    "excludedApps", "excludedAppsVersion", "hasSeenOnboarding"]
        for key in keys {
            if let value = old?[key] { defaults.set(value, forKey: key) }
        }
    }

    /// Password apps whose copies are never saved. They mostly mark passwords as secret
    /// themselves; this covers the ones that don't.
    static let passwordApps: [(id: String, name: String, addedLater: Bool)] = [
        ("com.apple.keychainaccess", "Keychain Access", false),
        ("com.apple.Passwords", "Passwords", false),
        ("com.1password.1password", "1Password", false),
        ("com.bitwarden.desktop", "Bitwarden", false),
        ("com.agilebits.onepassword7", "1Password 7", true),
        ("com.lastpass.LastPass", "LastPass", true),
        ("com.dashlane.dashlanephonefinal", "Dashlane", true),
        ("org.keepassxc.keepassxc", "KeePassXC", true),
        ("com.markmcguill.strongbox.mac", "Strongbox", true),
        ("com.hicknhacksoftware.MacPass", "MacPass", true),
        ("in.sinew.Enpass-Desktop", "Enpass", true),
        ("com.nordsec.nordpass", "NordPass", true),
        ("me.proton.pass.electron", "Proton Pass", true),
        ("com.keepersecurity.passwordmanager", "Keeper", true),
    ]

    var excludedApps: Set<String> {
        Set(excludedAppsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty })
    }

    /// Only works when running as a real .app bundle (see scripts/build-app.sh).
    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("ClipPill: launch at login change failed: \(error)")
            }
            objectWillChange.send()
        }
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
    }
}

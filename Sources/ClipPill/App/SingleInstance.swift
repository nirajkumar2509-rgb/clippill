import AppKit

/// Two ClipPills at once (one in Downloads, one in Applications) would paste twice and
/// overwrite each other's history. The newer version stays. With the same version, the copy
/// in Applications stays (a forgotten one in Downloads must not push it out at login), and
/// otherwise the one opened last. A copy from before the identifier changed always goes.
@MainActor
enum SingleInstance {
    struct Copy {
        var version: String
        var path: String

        var isInApplications: Bool { path.contains("/Applications/") }
    }

    /// True when this copy, just opened, should quit and leave the running one alone.
    nonisolated static func shouldYield(_ mine: Copy, to running: Copy) -> Bool {
        switch mine.version.compare(running.version, options: .numeric) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return running.isInApplications && !mine.isInApplications
        }
    }

    private static func copy(_ bundle: Bundle) -> Copy {
        let info = bundle.infoDictionary ?? [:]
        let version = [info["CFBundleShortVersionString"], info["CFBundleVersion"]].map { $0 as? String ?? "0" }
        return Copy(version: version.joined(separator: "."), path: bundle.bundlePath)
    }

    /// Quits other running copies. Returns false if this copy should quit instead.
    static func takeOver() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return true } // not a real app, e.g. tests
        let ids = [id] + (id == AppSettings.bundleID ? [AppSettings.oldBundleID] : [])
        let others = {
            ids.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
                .filter { $0.processIdentifier != getpid() && !$0.isTerminated }
        }
        guard !others().isEmpty else { return true }
        let mine = copy(.main)
        for other in others() where other.bundleIdentifier == id {
            if let url = other.bundleURL, let bundle = Bundle(url: url), shouldYield(mine, to: copy(bundle)) { return false }
        }
        others().forEach { $0.terminate() }
        if wait(3, until: { others().isEmpty }) { return true }
        others().forEach { $0.forceTerminate() }
        return wait(2, until: { others().isEmpty })
    }

    /// A copy from before the identifier changed doesn't know about this one, so quit it if
    /// it is opened later (for example by an old login item). Watches the list of running apps,
    /// because macOS doesn't announce launches of menu bar apps.
    static func quitOldCopiesWhenOpened() {
        guard Bundle.main.bundleIdentifier == AppSettings.bundleID else { return }
        oldCopyWatcher = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { _, change in
            for app in change.newValue ?? [] where app.bundleIdentifier == AppSettings.oldBundleID {
                // Asked right at its launch it may not listen yet, so ask again if it's still there.
                app.terminate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    if !app.isTerminated { app.forceTerminate() }
                }
            }
        }
    }

    private static var oldCopyWatcher: NSKeyValueObservation?

    private static func wait(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }
}

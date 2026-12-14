import AppKit
import Testing
@testable import ClipPill

/// Damaged files, odd names, full disks and very large copies.
@Suite final class StorageSafetyTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fm = FileManager.default

    deinit { try? fm.removeItem(at: directory) }

    private func item(_ text: String) -> ClipItem {
        var item = ClipItem(kind: .text, title: text, contentHash: "text:" + text)
        item.text = text
        return item
    }

    private func permissions(_ path: String) -> Int? {
        ((try? fm.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber)?.intValue
    }

    @Test func filesAreReadableByTheUserOnly() throws {
        let store = HistoryStore(directory: directory)
        var big = item("big")
        big.textBlob = "text/a.txt"
        store.add(big, blobs: ["text/a.txt": Data("x".utf8)])
        #expect(permissions(directory.path) == 0o700)
        #expect(permissions(store.blobURL("text").path) == 0o700)
        #expect(permissions(store.blobURL("text/a.txt").path) == 0o600)
        #expect(permissions(directory.appendingPathComponent("history.json").path) == 0o600)
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func editedHistoryCannotDeleteFilesOutsideTheFolder() throws {
        let outside = directory.appendingPathExtension("precious")
        try Data("keep".utf8).write(to: outside)
        defer { try? fm.removeItem(at: outside) }
        let store = HistoryStore(directory: directory)
        store.add(item("good"))
        var bad = item("bad")
        bad.textBlob = "../../\(outside.lastPathComponent)"
        store.add(bad)
        let reopened = HistoryStore(directory: directory)
        #expect(reopened.items.map(\.title) == ["good"])
        reopened.clearUnpinned()
        #expect(fm.fileExists(atPath: outside.path))
    }

    @Test func oneDamagedItemDoesNotLoseTheRest() throws {
        let store = HistoryStore(directory: directory)
        store.add(item("one"))
        store.add(item("two"))
        let index = directory.appendingPathComponent("history.json")
        var list = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [[String: Any]])
        list[0]["kind"] = "from the future"
        try JSONSerialization.data(withJSONObject: list).write(to: index)
        let reopened = HistoryStore(directory: directory)
        #expect(reopened.items.map(\.title) == ["one"])
        let backups = { try self.fm.contentsOfDirectory(atPath: self.directory.path).filter { $0.hasPrefix("history-unreadable-") } }
        #expect(try backups().count == 1)
        reopened.clearUnpinned()
        #expect(try backups().isEmpty) // cleared means gone
    }

    @Test func leftoverContentIsRemovedAtStart() throws {
        let store = HistoryStore(directory: directory)
        var kept = item("kept")
        kept.htmlBlob = "html/kept.html"
        store.add(kept, blobs: ["html/kept.html": Data("k".utf8)])
        try Data("secret".utf8).write(to: store.blobURL("html/orphan.html"))
        _ = HistoryStore(directory: directory)
        #expect(fm.fileExists(atPath: store.blobURL("html/kept.html").path))
        #expect(!fm.fileExists(atPath: store.blobURL("html/orphan.html").path))
    }

    @Test func copyingAgainRepairsMissingContent() throws {
        let store = HistoryStore(directory: directory)
        func big() -> (ClipItem, [String: Data]) {
            var big = ClipItem(kind: .text, title: "big", contentHash: "big")
            let name = "text/\(big.id).txt"
            big.textBlob = name
            return (big, [name: Data("content".utf8)])
        }
        let (first, blobs) = big()
        store.add(first, blobs: blobs)
        store.togglePin(first.id)
        try fm.removeItem(at: store.blobsDir) // for example a clean-up tool
        #expect(store.fullText(of: store.items[0]) == nil)
        let (again, more) = big()
        store.add(again, blobs: more)
        #expect(store.items.count == 1)
        #expect(store.items[0].pinned)
        #expect(store.fullText(of: store.items[0]) == "content")
    }

    @Test func clearingRemovesContentADamagedHistoryLeftBehind() throws {
        var store = HistoryStore(directory: directory)
        var big = item("big")
        big.textBlob = "text/a.txt"
        store.add(big, blobs: ["text/a.txt": Data("secret".utf8)])
        try Data("oops{".utf8).write(to: directory.appendingPathComponent("history.json"))
        store = HistoryStore(directory: directory)
        #expect(fm.fileExists(atPath: store.blobURL("text/a.txt").path)) // kept while it might be rescued
        store.clearUnpinned()
        #expect(!fm.fileExists(atPath: store.blobURL("text/a.txt").path))
    }

    @Test func historyThatCannotBeOpenedIsNotOverwritten() throws {
        HistoryStore(directory: directory).add(item("precious"))
        let index = directory.appendingPathComponent("history.json")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: index.path)
        HistoryStore(directory: directory).add(item("new"))
        let aside = try #require(try fm.contentsOfDirectory(atPath: directory.path).first { $0.hasPrefix("history-unreadable-") })
        let url = directory.appendingPathComponent(aside)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("precious"))
    }

    @Test func totalSizeLimitRemovesTheOldestContent() {
        let store = HistoryStore(directory: directory, maxTotalBytes: 1000)
        for n in 0..<5 {
            var big = item("\(n)")
            big.textBlob = "text/\(n).txt"
            big.byteSize = 300
            store.add(big, blobs: ["text/\(n).txt": Data(count: 300)])
        }
        #expect(store.items.map(\.title) == ["4", "3", "2"])
        #expect((try? fm.contentsOfDirectory(atPath: store.blobURL("text").path))?.count == 3)
        #expect(HistoryStore(directory: directory.appendingPathExtension("x")).maxTotalBytes == 1 << 30)
        try? fm.removeItem(at: directory.appendingPathExtension("x"))
    }

    @Test func nothingIsListedWhenTheDiskRefuses() throws {
        let store = HistoryStore(directory: directory)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: store.blobsDir.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.blobsDir.path) }
        var big = item("big")
        big.textBlob = "text/a.txt"
        #expect(store.add(big, blobs: ["text/a.txt": Data("x".utf8)]) == nil)
        #expect(store.items.isEmpty)
    }
}

@MainActor
@Suite struct CaptureTests {
    private let limit = HistoryStore.maxItemBytes

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func textAtAndOverTheLimit() {
        let atLimit = ClipboardWatcher.prepare(.text(String(repeating: "a", count: limit), rtf: nil, html: nil), source: nil, keepFiles: true)
        #expect(atLimit?.blobs.count == 1)
        #expect(ClipboardWatcher.prepare(.text(String(repeating: "a", count: limit + 1), rtf: nil, html: nil), source: nil, keepFiles: true) == nil)
    }

    @Test func hugeTextIsHandledQuickly() {
        let text = String(repeating: "lorem ipsum ", count: limit / 12)
        let address = "https://a.com/" + String(repeating: "x", count: limit)
        let start = Date()
        #expect(ClipClassifier.preview(text).count == 201)
        #expect(!ClipClassifier.isLink(address))
        #expect(Date().timeIntervalSince(start) < 0.1)
    }

    @Test func filesAtAndOverTheLimit() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fits = folder.appendingPathComponent("fits.bin"), tooBig = folder.appendingPathComponent("big.bin")
        try Data(count: limit).write(to: fits)
        try Data(count: limit + 1).write(to: tooBig)
        #expect(ClipboardWatcher.prepare(.files([fits]), source: nil, keepFiles: true)?.blobs.count == 1)
        let big = try #require(ClipboardWatcher.prepare(.files([tooBig]), source: nil, keepFiles: true))
        #expect(big.blobs.isEmpty)
        #expect(big.item.fileURLs == [tooBig.path])
        #expect(FileManager.default.fileExists(atPath: fits.path)) // originals stay where they are
    }

    @Test func onlyTheLocationIsKeptByDefault() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("note.txt")
        try Data("one".utf8).write(to: file)
        let captured = try #require(ClipboardWatcher.prepare(.files([file]), source: nil, keepFiles: false))
        #expect(captured.blobs.isEmpty)
        #expect(captured.item.fileURLs == [file.path])
        #expect(!captured.item.isUnavailable)
        try FileManager.default.removeItem(at: file)
        #expect(captured.item.isUnavailable)
        // Same location, same item: nothing about the file itself was looked at.
        #expect(ClipboardWatcher.prepare(.files([file]), source: nil, keepFiles: false)?.item.contentHash == captured.item.contentHash)
    }

    @Test func missingFilesAndLotsOfFiles() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let gone = ClipboardWatcher.prepare(.files([folder.appendingPathComponent("gone.txt")]), source: nil, keepFiles: true)
        #expect(gone?.blobs.isEmpty == true)
        let many = (0..<500).map { folder.appendingPathComponent("\($0).txt") }
        for url in many { try Data("x".utf8).write(to: url) }
        let captured = try #require(ClipboardWatcher.prepare(.files(many), source: nil, keepFiles: true))
        #expect(captured.blobs.isEmpty)
        #expect(captured.item.fileURLs?.count == 500)
    }

    @Test func changedFileIsSavedAgain() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("note.txt")
        try Data("one".utf8).write(to: file)
        let first = ClipboardWatcher.prepare(.files([file]), source: nil, keepFiles: true)?.item.contentHash
        #expect(first == ClipboardWatcher.prepare(.files([file]), source: nil, keepFiles: true)?.item.contentHash)
        try Data("longer".utf8).write(to: file)
        #expect(first != ClipboardWatcher.prepare(.files([file]), source: nil, keepFiles: true)?.item.contentHash)
    }

    @Test func brokenImageIsIgnored() {
        #expect(ClipboardWatcher.prepare(.image(Data("not a picture".utf8), isPNG: false), source: nil, keepFiles: true) == nil)
    }
}

@MainActor
@Suite struct SettingsTests {
    private func defaults() throws -> (UserDefaults, String) {
        let name = "ClipPillTests-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func newUsersGetEveryPasswordApp() throws {
        let (defaults, name) = try defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.excludedApps == Set(AppSettings.passwordApps.map(\.id)))
        #expect(!settings.hasSeenOnboarding)
        #expect(!settings.keepFileCopies)
    }

    @Test func everySettingSurvivesARestart() throws {
        let (defaults, name) = try defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.paused = true
        settings.showPill = false
        settings.autoHidePill = true
        settings.holdToPick = false
        settings.holdDelay = 0.45
        settings.maxItems = 50
        settings.historyShortcut = false
        settings.keepFileCopies = true
        settings.excludedAppsText = "com.example.one"
        settings.hasSeenOnboarding = true
        let again = AppSettings(defaults: defaults)
        #expect(again.paused && !again.showPill && again.autoHidePill && !again.holdToPick)
        #expect(again.holdDelay == 0.45 && again.maxItems == 50)
        #expect(!again.historyShortcut && again.keepFileCopies && again.hasSeenOnboarding)
        #expect(again.excludedApps == ["com.example.one"])
    }

    @Test func editedListGetsNewPasswordAppsOnceAndKeepsRemovals() throws {
        let (defaults, name) = try defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("com.example.mine", forKey: "excludedApps") // removed the original four
        let settings = AppSettings(defaults: defaults)
        #expect(settings.excludedApps.contains("com.example.mine"))
        #expect(settings.excludedApps.contains("org.keepassxc.keepassxc"))
        #expect(!settings.excludedApps.contains("com.bitwarden.desktop"))
        settings.excludedAppsText = "com.example.mine"
        #expect(AppSettings(defaults: defaults).excludedApps == ["com.example.mine"])
    }

    @Test func settingsMoveToTheNewIdentifierOnce() throws {
        let (defaults, name) = try defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let old: [String: Any] = ["showPill": false, "maxItems": 100, "holdDelay": 0.4, "hasSeenOnboarding": true,
                                  "excludedApps": "com.example.mine", "excludedAppsVersion": 2, "unrelated": 1]
        AppSettings.moveOldSettings(old, to: defaults)
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.showPill && settings.hasSeenOnboarding)
        #expect(settings.maxItems == 100 && settings.holdDelay == 0.4)
        #expect(settings.excludedApps == ["com.example.mine"])
        #expect(defaults.object(forKey: "unrelated") == nil)
        settings.showPill = true
        AppSettings.moveOldSettings(old, to: defaults)
        #expect(AppSettings(defaults: defaults).showPill)
    }

    @Test func historyLimitGoesDownTo50() throws {
        #expect(AppSettings.itemLimits(including: 100) == [50, 100, 200, 500, 1000, 2000])
        #expect(AppSettings.itemLimits(including: 300) == [50, 100, 200, 300, 500, 1000, 2000]) // set with an older version
        let (defaults, name) = try defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(AppSettings(defaults: defaults).maxItems == 500)
        for (saved, used) in [(50, 50), (100, 100), (3, 50), (9999, 2000)] {
            defaults.set(saved, forKey: "maxItems")
            #expect(AppSettings(defaults: defaults).maxItems == used)
        }
    }

    @Test func loweringTo50TrimsAtTheNextCopyAndKeepsPins() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(directory: directory, maxItems: 100)
        for n in 0..<100 { store.add(ClipItem(kind: .text, title: "\(n)", contentHash: "\(n)")) }
        for item in store.items.suffix(2) { store.togglePin(item.id) } // the two oldest
        store.maxItems = 50
        #expect(store.items.count == 100) // nothing goes until the next copy
        store.add(ClipItem(kind: .text, title: "new", contentHash: "new"))
        #expect(store.items.count == 50)
        #expect(store.items.filter(\.pinned).map(\.title).sorted() == ["0", "1"])
        #expect(store.items.contains { $0.title == "new" })
    }

    @Test func deletedCopyLeavesThePillTooltip() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = AppModel(store: HistoryStore(directory: directory))
        model.latest = model.store.add(ClipItem(kind: .text, title: "private", contentHash: "p"))
        #expect(model.latest != nil)
        model.clearHistory()
        #expect(model.latest == nil)
    }
}

@Suite struct SingleInstanceTests {
    private typealias Copy = SingleInstance.Copy

    @Test func newerVersionOrApplicationsCopyStays() {
        let old = Copy(version: "0.9.0.1", path: "/Applications/ClipPill.app")
        let new = Copy(version: "0.10.0.1", path: "/Users/me/Downloads/ClipPill.app")
        #expect(SingleInstance.shouldYield(old, to: new))
        #expect(!SingleInstance.shouldYield(new, to: old))
        let installed = Copy(version: "1.0.0.1", path: "/Applications/ClipPill.app")
        let stray = Copy(version: "1.0.0.1", path: "/Users/me/Downloads/ClipPill.app")
        #expect(SingleInstance.shouldYield(stray, to: installed))
        #expect(!SingleInstance.shouldYield(installed, to: stray))
        #expect(!SingleInstance.shouldYield(stray, to: stray)) // the one opened last
    }
}

@Suite struct PillPlacementTests {
    private let screen = NSRect(x: 0, y: 0, width: 1728, height: 1117)

    private func y(dock: Bool, atBottom: Bool = true, reserved: CGFloat = 90, on screen: NSRect? = nil) -> CGFloat {
        let screen = screen ?? self.screen
        let visible = NSRect(x: screen.minX, y: screen.minY + reserved, width: screen.width, height: screen.height - reserved)
        return PillPlacement.originY(screen: screen, visible: visible, dockIsShowing: dock, dockIsAtBottom: atBottom, tileSize: 64)
    }

    @Test func sitsAboveTheDockOnlyWhileItShows() {
        let edge = PillPlacement.aboveEdge
        #expect(y(dock: true) == 92)
        #expect(y(dock: false) == edge) // full screen: room is reserved, but no Dock
        #expect(y(dock: false, reserved: 0) == edge) // hidden automatically
        #expect(y(dock: true, reserved: 0) == 92) // hidden automatically, now out
        #expect(y(dock: true, atBottom: false, reserved: 0) == edge) // on the left or right
        #expect(y(dock: false, reserved: 0, on: NSRect(x: 0, y: -900, width: 1440, height: 900)) == -900 + edge)
    }
}

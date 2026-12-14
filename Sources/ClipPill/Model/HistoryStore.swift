import Foundation

/// Keeps the clipboard history on disk, newest first.
/// Index: history.json. Payloads: blobs/ (rtf/, images/, files/<item id>/).
final class HistoryStore {
    static let maxItemBytes = 10 * 1024 * 1024

    private(set) var items: [ClipItem] = []
    var maxItems: Int
    var maxTotalBytes: Int
    let directory: URL
    var onChange: (() -> Void)?

    var blobsDir: URL { directory.appendingPathComponent("blobs", isDirectory: true) }
    private var indexURL: URL { directory.appendingPathComponent("history.json") }

    init(directory: URL = HistoryStore.defaultDirectory(), maxItems: Int = 500, maxTotalBytes: Int = 1 << 30) {
        self.directory = directory
        self.maxItems = maxItems
        self.maxTotalBytes = maxTotalBytes
        try? FileManager.default.createDirectory(at: blobsDir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        // Clipboard history can hold private things: only this user may open the folder.
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        // Keep it out of Time Machine too, so deleted copies don't live on in old backups.
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        load()
    }

    static func defaultDirectory() -> URL {
        // For trying ClipPill out without touching the real history.
        if let path = ProcessInfo.processInfo.environment["CLIPPILL_DATA_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ClipPill", isDirectory: true)
    }

    var totalBytes: Int { items.reduce(0) { $0 + $1.byteSize } }

    func blobURL(_ name: String) -> URL { blobsDir.appendingPathComponent(name) }

    /// The item's full text, whether it is stored inline or in a blob.
    func fullText(of item: ClipItem) -> String? {
        if let text = item.text { return text }
        guard let name = item.textBlob, let data = try? Data(contentsOf: blobURL(name)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves a new copy. If the same content is already saved, that entry moves to the top
    /// instead and is returned. Returns nil when it can't be saved (for example a full disk).
    @discardableResult
    func add(_ item: ClipItem, blobs: [String: Data] = [:]) -> ClipItem? {
        if let index = items.firstIndex(where: { $0.contentHash == item.contentHash }) {
            if !hasAllBlobs(items[index]) {
                // Its saved content went missing: replace it with this fresh copy.
                let pinned = items[index].pinned
                removeBlobs(of: items.remove(at: index))
                var item = item
                item.pinned = pinned
                return add(item, blobs: blobs)
            }
            var existing = items.remove(at: index)
            existing.createdAt = item.createdAt
            existing.sourceApp = item.sourceApp ?? existing.sourceApp
            items.insert(existing, at: 0)
            changed()
            return existing
        }
        for (name, data) in blobs {
            let url = blobURL(name)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try Self.writePrivately(data, to: url)
            } catch {
                // Don't list an item that could never be pasted.
                removeBlobs(of: item)
                return nil
            }
        }
        items.insert(item, at: 0)
        trimToLimits()
        changed()
        return item
    }

    func moveToTop(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), index > 0 else { return }
        var item = items.remove(at: index)
        item.createdAt = Date()
        items.insert(item, at: 0)
        changed()
    }

    func togglePin(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].pinned.toggle()
        changed()
    }

    func delete(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        removeBlobs(of: items.remove(at: index))
        changed()
    }

    /// Removes everything except pinned items, including set-aside unreadable histories.
    func clearUnpinned() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("history-unreadable-") {
            try? FileManager.default.removeItem(at: file)
        }
        for item in items where !item.pinned { removeBlobs(of: item) }
        items.removeAll { !$0.pinned }
        removeOrphanedBlobs() // cleared means gone, also what a damaged history left behind
        changed()
    }

    /// Applies new limits right away, for example after a settings change.
    func applyLimits() {
        trimToLimits()
        changed()
    }

    // MARK: - Private

    /// Drops the oldest unpinned items until both the count and size limits are met.
    /// The newest item is never dropped, even when pinned items alone fill the limit.
    private func trimToLimits() {
        while items.count > maxItems || totalBytes > maxTotalBytes {
            guard let index = items.indices.dropFirst().last(where: { !items[$0].pinned }) else { break }
            removeBlobs(of: items.remove(at: index))
        }
    }

    private func removeBlobs(of item: ClipItem) {
        let fm = FileManager.default
        for name in [item.textBlob, item.rtfBlob, item.htmlBlob, item.imageBlob].compactMap({ $0 }) {
            try? fm.removeItem(at: blobURL(name))
        }
        if item.kind == .file {
            try? fm.removeItem(at: blobURL("files/\(item.id.uuidString)"))
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else {
            // There but unreadable: set it aside, or the next save would overwrite it.
            if FileManager.default.fileExists(atPath: indexURL.path) {
                try? FileManager.default.moveItem(at: indexURL, to: unreadableBackupURL())
            }
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        do {
            let entries = try decoder.decode([Entry].self, from: data)
            items = entries.compactMap(\.item).filter(hasSafeBlobNames)
            if items.count == entries.count {
                removeOrphanedBlobs()
            } else {
                // Keep what is readable, and the original next to it.
                try? FileManager.default.copyItem(at: indexURL, to: unreadableBackupURL())
                NSLog("ClipPill: \(entries.count - items.count) history items could not be read")
            }
        } catch {
            // Keep the unreadable file instead of overwriting it on the next save.
            try? FileManager.default.moveItem(at: indexURL, to: unreadableBackupURL())
            NSLog("ClipPill: history could not be read and was set aside")
            items = []
        }
    }

    /// One damaged item must not cost the whole history.
    private struct Entry: Decodable {
        let item: ClipItem?
        init(from decoder: Decoder) throws { item = try? ClipItem(from: decoder) }
    }

    private func unreadableBackupURL() -> URL {
        directory.appendingPathComponent("history-unreadable-\(Int(Date().timeIntervalSince1970)).json")
    }

    private func hasAllBlobs(_ item: ClipItem) -> Bool {
        ([item.textBlob, item.rtfBlob, item.htmlBlob, item.imageBlob] + (item.fileBlobs ?? []))
            .compactMap { $0 }
            .allSatisfy { FileManager.default.fileExists(atPath: blobURL($0).path) }
    }

    /// Blob files are deleted by name, so a damaged or edited history must never point
    /// outside the blobs folder.
    private func hasSafeBlobNames(_ item: ClipItem) -> Bool {
        let names = [item.textBlob, item.rtfBlob, item.htmlBlob, item.imageBlob].compactMap { $0 }
            + (item.fileBlobs ?? []).compactMap { $0 }
        return names.allSatisfy { name in
            !name.isEmpty && !name.hasPrefix("/")
                && !name.split(separator: "/", omittingEmptySubsequences: false).contains { $0 == ".." || $0 == "." || $0.isEmpty }
        }
    }

    /// Deletes saved content no item refers to, left behind if ClipPill was stopped halfway.
    private func removeOrphanedBlobs() {
        let fm = FileManager.default
        let used = Set(items.flatMap { item in
            [item.textBlob, item.rtfBlob, item.htmlBlob, item.imageBlob].compactMap { $0 }
        })
        let usedFileFolders = Set(items.map(\.id.uuidString))
        for kind in ["text", "rtf", "html", "images"] {
            for name in (try? fm.contentsOfDirectory(atPath: blobURL(kind).path)) ?? [] where !used.contains("\(kind)/\(name)") {
                try? fm.removeItem(at: blobURL("\(kind)/\(name)"))
            }
        }
        for name in (try? fm.contentsOfDirectory(atPath: blobURL("files").path)) ?? [] where !usedFileFolders.contains(name) {
            try? fm.removeItem(at: blobURL("files/\(name)"))
        }
    }

    /// Readable by this user only.
    private static func writePrivately(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(items) else { return }
        try? Self.writePrivately(data, to: indexURL)
    }

    private func changed() {
        save()
        onChange?()
    }
}

import Foundation

enum ClipKind: String, Codable {
    case text, link, image, file
}

/// One saved copy. Large payloads (formatted text, images, copied files) live in
/// blob files next to the history index; `*Blob` fields hold their relative paths.
struct ClipItem: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var kind: ClipKind
    var createdAt: Date = Date()
    var pinned: Bool = false
    /// Short single-line preview shown in lists.
    var title: String
    /// Used to spot duplicates: copying the same thing again moves it to the top.
    var contentHash: String
    var sourceApp: String?
    var byteSize: Int = 0

    /// Inline text for normal-sized copies. Very long text lives in `textBlob` instead,
    /// so the history index stays small and fast to save.
    var text: String?
    var textBlob: String?
    var rtfBlob: String?
    var htmlBlob: String?
    var imageBlob: String?
    /// Original file paths, as copied in Finder.
    var fileURLs: [String]?
    /// Saved copies of those files (nil where only the location is kept).
    var fileBlobs: [String?]?

    /// True when the copied files are gone and there is no saved copy to paste instead.
    /// Asks the disk, so call it in the background for long lists.
    var isUnavailable: Bool {
        guard kind == .file, !(fileBlobs ?? []).contains(where: { $0 != nil }) else { return false }
        return !(fileURLs ?? []).contains { FileManager.default.fileExists(atPath: $0) }
    }
}

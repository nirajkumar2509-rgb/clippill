import CryptoKit
import Foundation

enum ClipClassifier {
    /// True when the whole copied text is a single web, mail or FTP link.
    static func isLink(_ text: String) -> Bool {
        guard text.utf8.count <= 8192 else { return false } // no real link is longer; keeps huge copies fast
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto", "ftp"].contains(scheme)
        else { return false }
        return scheme == "mailto" || url.host != nil
    }

    static func hash(_ parts: [Data]) -> String {
        var hasher = SHA256()
        for part in parts { hasher.update(data: part) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Collapses whitespace and newlines into one short line.
    static func preview(_ text: String, limit: Int = 200) -> String {
        // Only the start matters, however long the text is.
        let start = text.drop(while: \.isWhitespace).prefix(limit * 20)
        let collapsed = start
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.count > limit || start.endIndex < text.endIndex
            ? String(collapsed.prefix(limit)) + "…" : collapsed
    }
}

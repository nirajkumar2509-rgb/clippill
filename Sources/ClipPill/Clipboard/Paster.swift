import AppKit

/// Puts a saved item back on the clipboard and, when allowed, presses ⌘V for the user.
@MainActor
enum Paster {
    /// Tags keystrokes ClipPill sends, so its own ⌘V handling lets them through.
    nonisolated static let syntheticMarker: Int64 = 0x434C_4950

    /// Puts the item on the clipboard. Returns false, and leaves the clipboard as it was,
    /// when nothing of the item can be restored (for example its files were deleted).
    @discardableResult
    static func write(_ item: ClipItem, store: HistoryStore, plainText: Bool = false,
                      to pasteboard: NSPasteboard = .general) -> Bool {
        switch item.kind {
        case .text, .link:
            guard let text = store.fullText(of: item) else { return false }
            pasteboard.clearContents()
            if !plainText {
                if let name = item.rtfBlob, let rtf = try? Data(contentsOf: store.blobURL(name)) {
                    pasteboard.setData(rtf, forType: .rtf)
                }
                if let name = item.htmlBlob, let html = try? Data(contentsOf: store.blobURL(name)) {
                    pasteboard.setData(html, forType: .html)
                }
            }
            pasteboard.setString(text, forType: .string)
        case .image:
            guard let name = item.imageBlob, let png = try? Data(contentsOf: store.blobURL(name)) else { return false }
            pasteboard.clearContents()
            // Offer both PNG and TIFF: apps differ in which one they accept.
            pasteboard.setData(png, forType: .png)
            if let tiff = NSImage(data: png)?.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
        case .file:
            var urls: [URL] = []
            let blobs = item.fileBlobs ?? []
            for (index, path) in (item.fileURLs ?? []).enumerated() {
                if FileManager.default.fileExists(atPath: path) {
                    urls.append(URL(fileURLWithPath: path))
                } else if index < blobs.count, let name = blobs[index],
                          let copy = temporaryCopy(of: store.blobURL(name)) {
                    urls.append(copy)
                }
            }
            guard !urls.isEmpty else { return false }
            pasteboard.clearContents()
            pasteboard.writeObjects(urls as [NSURL])
        }
        pasteboard.addTypes([ClipboardWatcher.internalType], owner: nil)
        pasteboard.setString("1", forType: ClipboardWatcher.internalType)
        store.moveToTop(item.id)
        return true
    }

    /// The original is gone, so paste ClipPill's saved copy. Other apps get a copy of that
    /// copy: moving or editing what they pasted must never change the history.
    private static func temporaryCopy(of url: URL) -> URL? {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ClipPill/\(UUID().uuidString)", isDirectory: true)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: copy)
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.path)
            return copy
        } catch {
            return nil
        }
    }

    /// Writes the item, then pastes it into the app in front.
    /// The short wait lets a closing menu or panel hand focus back to the app first.
    static func paste(_ item: ClipItem, store: HistoryStore, plainText: Bool = false, delay: Duration = .milliseconds(80)) {
        guard write(item, store: store, plainText: plainText) else {
            NSSound.beep()
            return
        }
        guard Permissions.accessibilityGranted else { return }
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            sendPasteKeystroke()
        }
    }

    private nonisolated static let sentLock = NSLock()
    private nonisolated(unsafe) static var lastSent: UInt64 = 0

    /// True for a moment after ClipPill pressed ⌘V itself. Nobody presses it twice that fast.
    nonisolated static var sentPasteJustNow: Bool {
        sentLock.withLock { lastSent != 0 && DispatchTime.now().uptimeNanoseconds - lastSent < 80_000_000 }
    }

    nonisolated static func sendPasteKeystroke() {
        sentLock.withLock { lastSent = DispatchTime.now().uptimeNanoseconds }
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: KeyboardLayout.commandV, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: KeyboardLayout.commandV, keyDown: false)
        for event in [down, up] {
            event?.flags = .maskCommand
            event?.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
        }
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

enum KeyCodes {
    static let escape: CGKeyCode = 53
    static let returnKey: CGKeyCode = 36
    static let upArrow: CGKeyCode = 126
    static let downArrow: CGKeyCode = 125
    /// Number row 1 to 9, mapped to list positions 0 to 8.
    static let numbers: [CGKeyCode: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
}

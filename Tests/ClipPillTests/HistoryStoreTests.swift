// Swift Testing (not XCTest) so `swift test` runs with only the Xcode Command Line Tools installed.
import AppKit
import Testing
@testable import ClipPill

@Suite final class HistoryStoreTests {
    private let directory: URL

    init() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func textItem(_ text: String) -> ClipItem {
        var item = ClipItem(kind: .text, title: text, contentHash: "text:" + text)
        item.text = text
        item.byteSize = text.utf8.count
        return item
    }

    @Test func newestFirst() throws {
        let store = HistoryStore(directory: directory)
        store.add(textItem("one"))
        store.add(textItem("two"))
        #expect(store.items.map(\.title) == ["two", "one"])
    }

    @Test func duplicateMovesToTopInsteadOfAddingAgain() throws {
        let store = HistoryStore(directory: directory)
        store.add(textItem("one"))
        store.add(textItem("two"))
        store.add(textItem("one"))
        #expect(store.items.map(\.title) == ["one", "two"])
    }

    /// A repeat copy returns the item already saved, not the one passed in.
    @Test func repeatCopyReturnsTheSavedItem() throws {
        let store = HistoryStore(directory: directory)
        let first = try #require(store.add(textItem("same")))
        let again = textItem("same")
        let saved = try #require(store.add(again))
        #expect(saved.id == first.id)
        #expect(saved.id != again.id)
        let fresh = textItem("new")
        #expect(store.add(fresh)?.id == fresh.id)
    }

    @Test func itemLimitDropsOldestUnpinned() throws {
        let store = HistoryStore(directory: directory, maxItems: 2)
        let first = try #require(store.add(textItem("one")))
        store.togglePin(first.id)
        store.add(textItem("two"))
        store.add(textItem("three"))
        #expect(Set(store.items.map(\.title)) == ["one", "three"])
    }

    @Test func sizeLimit() throws {
        let store = HistoryStore(directory: directory, maxTotalBytes: 8)
        store.add(textItem("aaaa"))
        store.add(textItem("bbbb"))
        store.add(textItem("cccc"))
        #expect(store.items.map(\.title) == ["cccc", "bbbb"])
    }

    @Test func historySurvivesRestart() throws {
        let store = HistoryStore(directory: directory)
        let item = try #require(store.add(textItem("keep me")))
        store.togglePin(item.id)
        let reopened = HistoryStore(directory: directory)
        #expect(reopened.items.map(\.title) == ["keep me"])
        #expect(reopened.items.first?.pinned == true)
    }

    @Test func clearKeepsPinned() throws {
        let store = HistoryStore(directory: directory)
        let pinned = try #require(store.add(textItem("pinned")))
        store.togglePin(pinned.id)
        store.add(textItem("loose"))
        store.clearUnpinned()
        #expect(store.items.map(\.title) == ["pinned"])
    }

    @Test func blobsAreWrittenAndRemoved() throws {
        let store = HistoryStore(directory: directory)
        var item = ClipItem(kind: .image, title: "Image", contentHash: "image:x")
        item.imageBlob = "images/x.png"
        let saved = try #require(store.add(item, blobs: ["images/x.png": Data([1, 2, 3])]))
        let url = store.blobURL("images/x.png")
        #expect(FileManager.default.fileExists(atPath: url.path))
        store.delete(saved.id)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func historyFolderIsPrivate() throws {
        _ = HistoryStore(directory: directory)
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }

    @Test func newestItemIsKeptWhenPinnedItemsFillTheLimit() throws {
        let store = HistoryStore(directory: directory, maxItems: 2)
        for title in ["a", "b"] {
            let item = try #require(store.add(textItem(title)))
            store.togglePin(item.id)
        }
        store.add(textItem("new"))
        #expect(store.items.first?.title == "new")
    }

    @Test func longTextIsReadFromItsBlob() throws {
        let store = HistoryStore(directory: directory)
        let long = String(repeating: "a", count: 40_000)
        var item = ClipItem(kind: .text, title: "aaa", contentHash: "text:long")
        item.textBlob = "text/long.txt"
        item.byteSize = long.utf8.count
        let saved = try #require(store.add(item, blobs: ["text/long.txt": Data(long.utf8)]))
        #expect(store.fullText(of: saved) == long)
        store.delete(saved.id)
        #expect(!FileManager.default.fileExists(atPath: store.blobURL("text/long.txt").path))
    }

    @Test func unreadableHistoryIsKeptAside() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: directory.appendingPathComponent("history.json"))
        let store = HistoryStore(directory: directory)
        #expect(store.items.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names.contains { $0.hasPrefix("history-unreadable-") })
    }

    @Test func fileItemBlobFolderIsRemoved() throws {
        let store = HistoryStore(directory: directory)
        let id = UUID()
        var item = ClipItem(id: id, kind: .file, title: "a.txt", contentHash: "file:a")
        item.fileURLs = ["/tmp/does-not-exist/a.txt"]
        item.fileBlobs = ["files/\(id.uuidString)/a.txt"]
        store.add(item, blobs: ["files/\(id.uuidString)/a.txt": Data("hi".utf8)])
        store.delete(id)
        #expect(!FileManager.default.fileExists(atPath: store.blobURL("files/\(id.uuidString)").path))
    }
}

@Suite struct ClipClassifierTests {
    @Test func links() throws {
        #expect(ClipClassifier.isLink("https://example.com/page"))
        #expect(ClipClassifier.isLink("  http://example.com  "))
        #expect(ClipClassifier.isLink("mailto:someone@example.com"))
        #expect(!ClipClassifier.isLink("see https://example.com"))
        #expect(!ClipClassifier.isLink("example.com"))
        #expect(!ClipClassifier.isLink("hello"))
    }

    @Test func previewCollapsesWhitespace() throws {
        #expect(ClipClassifier.preview("a\n\n  b\tc") == "a b c")
        #expect(ClipClassifier.preview(String(repeating: "x", count: 10), limit: 4) == "xxxx…")
    }
}

@MainActor
@Suite struct HistoryStateTests {
    private func model(_ titles: [String]) -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = HistoryStore(directory: dir)
        for title in titles.reversed() {
            var item = ClipItem(kind: .text, title: title, contentHash: "text:" + title)
            item.text = title
            store.add(item)
        }
        return AppModel(store: store)
    }

    @Test func deleteSelectsTheNextItem() throws {
        let model = model(["a", "b", "c"])
        let state = HistoryState()
        state.selection = model.items[1].id
        state.deleteSelected(in: model)
        #expect(model.items.map(\.title) == ["a", "c"])
        #expect(state.selection == model.items[1].id)
    }

    @Test func deletingTheLastItemSelectsThePreviousOne() throws {
        let model = model(["a", "b"])
        let state = HistoryState()
        state.selection = model.items[1].id
        state.deleteSelected(in: model)
        #expect(model.items.map(\.title) == ["a"])
        #expect(state.selection == model.items[0].id)
    }

    /// The guide shortens the quick list to its three samples; everywhere else it's nine.
    @Test func quickListFollowsItsLimit() {
        let model = model((1...12).map(String.init))
        #expect(model.quickEntries.compactMap { $0?.title } == (1...9).map(String.init))
        model.quickLimit = 3
        #expect(model.quickEntries.compactMap { $0?.title } == ["1", "2", "3"])
        model.showsCurrentClipboardRow = true
        #expect(model.quickEntries.count == 3 && model.quickEntries[0] == nil)
        model.quickLimit = AppModel.quickListSize
        #expect(model.quickEntries.count == 9 && model.quickEntries[0] == nil)
        model.quickIndex = 8
        model.moveQuick(by: 1)
        #expect(model.quickIndex == 0)
    }

    @Test func pinSelected() throws {
        let model = model(["a", "b"])
        let state = HistoryState()
        state.selection = model.items[1].id
        state.togglePinSelected(in: model)
        #expect(model.items.first { $0.title == "b" }?.pinned == true)
    }
}

@MainActor
@Suite struct WelcomeGuideTests {
    private func item(_ text: String, pinned: Bool = false) -> ClipItem {
        var item = ClipItem(kind: .text, title: text, contentHash: "text:" + text)
        item.text = text
        item.pinned = pinned
        return item
    }

    @Test func asksToMoveOnlyFromTemporaryPlaces() throws {
        #expect(InstallLocation.needsMove("/private/var/folders/x/AppTranslocation/1/d/ClipPill.app"))
        #expect(InstallLocation.needsMove("/Volumes/ClipPill/ClipPill.app"))
        #expect(InstallLocation.needsMove("/Users/me/Downloads/ClipPill.app"))
        #expect(!InstallLocation.needsMove("/Applications/ClipPill.app"))
        #expect(!InstallLocation.needsMove("/Users/me/Applications/ClipPill.app"))
    }

    @Test func cleanUpRemovesOnlyPracticeCopies() throws {
        let copiedEarlier = item(TryItStep.samples[1])
        let practice = item(TryItStep.samples[0])
        let pinned = item(TryItStep.samples[2], pinned: true)
        let other = item("my own text")
        let found = TryItStep.practiceItems(in: [practice, pinned, other, copiedEarlier], before: [copiedEarlier.id])
        #expect(found.map(\.id) == [practice.id])
    }
}

@MainActor
@Suite struct PreviewTests {
    @Test func previewKeepsColoursAndShape() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        let image = try #require(context.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        var item = ClipItem(kind: .image, title: "Image", contentHash: "image:test")
        item.imageBlob = "images/test.png"
        let model = AppModel(store: HistoryStore(directory: directory))
        model.store.add(item, blobs: ["images/test.png": png])

        let surface = try #require(model.previewSurface(for: item))
        #expect(surface.width == surface.height * 2)
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let pixel = surface.baseAddress.advanced(by: surface.bytesPerRow * (surface.height / 2) + 4 * (surface.width / 2))
            .assumingMemoryBound(to: UInt8.self)
        #expect(pixel[0] <= 3) // blue
        #expect(abs(Int(pixel[1]) - 128) <= 3) // green
        #expect(pixel[2] >= 252) // red
        #expect(pixel[3] == 255)
    }
}

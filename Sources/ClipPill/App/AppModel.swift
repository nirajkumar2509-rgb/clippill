import Accelerate
import AppKit
import Combine
import CoreVideo
import ImageIO
import IOSurface

/// Shared state for every window: the history, the copy counter and the quick list selection.
@MainActor
final class AppModel: ObservableObject {
    let store: HistoryStore
    @Published private(set) var items: [ClipItem] = []
    /// Copied files that are gone and can't be pasted; see checkFiles.
    @Published private(set) var unavailable: Set<UUID> = []
    /// Copies since the pill was last closed.
    @Published var sessionCount = 0
    @Published var latest: ClipItem?
    @Published var quickIndex = 0
    /// True while the quick list is open and the clipboard holds something that isn't in
    /// the history. The list then starts with a "Current clipboard" row.
    @Published var showsCurrentClipboardRow = false

    /// Another app keeps ⌥V for itself; shown in Settings.
    @Published var historyShortcutTaken = false

    static let quickListSize = 9
    /// Rows in the quick list, set each time it opens: shorter in the guide's practice box,
    /// so the list stays below the instructions.
    @Published var quickLimit = AppModel.quickListSize
    private let thumbnails = NSCache<NSString, NSImage>()

    /// Looks up which copied files still exist. In the background, because a disconnected
    /// server can take long to answer.
    func checkFiles() {
        let files = items.filter { $0.kind == .file }
        Task { @MainActor [weak self] in
            let gone = await Task.detached(priority: .userInitiated) {
                Set(files.filter(\.isUnavailable).map(\.id))
            }.value
            if let self, self.unavailable != gone { self.unavailable = gone }
        }
    }

    init(store: HistoryStore) {
        self.store = store
        thumbnails.countLimit = 60
        thumbnails.totalCostLimit = 4 * 1024 * 1024
        previews.countLimit = 4
        previews.totalCostLimit = 12 * 1024 * 1024
        items = store.items
        store.onChange = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.items = self.store.items
                // A deleted copy must not live on in the pill's tooltip.
                if let latest = self.latest, !self.items.contains(where: { $0.id == latest.id }) { self.latest = nil }
            }
        }
    }

    /// Rows of the quick list. `nil` stands for "what's on the clipboard now".
    /// Row 0 always pastes the current clipboard untouched.
    var quickEntries: [ClipItem?] {
        if showsCurrentClipboardRow {
            return [nil] + items.prefix(quickLimit - 1).map { Optional($0) }
        }
        return items.prefix(quickLimit).map { Optional($0) }
    }

    func moveQuick(by delta: Int) {
        let count = quickEntries.count
        guard count > 0 else { return }
        quickIndex = ((quickIndex + delta) % count + count) % count
    }

    /// Pinned matches first, then the rest, newest first.
    func search(_ query: String) -> [ClipItem] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let matches = needle.isEmpty ? items : items.filter { item in
            item.title.localizedCaseInsensitiveContains(needle)
                || (item.sourceApp?.localizedCaseInsensitiveContains(needle) ?? false)
                || (item.text?.localizedCaseInsensitiveContains(needle) ?? false)
                || (item.fileURLs?.contains { $0.localizedCaseInsensitiveContains(needle) } ?? false)
        }
        return matches.filter(\.pinned) + matches.filter { !$0.pinned }
    }

    func togglePin(_ item: ClipItem) { store.togglePin(item.id) }
    func delete(_ item: ClipItem) { store.delete(item.id) }
    func clearHistory() { store.clearUnpinned() }

    private let previews = NSCache<NSString, IOSurface>()

    /// The image at a size fit for the preview pane, decoded once and kept until the
    /// history window closes. An IOSurface is shown as it is. An NSImage or CGImage would
    /// be converted for the screen first, and macOS keeps that copy (about 3.5 MB per
    /// preview) in its own cache long after the window is closed.
    func previewSurface(for item: ClipItem) -> IOSurface? {
        guard let name = item.imageBlob else { return nil }
        if let cached = previews.object(forKey: name as NSString) { return cached }
        guard let surface = autoreleasepool(invoking: { decode(name, maxPixels: 1200).flatMap(Self.surface(from:)) }) else { return nil }
        previews.setObject(surface, forKey: name as NSString, cost: surface.allocationSize)
        return surface
    }

    /// Called when the history window closes, so big previews don't stay in memory.
    func releasePreviews() { previews.removeAllObjects() }

    /// A small version for the lists.
    func thumbnail(for item: ClipItem) -> NSImage? {
        guard let name = item.imageBlob else { return nil }
        if let cached = thumbnails.object(forKey: name as NSString) { return cached }
        guard let cgImage = decode(name, maxPixels: 96) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
        thumbnails.setObject(image, forKey: name as NSString, cost: cgImage.bytesPerRow * cgImage.height)
        return image
    }

    /// Decodes a reduced version only, so big screenshots don't sit in memory at full size.
    private func decode(_ blob: String, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let source = CGImageSourceCreateWithURL(store.blobURL(blob) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Copies the image into an IOSurface as sRGB. Reads the pixels directly, because
    /// drawing the image would put it in the same macOS cache.
    private static func surface(from image: CGImage) -> IOSurface? {
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let source = vImage_CGImageFormat(cgImage: image),
              let target = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space,
                                                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo)),
              let converter = try? vImageConverter.make(sourceFormat: source, destinationFormat: target),
              let pixels = image.dataProvider?.data, let bytes = CFDataGetBytePtr(pixels),
              CFDataGetLength(pixels) >= image.bytesPerRow * (image.height - 1) + image.width * image.bitsPerPixel / 8,
              let surface = IOSurface(properties: [.width: image.width, .height: image.height,
                                                   .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])
        else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        let input = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: bytes), height: vImagePixelCount(image.height),
                                  width: vImagePixelCount(image.width), rowBytes: image.bytesPerRow)
        var output = vImage_Buffer(data: surface.baseAddress, height: input.height, width: input.width,
                                   rowBytes: surface.bytesPerRow)
        guard (try? converter.convert(source: input, destination: &output)) != nil else { return nil }
        if let profile = space.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, profile)
        }
        return surface
    }
}

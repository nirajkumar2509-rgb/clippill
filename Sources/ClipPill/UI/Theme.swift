import AppKit
import SwiftUI

extension View {
    /// Liquid Glass on macOS 26 and later; the closest frosted material on older versions.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        #if compiler(>=6.2) // Xcode 26 and later know Liquid Glass
        if #available(macOS 26.0, *) {
            if let tint {
                self.glassEffect(.regular.tint(tint), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        } else {
            frostedSurface(in: shape)
        }
        #else
        frostedSurface(in: shape)
        #endif
    }

    private func frostedSurface<S: Shape>(in shape: S) -> some View {
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(Color.white.opacity(0.2), lineWidth: 0.5))
    }
}

/// A soft shadow around a floating panel that follows its rounded corners. Only the part
/// outside the shape is drawn, so nothing darkens the glass itself.
struct PanelShadow<S: Shape>: View {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            shape.fill(Color.black)
                .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14), radius: 14, y: 6)
            shape.fill(Color.black).blendMode(.destinationOut)
        }
        .compositingGroup()
        .allowsHitTesting(false)
    }
}

/// A small key cap, used for keyboard hints such as ↩ or ⌘P.
struct Keycap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

/// Key caps followed by what they do, e.g. [⌘][P] Pin.
struct KeyHint: View {
    let keys: [String]
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { Keycap(label: $0) }
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.leading, 2)
        }
    }
}

/// A small "?" button that shows keyboard shortcuts in a popover, so they aren't on
/// screen all the time.
struct ShortcutHelpButton: View {
    let shortcuts: [(keys: [String], text: String)]
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Keyboard shortcuts")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Keyboard shortcuts")
                    .font(.system(size: 12, weight: .semibold))
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { _, shortcut in
                    KeyHint(keys: shortcut.keys, text: shortcut.text)
                }
            }
            .padding(14)
        }
    }
}

/// Names and icons of the apps things were copied from, and icons of copied files. Cached.
@MainActor
enum Icons {
    private static var apps: [String: (name: String, icon: NSImage)] = [:]
    private static var missingApps: Set<String> = []
    private static let files: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 100
        return cache
    }()

    static func app(_ bundleID: String?) -> (name: String, icon: NSImage)? {
        guard let bundleID, !missingApps.contains(bundleID) else { return nil }
        if let hit = apps[bundleID] { return hit }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missingApps.insert(bundleID)
            return nil
        }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        let info = (name: name, icon: NSWorkspace.shared.icon(forFile: url.path))
        apps[bundleID] = info
        return info
    }

    static func file(_ path: String) -> NSImage? {
        if let hit = files.object(forKey: path as NSString) { return hit }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        files.setObject(icon, forKey: path as NSString)
        return icon
    }
}

extension ClipKind {
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .image: return "photo"
        case .file: return "doc"
        }
    }


    var label: String {
        switch self {
        case .text: return "Text"
        case .link: return "Link"
        case .image: return "Image"
        case .file: return "File"
        }
    }
}

extension ClipItem {
    /// For links, the site name ("github.com"); otherwise nil.
    var linkHost: String? {
        guard kind == .link, let text, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

enum RelativeTime {
    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    static func string(for date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "just now" }
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

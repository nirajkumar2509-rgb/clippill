import AppKit
import IOSurface
import SwiftUI

/// A panel that can take typing without bringing ClipPill to the front,
/// so pasting still goes to the app you were in.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The full history (⌥V, menu bar, or click the pill): search, pins and paste.
@MainActor
final class HistoryWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var panel: KeyPanel?
    private var keyMonitor: Any?
    private var state = HistoryState()
    static let contentSize = NSSize(width: 720, height: 500)
    /// Room around the glass for its shadow; the window is this much bigger on every side.
    static let shadowMargin: CGFloat = 28
    var onPaste: (ClipItem, Bool) -> Void = { _, _ in }

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        if let panel, panel.isVisible {
            close()
            return
        }
        state = HistoryState()
        let margin = Self.shadowMargin
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.contentSize.width + 2 * margin,
                                                 height: Self.contentSize.height + 2 * margin),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // macOS's own shadow comes out square behind Liquid Glass, with a dark line past the
        // rounded corners. HistoryView draws a soft one that follows them instead.
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: HistoryView(
            model: model,
            state: state,
            onPaste: { [weak self] item, plain in self?.pick(item, plainText: plain) },
            onClose: { [weak self] in self?.close() }
        ))

        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.midX - Self.contentSize.width / 2 - margin,
                                         y: visible.midY - Self.contentSize.height / 2 + 60 - margin))
        }
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        installKeyMonitor()
    }

    func close() {
        removeKeyMonitor()
        let panel = self.panel
        self.panel = nil
        panel?.orderOut(nil)
        model.releasePreviews()
    }

    private func pick(_ item: ClipItem, plainText: Bool) {
        close()
        onPaste(item, plainText)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    /// ⌘⌫ / ⌘⌦ delete and ⌘P pins the selected item. Caught here because the search
    /// field's text editor would otherwise use ⌘⌫ to delete the search text first.
    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let character = event.charactersIgnoringModifiers?.lowercased()
            let commandOnly = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
            let windowNumber = event.windowNumber
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard commandOnly, let self, let panel = self.panel, panel.windowNumber == windowNumber else { return false }
                if keyCode == 51 || keyCode == 117 { // delete, forward delete
                    self.state.deleteSelected(in: self.model)
                    return true
                }
                if character == "p" { // by character, so it follows the keyboard layout
                    self.state.togglePinSelected(in: self.model)
                    return true
                }
                return false
            }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "All", text = "Text", links = "Links", images = "Images", files = "Files", pinned = "Pinned"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .text: return "text.alignleft"
        case .links: return "link"
        case .images: return "photo"
        case .files: return "doc"
        case .pinned: return "pin"
        }
    }

    func matches(_ item: ClipItem) -> Bool {
        switch self {
        case .all: return true
        case .text: return item.kind == .text
        case .links: return item.kind == .link
        case .images: return item.kind == .image
        case .files: return item.kind == .file
        case .pinned: return item.pinned
        }
    }
}

/// Search, filter and selection of the history window. Lives outside the view so the
/// window's key monitor (⌘⌫, ⌘P) can act on the selected item too.
@MainActor
final class HistoryState: ObservableObject {
    @Published var query = ""
    @Published var filter = HistoryFilter.all
    @Published var selection: UUID?

    struct Section: Identifiable {
        let title: String
        var items: [ClipItem]
        var id: String { title }
    }

    /// Matching items grouped Pinned / Today / Yesterday / Earlier. Computed once per
    /// redraw by the view and passed down, never per row.
    func sections(in model: AppModel) -> [Section] {
        let calendar = Calendar.current
        var result: [Section] = []
        for item in model.search(query) where filter.matches(item) {
            let title: String
            if item.pinned {
                title = "Pinned"
            } else if calendar.isDateInToday(item.createdAt) {
                title = "Today"
            } else if calendar.isDateInYesterday(item.createdAt) {
                title = "Yesterday"
            } else {
                title = "Earlier"
            }
            if result.last?.title == title {
                result[result.count - 1].items.append(item)
            } else {
                result.append(Section(title: title, items: [item]))
            }
        }
        return result
    }

    /// Rows in on-screen order.
    func ordered(in model: AppModel) -> [ClipItem] { sections(in: model).flatMap(\.items) }

    func selectedItem(in list: [ClipItem]) -> ClipItem? {
        list.first { $0.id == selection } ?? list.first
    }

    func move(_ delta: Int, in model: AppModel) {
        let list = ordered(in: model)
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == selectedItem(in: list)?.id } ?? -1
        selection = list[min(max(current + delta, 0), list.count - 1)].id
    }

    func cycleFilter(_ delta: Int) {
        let all = HistoryFilter.allCases
        let index = all.firstIndex(of: filter) ?? 0
        filter = all[(index + delta + all.count) % all.count]
    }

    /// Deletes the selected item and selects the one that took its place.
    func deleteSelected(in model: AppModel) {
        let list = ordered(in: model)
        guard let item = selectedItem(in: list), let index = list.firstIndex(where: { $0.id == item.id }) else { return }
        let remaining = list.filter { $0.id != item.id }
        selection = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
        model.delete(item)
    }

    func togglePinSelected(in model: AppModel) {
        guard let item = selectedItem(in: ordered(in: model)) else { return }
        model.togglePin(item)
    }
}

/// The ⌥V window: search, filters, a list grouped by day, and a preview of the selection.
struct HistoryView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: HistoryState
    let onPaste: (ClipItem, Bool) -> Void
    let onClose: () -> Void

    @FocusState private var searchFocused: Bool

    static let shortcuts: [(keys: [String], text: String)] = [
        (["↑", "↓"], "Move"),
        (["↩"], "Paste"),
        (["⇧", "↩"], "Paste as plain text"),
        (["⌘", "P"], "Pin or unpin"),
        (["⌘", "⌫"], "Delete"),
        (["tab"], "Next filter"),
        (["esc"], "Clear search, then close"),
    ]

    var body: some View {
        let sections = state.sections(in: model)
        let ordered = sections.flatMap(\.items)
        let selected = state.selectedItem(in: ordered)
        VStack(spacing: 0) {
            searchBar
            filterBar
            Divider().opacity(0.4)
            HStack(spacing: 0) {
                listPane(sections: sections, selectedID: selected?.id)
                    .frame(width: 360)
                Divider().opacity(0.4)
                PreviewPane(item: selected, model: model,
                            isUnavailable: selected.map { model.unavailable.contains($0.id) } ?? false, onPaste: onPaste)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider().opacity(0.4)
            footer(count: ordered.count)
        }
        .frame(width: HistoryWindowController.contentSize.width, height: HistoryWindowController.contentSize.height)
        .glassSurface(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background(PanelShadow(shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .padding(HistoryWindowController.shadowMargin)
        .onAppear {
            searchFocused = true
            state.selection = ordered.first?.id
        }
        .onChange(of: state.query) { _, _ in state.selection = state.ordered(in: model).first?.id }
        .onChange(of: state.filter) { _, _ in state.selection = state.ordered(in: model).first?.id }
    }

    // MARK: - Search

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
            TextField("Search", text: $state.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($searchFocused)
                .onSubmit { paste(plainText: false) }
                .onKeyPress(.downArrow) { state.move(1, in: model); return .handled }
                .onKeyPress(.upArrow) { state.move(-1, in: model); return .handled }
                .onKeyPress(.escape) {
                    if state.query.isEmpty { onClose() } else { state.query = "" }
                    return .handled
                }
                .onKeyPress(.tab) { state.cycleFilter(1); return .handled }
                .onKeyPress(keys: [.return]) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    paste(plainText: true)
                    return .handled
                }
            if !state.query.isEmpty {
                Button { state.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            ForEach(HistoryFilter.allCases) { option in
                let isOn = state.filter == option
                Button { state.filter = option } label: {
                    Text(option.rawValue)
                        .font(.system(size: 12, weight: isOn ? .semibold : .regular))
                        .foregroundStyle(isOn ? Color.primary : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.primary.opacity(isOn ? 0.1 : 0)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    // MARK: - List

    @ViewBuilder
    private func listPane(sections: [HistoryState.Section], selectedID: UUID?) -> some View {
        if sections.isEmpty {
            Text(state.query.isEmpty ? (state.filter == .all ? "Your copies will show up here." : "Nothing here yet.")
                                     : "No matches for \u{201C}\(state.query)\u{201D}")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(sections) { section in
                            Text(section.title)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 10)
                                .padding(.top, 10)
                                .padding(.bottom, 3)
                            ForEach(section.items) { item in
                                ItemRow(item: item, model: model, isSelected: item.id == selectedID,
                                        isUnavailable: model.unavailable.contains(item.id))
                                    .id(item.id)
                                    .onTapGesture(count: 2) { onPaste(item, false) }
                                    .onTapGesture { state.selection = item.id }
                                    .contextMenu { contextMenu(for: item) }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .onChange(of: state.selection) { _, newValue in
                    if let newValue { proxy.scrollTo(newValue) }
                }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for item: ClipItem) -> some View {
        Button("Paste") { onPaste(item, false) }
        if item.kind == .text || item.kind == .link {
            Button("Paste as Plain Text") { onPaste(item, true) }
        }
        Button(item.pinned ? "Unpin" : "Pin") { model.togglePin(item) }
        Divider()
        Button("Delete", role: .destructive) { model.delete(item) }
    }

    private func footer(count: Int) -> some View {
        HStack {
            ShortcutHelpButton(shortcuts: Self.shortcuts)
            Spacer(minLength: 0)
            Text(count == 1 ? "1 item" : "\(count) items")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func paste(plainText: Bool) {
        guard let item = state.selectedItem(in: state.ordered(in: model)) else { return }
        onPaste(item, plainText)
    }
}

/// Shows a decoded image without macOS making its own copy (see AppModel.previewSurface).
private struct SurfaceView: NSViewRepresentable {
    let surface: IOSurface

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.contentsGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.layer?.contents = surface
    }
}

/// Right side of the history window: the content of the selected item.
struct PreviewPane: View {
    let item: ClipItem?
    let model: AppModel
    let isUnavailable: Bool
    let onPaste: (ClipItem, Bool) -> Void

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 0) {
                content(for: item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider().opacity(0.4)
                details(for: item)
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func content(for item: ClipItem) -> some View {
        switch item.kind {
        case .text:
            ScrollView {
                Text(previewText(of: item))
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
        case .link:
            VStack(alignment: .leading, spacing: 10) {
                ItemIcon(item: item, model: model, size: 44)
                Text(item.linkHost ?? "Link")
                    .font(.system(size: 20, weight: .semibold))
                Text(item.text ?? item.title)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(6)
                if let text = item.text, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    Button("Open in Browser") { NSWorkspace.shared.open(url) }
                        .controlSize(.regular)
                        .padding(.top, 4)
                }
            }
            .padding(22)
        case .image:
            if let surface = model.previewSurface(for: item) {
                SurfaceView(surface: surface)
                    .aspectRatio(CGFloat(surface.width) / CGFloat(max(surface.height, 1)), contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .file:
            VStack(alignment: .leading, spacing: 12) {
                ItemIcon(item: item, model: model, size: 64)
                let paths = item.fileURLs ?? []
                ForEach(Array(paths.prefix(paths.count > 6 ? 5 : 6).enumerated()), id: \.offset) { _, path in
                    VStack(alignment: .leading, spacing: 2) {
                        Text((path as NSString).lastPathComponent)
                            .font(.system(size: 14, weight: .semibold))
                        Text((path as NSString).deletingLastPathComponent)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                if paths.count > 6 {
                    Text("and \(paths.count - 5) more")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                if isUnavailable {
                    Text(paths.count > 1 ? "Moved or deleted, so they can't be pasted."
                                         : "Moved or deleted, so it can't be pasted.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if let first = paths.first, FileManager.default.fileExists(atPath: first) {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(paths.prefix(100).map { URL(fileURLWithPath: $0) })
                    }
                }
            }
            .padding(22)
        }
    }

    /// Only the start of very long texts: laying out megabytes would freeze the window.
    /// Pasting always uses the whole text.
    private func previewText(of item: ClipItem) -> String {
        let text = model.store.fullText(of: item) ?? item.title
        let start = text.prefix(20_000)
        return start.endIndex < text.endIndex ? start + "\n\n… (shortened here, pastes in full)" : text
    }

    /// "Terminal · just now · 19 bytes", matching the list rows.
    private func detailText(for item: ClipItem) -> String {
        var parts: [String] = []
        if let app = Icons.app(item.sourceApp) { parts.append(app.name) }
        parts.append(RelativeTime.string(for: item.createdAt))
        if item.byteSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    private func details(for item: ClipItem) -> some View {
        HStack(spacing: 8) {
            Text(detailText(for: item))
                .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                model.togglePin(item)
            } label: {
                Image(systemName: item.pinned ? "pin.slash" : "pin")
            }
            .buttonStyle(.borderless)
            .help(item.pinned ? "Unpin" : "Pin")
            Button("Paste") { onPaste(item, false) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isUnavailable)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

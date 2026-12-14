import AppKit
import SwiftUI

/// The compact list that opens while ⌘V is held. It never takes keyboard focus:
/// KeyInterceptor drives it, so the app you're typing in stays in front.
@MainActor
final class QuickListController {
    private let model: AppModel
    private let panel: NSPanel
    private let hosting: NSHostingView<QuickListView>

    init(model: AppModel) {
        self.model = model
        hosting = NSHostingView(rootView: QuickListView(model: model))
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true // macOS draws it from the rounded shape; cheaper than a SwiftUI shadow
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = hosting
    }

    func show() {
        let size = hosting.fittingSize
        let mouse = NSEvent.mouseLocation
        let anchor = CaretLocator.caretRect() ?? NSRect(x: mouse.x, y: mouse.y, width: 1, height: 1)
        let screen = NSScreen.screens.first { NSMouseInRect(anchor.origin, $0.frame, false) } ?? NSScreen.main
        var origin = NSPoint(x: anchor.minX, y: anchor.minY - size.height - 6)
        if let visible = screen?.visibleFrame {
            if origin.y < visible.minY { origin.y = anchor.maxY + 6 }
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func hide() {
        panel.orderOut(nil)
    }
}

struct QuickListView: View {
    @ObservedObject var model: AppModel

    static let shortcuts: [(keys: [String], text: String)] = [
        (["V"], "Next"),
        (["⇧", "V"], "Previous"),
        (["1–9"], "Pick by number"),
        (["↩"], "Paste selected"),
        (["esc"], "Cancel"),
    ]

    var body: some View {
        let entries = model.quickEntries
        let selectedIndex = model.quickIndex
        VStack(alignment: .leading, spacing: 0) {
            if entries.isEmpty {
                Text("Nothing copied yet")
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
            VStack(spacing: 1) {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, item in
                    row(index: index, item: item, selected: index == selectedIndex)
                }
            }
            .padding(6)

            HStack {
                ShortcutHelpButton(shortcuts: Self.shortcuts)
                Spacer(minLength: 0)
                Text("Release ⌘ to paste")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
        .frame(width: 360)
        .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func row(index: Int, item: ClipItem?, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .frame(width: 12)
            if let item {
                let gone = model.unavailable.contains(item.id)
                ItemIcon(item: item, model: model, size: 22)
                    .opacity(gone ? 0.4 : 1)
                Text(gone ? "\(item.title) · unavailable" : item.title)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .foregroundStyle(gone ? .secondary : .primary)
            } else {
                Image(systemName: "lock")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                Text("On clipboard · not saved")
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if item?.pinned == true {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .rotationEffect(.degrees(45))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.primary.opacity(0.09) : Color.clear)
        )
    }
}

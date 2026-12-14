import AppKit
import Combine

/// The menu bar icon. Shows the copy count and the last 10 copies.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let model: AppModel
    private let settings: AppSettings
    private var cancellables = Set<AnyCancellable>()

    var onOpenHistory: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onPaste: (ClipItem) -> Void = { _ in }

    init(model: AppModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
        super.init()
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "ClipPill")
            button.imagePosition = .imageLeading
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        model.$sessionCount
            .combineLatest(settings.$paused)
            .sink { [weak self] count, paused in
                guard let button = self?.statusItem.button else { return }
                button.title = count > 0 ? " \(count)" : ""
                button.appearsDisabled = paused
            }
            .store(in: &cancellables)
    }

    /// A small picture for a menu row: the image, the file's icon, or a plain symbol.
    private func menuImage(for item: ClipItem) -> NSImage? {
        let image: NSImage?
        switch item.kind {
        case .image: image = model.thumbnail(for: item)
        case .file: image = item.fileURLs?.first.flatMap(Icons.file)
        case .text, .link: image = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil)
        }
        guard let image, let copy = image.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: 18, height: 18)
        return copy
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let recent = model.items.prefix(10)
        if recent.isEmpty {
            let empty = NSMenuItem(title: "Nothing copied yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for item in recent {
            let title = item.title.count > 50 ? String(item.title.prefix(50)) + "…" : item.title
            let menuItem = item.isUnavailable
                ? NSMenuItem(title: title + " (unavailable)", action: nil, keyEquivalent: "")
                : ActionMenuItem(title: title) { [weak self] in self?.onPaste(item) }
            menuItem.image = menuImage(for: item)
            if item.pinned {
                menuItem.state = .on
                menuItem.onStateImage = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")
            }
            menu.addItem(menuItem)
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: settings.historyShortcut ? "Show All Copies…  ⌥V" : "Show All Copies…") { [weak self] in self?.onOpenHistory() })
        let pause = ActionMenuItem(title: "Pause Saving") { [weak self] in
            guard let self else { return }
            self.settings.paused.toggle()
        }
        pause.state = settings.paused ? .on : .off
        menu.addItem(pause)
        let showPill = ActionMenuItem(title: "Show Pill") { [weak self] in
            guard let self else { return }
            self.settings.showPill.toggle()
        }
        showPill.state = settings.showPill ? .on : .off
        menu.addItem(showPill)
        menu.addItem(ActionMenuItem(title: "Settings…") { [weak self] in self?.onOpenSettings() })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: "Quit ClipPill") { NSApp.terminate(nil) })
    }
}

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    @objc private func run() {
        handler()
    }
}

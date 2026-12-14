import AppKit
import Carbon
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var settings: AppSettings!
    private var store: HistoryStore!
    private var model: AppModel!
    private var watcher: ClipboardWatcher!
    private var pill: PillController!
    private var quickList: QuickListController!
    private var history: HistoryWindowController!
    private var statusMenu: StatusMenuController!
    private let interceptor = KeyInterceptor()
    private let practice = KeyPractice()
    private var historyHotKey: GlobalHotKey?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    /// Items that were in the history before the guide opened; its clean-up leaves them alone.
    private var itemsBeforeGuide: Set<UUID> = []
    private var permissionTimer: Timer?
    private var isQuitting = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard SingleInstance.takeOver() else {
            NSApp.terminate(nil)
            return
        }
        SingleInstance.quitOldCopiesWhenOpened()
        NSApp.mainMenu = Self.editMenu()
        if Bundle.main.bundleIdentifier == AppSettings.bundleID {
            AppSettings.moveOldSettings(UserDefaults.standard.persistentDomain(forName: AppSettings.oldBundleID), to: .standard)
        }
        settings = AppSettings()
        store = HistoryStore(maxItems: settings.maxItems)
        model = AppModel(store: store)

        pill = PillController(model: model, settings: settings)
        pill.onOpen = { [weak self] in self?.showHistory() }
        quickList = QuickListController(model: model)
        history = HistoryWindowController(model: model)
        history.onPaste = { [weak self] item, plain in self?.paste(item, plainText: plain) }

        statusMenu = StatusMenuController(model: model, settings: settings)
        statusMenu.onOpenHistory = { [weak self] in self?.showHistory() }
        statusMenu.onOpenSettings = { [weak self] in self?.showSettings() }
        statusMenu.onPaste = { [weak self] item in
            guard let self else { return }
            // Give the menu time to close and hand focus back before pasting.
            Paster.paste(item, store: self.store, delay: .milliseconds(200))
        }

        watcher = ClipboardWatcher(store: store, settings: settings)
        watcher.onCapture = { [weak self] item in self?.didCapture(item) }
        watcher.start()

        KeyboardLayout.refresh()
        updateKeys()
        registerHistoryHotKey()
        // Follow keyboard layout changes (for example switching to Dvorak).
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                KeyboardLayout.refresh()
                self?.updateKeys()
                self?.registerHistoryHotKey()
            }
        }

        settings.$maxItems
            .sink { [weak self] value in
                guard let self else { return }
                // Applied at the next copy, so clicking the number down and up again in
                // Settings doesn't delete anything.
                self.store.maxItems = value
            }
            .store(in: &cancellables)
        settings.$holdDelay
            .sink { [weak self] value in self?.interceptor.config.holdDelay = value }
            .store(in: &cancellables)
        settings.$holdToPick
            .sink { [weak self] value in self?.interceptor.config.enabled = value }
            .store(in: &cancellables)
        settings.$historyShortcut
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.registerHistoryHotKey() }
            .store(in: &cancellables)

        configureInterceptor()
        if !settings.hasSeenOnboarding {
            showOnboarding()
        } else if !Permissions.accessibilityGranted {
            // Seen the guide before but the permission is missing (e.g. moved the app):
            // open straight on the permission page.
            showOnboarding(at: .permission)
        }
        watchPermission()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isQuitting = true
        onboardingWindow?.close() // removes the practice copies
        return .terminateNow
    }

    // MARK: - Copy and paste

    private func didCapture(_ item: ClipItem) {
        model.sessionCount += 1
        model.latest = item
        pill.copied()
    }

    private func paste(_ item: ClipItem, plainText: Bool) {
        Paster.paste(item, store: store, plainText: plainText)
    }

    private func configureInterceptor() {
        interceptor.onOpenPicker = { [weak self] in
            guard let self else { return }
            let practising = self.isPractising
            self.model.quickLimit = practising ? TryItStep.samples.count : AppModel.quickListSize
            self.model.showsCurrentClipboardRow = !self.watcher.clipboardIsInHistory
            self.model.quickIndex = 0
            self.model.checkFiles()
            self.quickList.show()
            if practising { self.practice.listOpened() }
        }
        interceptor.onMove = { [weak self] delta in
            self?.model.moveQuick(by: delta)
            self?.practice.moved()
        }
        interceptor.onSelect = { [weak self] index in
            guard let self else { return }
            self.pickQuick(at: index)
            if self.model.quickEntries.indices.contains(index) {
                self.practice.picked(byNumber: true)
            } else {
                self.practice.cancelled()
            }
        }
        interceptor.onConfirm = { [weak self] in
            guard let self else { return }
            self.pickQuick(at: self.model.quickIndex)
            self.practice.picked()
        }
        interceptor.onCancel = { [weak self] in
            self?.quickList.hide()
            self?.practice.cancelled()
        }
        interceptor.onKeys = { [weak self] keys in
            guard let self else { return }
            // ⌘V used in another app while the guide waits behind doesn't light up its keys.
            self.practice.keysChanged(self.isPractising ? keys : KeyPractice.Keys())
        }
        practice.onActiveChange = { [weak self] active in self?.interceptor.config.reportKeys = active }
        interceptor.onCopyKey = { [weak self] in self?.watcher.pollSoon() }
    }

    /// The guide's paste page is open and has the keyboard. Only then is the quick list
    /// short and does the page follow the keys; ⌘V in any other app works as usual.
    private var isPractising: Bool { practice.isActive && onboardingWindow?.isKeyWindow == true }

    private func pickQuick(at index: Int) {
        quickList.hide()
        // The first entry is what's on the clipboard now. Paste it untouched, so formats
        // ClipPill doesn't save (for example Figma layers) and skipped copies (passwords,
        // excluded apps, paused) still paste exactly like a normal ⌘V.
        if index == 0 {
            Paster.sendPasteKeystroke()
            return
        }
        let entries = model.quickEntries
        guard entries.indices.contains(index), let item = entries[index] else { return }
        paste(item, plainText: false)
    }

    private func registerHistoryHotKey() {
        historyHotKey = nil // unregisters the old key first
        guard settings.historyShortcut else {
            model.historyShortcutTaken = false
            return
        }
        let key = UInt32(KeyboardLayout.plainV), modifiers = UInt32(optionKey)
        model.historyShortcutTaken = GlobalHotKey.isTaken(keyCode: key, modifiers: modifiers)
        historyHotKey = GlobalHotKey(keyCode: key, modifiers: modifiers, id: 1) { [weak self] in
            MainActor.assumeIsolated { self?.showHistory() }
        }
    }

    private func updateKeys() {
        interceptor.config.v = KeyboardLayout.commandV
        interceptor.config.c = KeyboardLayout.commandC
        interceptor.config.x = KeyboardLayout.commandX
    }

    /// Starts hold ⌘V once Accessibility is allowed, and takes it out again if the
    /// permission is removed while ClipPill runs; left in place it could block the keyboard.
    /// Keeps checking, because the permission can change at any time.
    private func watchPermission() {
        checkPermission()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPermission() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func checkPermission() {
        let allowed = Permissions.accessibilityGranted
        if allowed, !interceptor.isRunning {
            interceptor.start()
        } else if !allowed, interceptor.isRunning {
            interceptor.stop()
            quickList.hide()
        }
    }

    // MARK: - Windows

    private func showHistory() {
        quickList.hide()
        model.checkFiles()
        history.show()
    }

    private func showSettings() {
        registerHistoryHotKey() // looks again whether another app keeps ⌥V
        if settingsWindow == nil {
            settingsWindow = SettingsWindow.make(settings: settings, model: model,
                                                 onOpenGuide: { [weak self] in self?.showOnboarding() })
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func showOnboarding(at step: OnboardingView.Step = .welcome) {
        onboardingWindow?.close()
        itemsBeforeGuide = Set(model.items.map(\.id))
        // Room for the practice copies, so they don't push out real ones.
        store.maxItems = settings.maxItems + TryItStep.samples.count
        let view = OnboardingView(
            model: model,
            settings: settings,
            practice: practice,
            onGrant: {
                Permissions.requestAccessibility() // adds ClipPill to the list
                Permissions.openAccessibilitySettings()
            },
            onFinish: { [weak self] in self?.onboardingWindow?.close() },
            step: step
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = ""
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        onboardingWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    /// The guide was finished or closed with the red button; both count as seen.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === onboardingWindow else { return }
        practice.isActive = false
        onboardingWindow = nil // also stops the guide's permission check
        // Quitting halfway (for example to move ClipPill to Applications) is not finishing:
        // the guide opens again next time.
        if !isQuitting { settings.hasSeenOnboarding = true }
        // Remove the practice copies so they don't clutter the real history.
        for item in TryItStep.practiceItems(in: model.items, before: itemsBeforeGuide) {
            model.delete(item)
        }
        store.maxItems = settings.maxItems
    }

    /// Never visible (menu bar apps don't show a main menu), but without it ⌘V, ⌘C, ⌘X,
    /// ⌘A and ⌘Z do nothing in ClipPill's own text boxes, and ⌘W doesn't close its windows.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let main = NSMenu()
        main.addItem(withTitle: "ClipPill", action: nil, keyEquivalent: "").submenu = NSMenu()
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        main.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = window
        return main
    }
}

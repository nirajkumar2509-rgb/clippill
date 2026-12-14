import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The Settings window: Mac-style icon tabs in the toolbar, one size for every tab.
@MainActor
enum SettingsWindow {
    /// Every tab has the same size, so the window never grows or shrinks when switching
    /// tabs. The height is that of the tallest tab (see `Pane.contentHeight`).
    static let width: CGFloat = 460
    static let height: CGFloat = Pane.allCases.map(\.contentHeight).max() ?? 330

    enum Pane: CaseIterable {
        case general, capture, shortcuts, privacy

        var title: String {
            switch self {
            case .general: return "General"
            case .capture: return "Capture"
            case .shortcuts: return "Shortcuts"
            case .privacy: return "Privacy"
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .capture: return "tray.and.arrow.down"
            case .shortcuts: return "command"
            case .privacy: return "hand.raised"
            }
        }

        /// What each form needs on macOS 26. If rows are taller on another version, the tab scrolls.
        var contentHeight: CGFloat {
            switch self {
            case .general: return 252
            case .capture: return 320
            case .shortcuts: return 240
            case .privacy: return 323
            }
        }
    }

    static func make(settings: AppSettings, model: AppModel, onOpenGuide: @escaping () -> Void) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = true
        for pane in Pane.allCases {
            let content: AnyView
            switch pane {
            case .general: content = AnyView(GeneralSettings(settings: settings, onOpenGuide: onOpenGuide))
            case .capture: content = AnyView(CaptureSettings(settings: settings, model: model))
            case .shortcuts: content = AnyView(ShortcutSettings(settings: settings, model: model))
            case .privacy: content = AnyView(PrivacySettings(settings: settings))
            }
            let host = NSHostingController(rootView: content.frame(width: width, height: height, alignment: .top))
            host.title = pane.title
            let item = NSTabViewItem(viewController: host)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        let window = ClosableWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        // One continuous surface from the tabs to the bottom: no line under the tabs,
        // and the forms show the window background instead of a band of their own.
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true // without this a thin line stays under the tabs
        window.backgroundColor = .windowBackgroundColor
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: width, height: height))
        return window
    }
}

/// Esc closes it, like ⌘W.
private final class ClosableWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

private extension View {
    /// Grouped cards straight on the window's own background, so the tabs and the content are
    /// one surface without bands. Scrolls only if the content doesn't fit.
    func settingsForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @ObservedObject var settings: AppSettings
    let onOpenGuide: () -> Void

    /// "0.1.0 (1)"
    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] ?? "–") (\(info["CFBundleVersion"] ?? "–"))"
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle("Open at login", isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.launchAtLogin = $0 }
                    ))
                }
                Section {
                    Toggle("Show the pill", isOn: $settings.showPill)
                    Toggle(isOn: $settings.autoHidePill) {
                        Text("Auto-hide")
                        Text("Shows when the pointer reaches the bottom edge.")
                    }
                    .disabled(!settings.showPill)
                }
                Section {
                    LabeledContent("Welcome guide") {
                        Button("Show Guide", action: onOpenGuide)
                    }
                }
            }
            .settingsForm()

            HStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 16, height: 16)
                Text("ClipPill \(version)")
            }
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .padding(.bottom, 14)
        }
    }
}

// MARK: - Capture

private struct CaptureSettings: View {
    @ObservedObject var settings: AppSettings
    let model: AppModel
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                Toggle("Pause saving", isOn: $settings.paused)
            }
            Section {
                Toggle(isOn: $settings.keepFileCopies) {
                    Text("Keep copies of files")
                    Text("Lets you paste files even after they're moved or deleted, up to 10 MB per copy. macOS may ask for folder access.")
                }
            }
            Section {
                Picker("History size", selection: $settings.maxItems) {
                    ForEach(AppSettings.itemLimits(including: settings.maxItems), id: \.self) { Text("\($0) items").tag($0) }
                }
                LabeledContent("Saved now", value: model.items.count == 1 ? "1 item" : "\(model.items.count) items")
                HStack {
                    Spacer()
                    Button("Clear History…") { confirmClear = true }
                }
            } footer: {
                Text("When the history is full, the oldest copies are removed. Pinned ones stay. Text and images over 10 MB aren't saved.")
                    .foregroundStyle(.secondary)
            }
        }
        .settingsForm()
        .confirmationDialog("Clear history?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { model.clearHistory() }
        } message: {
            Text("Pinned items are kept.")
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: AppModel
    @State var accessibilityGranted = Permissions.accessibilityGranted

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.historyShortcut) {
                    HStack(spacing: 8) {
                        Text("Show all copies")
                        ShortcutKeys(keys: ["⌥", "V"])
                    }
                    if model.historyShortcutTaken {
                        Text("⌥V is used by another app.")
                    }
                }
            }
            Section {
                Toggle(isOn: $settings.holdToPick) {
                    HStack(spacing: 8) {
                        Text("Pick a recent copy")
                        ShortcutKeys(keys: ["Hold ⌘", "V"])
                    }
                    Text("Tap V to move, release ⌘ to paste.")
                }
                LabeledContent("Hold time") {
                    HStack {
                        Slider(value: $settings.holdDelay, in: 0.15...0.6, step: 0.05)
                            .frame(width: 160)
                        Text(String(format: "%.2f s", settings.holdDelay))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .disabled(!settings.holdToPick)
            }
            Section {
                LabeledContent {
                    if accessibilityGranted {
                        Text("On").foregroundStyle(.secondary)
                    } else {
                        Button("Open System Settings…") { Permissions.openAccessibilitySettings() }
                    }
                } label: {
                    Text("Accessibility")
                    Text("Needed for hold ⌘V and to paste for you.")
                }
            }
        }
        .settingsForm()
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            accessibilityGranted = Permissions.accessibilityGranted
        }
    }
}

private struct ShortcutKeys: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.07)))
            }
        }
    }
}

// MARK: - Privacy

/// Apps whose copies are never saved, shown with their icons instead of raw IDs.
private struct PrivacySettings: View {
    @ObservedObject var settings: AppSettings
    @State private var selection: String?

    private var bundleIDs: [String] {
        settings.excludedAppsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        Form {
            Section {
                List(selection: $selection) {
                    ForEach(bundleIDs, id: \.self) { id in
                        HStack(spacing: 8) {
                            if let app = Icons.app(id) {
                                Image(nsImage: app.icon).resizable().frame(width: 18, height: 18)
                                Text(app.name)
                            } else {
                                Image(systemName: "app.dashed")
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 18, height: 18)
                                Text(AppSettings.passwordApps.first { $0.id == id }?.name ?? id)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(id)
                    }
                }
                .frame(height: 180)
                HStack(spacing: 2) {
                    Button { addApp() } label: { Image(systemName: "plus").frame(width: 20, height: 18) }
                        .help("Add an app")
                    Button { removeSelected() } label: { Image(systemName: "minus").frame(width: 20, height: 18) }
                        .help("Remove the selected app")
                        .disabled(selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Never save copies from these apps")
            } footer: {
                Text("Passwords marked as secret are never saved. Browsers may not mark them, so pause saving before you copy one there.")
                    .foregroundStyle(.secondary)
            }
        }
        .settingsForm()
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK else { return }
        var ids = bundleIDs
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !ids.contains(id) { ids.append(id) }
        }
        settings.excludedAppsText = ids.joined(separator: "\n")
    }

    private func removeSelected() {
        guard let selection else { return }
        settings.excludedAppsText = bundleIDs.filter { $0 != selection }.joined(separator: "\n")
        self.selection = nil
    }
}

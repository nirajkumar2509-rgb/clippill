import AppKit
import SwiftUI

/// First-run guide: welcome, the one permission, a hands-on "try it", a couple of
/// preferences, and where ClipPill lives. Light and quiet, like the rest of the app.
struct OnboardingView: View {
    enum Step: Int, CaseIterable {
        case welcome, permission, copy, paste, preferences, done
    }

    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    let practice: KeyPractice
    let onGrant: () -> Void
    let onFinish: () -> Void

    @State var step: Step
    @State var granted = Permissions.accessibilityGranted
    var needsMove = InstallLocation.needsMove(Bundle.main.bundlePath)

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: WelcomeStep(needsMove: needsMove)
                case .permission: PermissionStep(granted: granted, onGrant: onGrant)
                case .copy: CopyStep(model: model)
                case .paste: TryItStep(practice: practice, granted: granted,
                                       canHold: granted && settings.holdToPick, holdDelay: settings.holdDelay)
                case .preferences: PreferencesStep(settings: settings)
                case .done: DoneStep()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .padding(.top, 36)
            .transition(.opacity)
            .id(step)

            footer
        }
        .frame(width: 540, height: 480)
        .animation(.easeOut(duration: 0.2), value: step)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            let now = Permissions.accessibilityGranted
            if now != granted {
                granted = now
                // Move on by itself once the permission arrives.
                if now, step == .permission { step = .copy }
            }
        }
    }

    private var footer: some View {
        HStack {
            if step != .welcome && step != .done {
                Button("Back") { go(-1) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            primaryButton
        }
        .overlay { // over the row, so the dots stay centred whatever the buttons' widths
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { item in
                    Circle()
                        .fill(item == step ? Color.primary.opacity(0.7) : Color.primary.opacity(0.15))
                        .frame(width: 6, height: 6)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch step {
        case .welcome:
            Button("Get Started") { go(1) }
                .keyboardShortcut(.defaultAction)
        case .permission:
            Button(granted ? "Continue" : "Skip for Now") { go(1) }
                .keyboardShortcut(granted ? .defaultAction : nil)
        case .copy, .paste, .preferences:
            Button("Continue") { go(1) }
                .keyboardShortcut(.defaultAction)
        case .done:
            Button("Done", action: onFinish)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func go(_ delta: Int) {
        guard var next = Step(rawValue: step.rawValue + delta) else { return }
        // Nothing to paste back when the copies were skipped.
        if next == .paste, !CopyStep.allCopied(in: model.items) { next = delta > 0 ? .preferences : .copy }
        step = next
    }
}

// MARK: - Steps

private struct StepHeader: View {
    let symbol: String?
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// ClipPill opened straight from Downloads or a disk image runs from a temporary place, so
/// the Accessibility permission and "Open at login" wouldn't last.
enum InstallLocation {
    static func needsMove(_ path: String) -> Bool {
        path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") || path.contains("/Downloads/")
    }
}

private struct WelcomeStep: View {
    let needsMove: Bool

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            StepHeader(symbol: nil,
                       title: "Never lose a copy again",
                       subtitle: "ClipPill keeps everything you copy, not just the last thing.")
            if needsMove {
                VStack(spacing: 8) {
                    Text("First, move ClipPill to Applications and open it from there.")
                        .font(.system(size: 12))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Quit ClipPill") { NSApp.terminate(nil) }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            } else {
                Text("Everything stays on this Mac.")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct PermissionStep: View {
    let granted: Bool
    let onGrant: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            StepHeader(symbol: granted ? "checkmark.circle" : "hand.raised",
                       title: granted ? "You're all set" : "One permission",
                       subtitle: granted ? "Accessibility is on."
                                         : "Accessibility lets ClipPill paste for you and use hold ⌘V.")

            VStack(alignment: .leading, spacing: 10) {
                Row(symbol: "checkmark", text: "Only reacts to ⌘C, ⌘X, ⌘V and ⌥V")
                Row(symbol: "xmark", text: "Never records what you type")
                Row(symbol: "xmark", text: "Nothing leaves your Mac")
            }
            .frame(maxWidth: 320, alignment: .leading)

            if !granted {
                VStack(spacing: 8) {
                    Button("Open System Settings", action: onGrant)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                    Text("Turn on ClipPill in the list.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }

            Text("If macOS asks whether ClipPill can paste from other apps, choose Allow.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private struct Row: View {
        let symbol: String
        let text: String

        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(text).font(.system(size: 13))
            }
        }
    }
}

/// Hands-on, first half: copy three things and see that all of them are kept.
struct CopyStep: View {
    @ObservedObject var model: AppModel

    static func isCopied(_ sample: String, in items: [ClipItem]) -> Bool {
        items.prefix(30).contains { $0.text == sample }
    }

    static func allCopied(in items: [ClipItem]) -> Bool {
        TryItStep.samples.allSatisfy { isCopied($0, in: items) }
    }

    var body: some View {
        VStack(spacing: 22) {
            StepHeader(symbol: nil,
                       title: "Copy all three",
                       subtitle: "One after another, like you normally would.")
            VStack(spacing: 6) {
                ForEach(TryItStep.samples, id: \.self) { sample in
                    HStack {
                        Text(sample)
                            .font(.system(size: 13))
                        Spacer()
                        if Self.isCopied(sample, in: model.items) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                        } else {
                            Button("Copy") { copy(sample) }
                                .controlSize(.small)
                        }
                    }
                    .frame(height: 20) // the same with the button as with the tick
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
                }
            }
            .frame(width: 380)
            if Self.allCopied(in: model.items) {
                Text("All three are saved. Now paste one back.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

/// Hands-on, second half: hold ⌘V in the box to pick one of the three.
struct TryItStep: View {
    static let samples = [
        "Hi, I'm the first thing you copied.",
        "Normally your Mac would forget me.",
        "With ClipPill, you can paste any of us.",
    ]

    let practice: KeyPractice
    let granted: Bool
    /// Hold ⌘V works: the permission is there and it isn't turned off in Settings.
    let canHold: Bool
    let holdDelay: TimeInterval
    @State private var typed = ""
    @FocusState private var boxFocused: Bool

    /// The sample copies made in this guide: not the same text copied earlier, nor pinned.
    static func practiceItems(in items: [ClipItem], before: Set<UUID>) -> [ClipItem] {
        items.filter { !$0.pinned && !before.contains($0.id) && samples.contains($0.text ?? "") }
    }

    var body: some View {
        VStack(spacing: 26) {
            StepHeader(symbol: nil,
                       title: "Now paste one back",
                       subtitle: canHold ? "A quick ⌘V pastes the last copy, as usual.\nHold ⌘V a little longer to pick any of them."
                                         : "Press ⌘V in the box.")
            if canHold {
                HoldPractice(practice: practice, holdDelay: holdDelay, typed: $typed, boxFocused: $boxFocused)
            } else {
                PracticeBox(typed: $typed, focused: $boxFocused)
                if !typed.isEmpty {
                    Text(granted ? "Pasted. Hold ⌘V is turned off in Settings."
                                 : "Pasted. Allow Accessibility later to use hold ⌘V.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .onAppear {
            practice.isActive = canHold
            DispatchQueue.main.async { boxFocused = true } // once the box is on screen
        }
        .onDisappear { practice.isActive = false }
        .onChange(of: canHold) { _, now in
            practice.isActive = now
            DispatchQueue.main.async { boxFocused = true } // it's a different box now
        }
    }
}

private struct PreferencesStep: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(spacing: 22) {
            StepHeader(symbol: nil, title: "Make it yours", subtitle: "Change these any time in Settings.")
            VStack(spacing: 0) {
                toggleRow("Open at login",
                          detail: nil,
                          isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
                Divider().padding(.leading, 14)
                toggleRow("Show the pill",
                          detail: "A small counter at the bottom of your screen.",
                          isOn: $settings.showPill)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            .frame(maxWidth: 400)

            VStack(spacing: 8) {
                shortcut(["⌥", "V"], "See all your copies")
                shortcut(["Hold ⌘", "V"], "Pick a recent copy")
            }
            Spacer(minLength: 0)
        }
    }

    private func toggleRow(_ title: String, detail: String?, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Spacer()
            Toggle("", isOn: isOn).toggleStyle(.switch).labelsHidden()
        }
        .padding(14)
    }

    private func shortcut(_ keys: [String], _ text: String) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) { ForEach(keys, id: \.self) { Keycap(label: $0) } }
                .frame(width: 90, alignment: .trailing)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(width: 220, alignment: .leading)
        }
    }
}

private struct DoneStep: View {
    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            Image(systemName: "list.clipboard")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
                .padding(16)
                .background(Circle().fill(Color.primary.opacity(0.05)))
            StepHeader(symbol: nil,
                       title: "ClipPill lives in your menu bar",
                       subtitle: "Click this icon at the top right of your screen for recent copies and settings.")
            Spacer(minLength: 0)
        }
    }
}

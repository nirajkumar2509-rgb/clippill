import AppKit
import Combine
import SwiftUI

@MainActor
final class PillState: ObservableObject {
    @Published var hovering = false
    /// Briefly true after a copy, for a very small pulse of the tab.
    @Published var pulsing = false
}

/// The small tab at the bottom of the screen with the number of copies. A copy only
/// ticks the number up; there is no bigger preview. Closing it (×) turns the pill off
/// until it's turned back on from the menu bar or Settings. With auto-hide on, the tab
/// appears briefly after a copy and when the mouse touches the bottom edge of the screen.
@MainActor
final class PillController {
    /// The tab plus a small margin for its shadow and pulse, so no invisible window
    /// area sits over other apps.
    private static let panelSize = NSSize(width: 150, height: 48)

    private let model: AppModel
    private let settings: AppSettings
    private let state = PillState()
    private let panel: NSPanel
    private var screen: NSScreen?
    private var hideTask: Task<Void, Never>?
    private var pulseTask: Task<Void, Never>?
    private var edgeTimer: Timer?
    private var lastNearEdge = Date.distantPast
    private var dockTimer: Timer?
    /// The Dock may be sliding in or out until then.
    private var dockMayMoveUntil = Date.distantPast
    private var cancellables = Set<AnyCancellable>()
    var onOpen: () -> Void = {}

    init(model: AppModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.panelSize),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: PillView(
            model: model, pill: state,
            onOpen: { [weak self] in self?.onOpen() },
            onDismiss: { [weak self] in self?.dismiss() }))

        // Apply pill settings right away instead of waiting for the next copy.
        settings.$showPill
            .combineLatest(settings.$autoHidePill)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.applySettings() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.screensChanged() }
            .store(in: &cancellables)
        // Entering or leaving full screen, or switching desktops or apps.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.didActivateApplicationNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.dockMayMoveUntil = Date().addingTimeInterval(1.5)
                self?.followDock()
            }
            .store(in: &cancellables)
        startDockWatch()
    }

    /// A display was connected, removed or rearranged: move the pill to where it's visible.
    private func screensChanged() {
        if let current = screen, !NSScreen.screens.contains(current) { screen = nil }
        if panel.isVisible { place() }
    }

    private func applySettings() {
        guard model.sessionCount > 0 else { return }
        if !settings.showPill {
            stopEdgeWatch()
            panel.orderOut(nil)
        } else if settings.autoHidePill {
            panel.orderOut(nil)
            startEdgeWatch()
        } else {
            stopEdgeWatch()
            place()
            panel.orderFrontRegardless()
        }
    }

    /// Called after every copy (new or repeated): makes sure the tab is visible and gives
    /// the number a small pulse.
    func copied() {
        guard settings.showPill else { return }
        if !panel.isVisible {
            screen = Self.screenUnderMouse()
            place()
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                panel.animator().alphaValue = 1
            }
        }
        pulse()
        if settings.autoHidePill {
            // Show briefly so the new count is seen, then tuck away again.
            stopEdgeWatch()
            hideTask?.cancel()
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                if !self.state.hovering { self.panel.orderOut(nil) }
                self.startEdgeWatch()
            }
        }
    }

    /// The × button: hides the pill and turns it off, so it stays away until the user
    /// turns it back on from the menu bar or Settings.
    func dismiss() {
        hideTask?.cancel()
        stopEdgeWatch()
        model.sessionCount = 0
        state.hovering = false
        panel.orderOut(nil)
        settings.showPill = false
    }

    private func pulse() {
        pulseTask?.cancel()
        state.pulsing = true
        pulseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            self?.state.pulsing = false
        }
    }

    private func place(animated: Bool = false) {
        guard let screen = screen ?? NSScreen.main else { return }
        let origin = NSPoint(x: screen.visibleFrame.midX - Self.panelSize.width / 2, y: PillPlacement.originY(on: screen))
        guard panel.frame.origin != origin else { return }
        let frame = NSRect(origin: origin, size: Self.panelSize)
        guard animated else {
            panel.setFrame(frame, display: true)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().setFrame(frame, display: true)
        }
    }

    /// macOS doesn't announce the Dock sliding in or out (in full screen, or when it hides
    /// automatically). That only happens with the mouse at the bottom of the screen, so this
    /// reads the mouse position and looks for the Dock only then.
    private func startDockWatch() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followDock() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        dockTimer = timer
    }

    private func followDock() {
        guard panel.isVisible, let screen = screen ?? NSScreen.main else { return }
        if NSEvent.mouseLocation.y < screen.frame.minY + 160 { dockMayMoveUntil = Date().addingTimeInterval(1.5) }
        if Date() < dockMayMoveUntil { place(animated: true) }
    }

    // MARK: - Auto-hide

    private func startEdgeWatch() {
        stopEdgeWatch()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkEdge() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        edgeTimer = timer
    }

    private func stopEdgeWatch() {
        edgeTimer?.invalidate()
        edgeTimer = nil
    }

    private func checkEdge() {
        guard let screen = screen ?? NSScreen.main, model.sessionCount > 0 else { return }
        let mouse = NSEvent.mouseLocation
        let nearEdge = mouse.y <= screen.frame.minY + 4 && abs(mouse.x - screen.frame.midX) < 220
        let overPanel = panel.isVisible && panel.frame.insetBy(dx: -20, dy: -20).contains(mouse)
        if nearEdge || overPanel {
            lastNearEdge = Date()
            if !panel.isVisible {
                place()
                panel.orderFrontRegardless()
            }
        } else if panel.isVisible, Date().timeIntervalSince(lastNearEdge) > 1.5 {
            panel.orderOut(nil)
        }
    }

    private static func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }
}

/// The tab: a clipboard symbol and the count. Hover shows × and, as a tooltip, the last copy.
struct PillView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var pill: PillState
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text("\(model.sessionCount)")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                // No .contentTransition(.numericText()) here: on macOS 26 each change keeps
                // about 0.7 MB of drawing data that is never freed, even while the pill is hidden.
            if pill.hovering {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hide the pill. Turn it back on from the menu bar.")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .glassSurface(in: Capsule())
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        .scaleEffect(pill.pulsing ? 1.06 : 1)
        .animation(.easeOut(duration: 0.16), value: pill.pulsing)
        .contentShape(Capsule())
        .onTapGesture(perform: onOpen)
        .onHover { pill.hovering = $0 }
        .help(tooltip)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tooltip: String {
        guard let item = model.latest else { return "Click to see all copies" }
        return "Last copied: \(item.title)\nClick to see all copies"
    }
}

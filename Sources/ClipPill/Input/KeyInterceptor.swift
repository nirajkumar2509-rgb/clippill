import AppKit
import Carbon

/// Turns "hold ⌘V" into a picker without breaking normal pasting.
///
/// ⌘V is held back for a moment. Released quickly, it becomes one ordinary paste.
/// Held past `holdDelay`, the picker opens instead and key repeats are swallowed,
/// so nothing pastes more than once. While ⌘ stays down: V / ⇧V or arrows move,
/// 1 to 9 pick, Esc cancels, Return or releasing ⌘ pastes.
///
/// Every keystroke on the Mac waits for this code, so it runs on a thread of its own:
/// whatever the rest of ClipPill is doing, typing never waits for it. When in doubt
/// (missed key-ups, secure input, lost permission) keys are let through.
final class KeyInterceptor {
    enum State { case idle, pending, picking }

    /// Read on the tap's thread, changed from the main thread.
    struct Config {
        var enabled = true
        var holdDelay: TimeInterval = 0.25
        var v: CGKeyCode = 9
        var c: CGKeyCode = 8
        var x: CGKeyCode = 7
        /// Tell `onKeys` when ⌘ or V goes down or up. Only on while the guide shows them.
        var reportKeys = false
    }

    private let lock = NSLock()
    private var storedConfig = Config()
    var config: Config {
        get { lock.withLock { storedConfig } }
        set { lock.withLock { storedConfig = newValue } }
    }

    // Only touched on the tap's thread.
    private(set) var state = State.idle
    private var vIsDown = false
    private var swallowNextVUp = false
    private var holdTimer: Timer?
    private var reported = KeyPractice.Keys()
    /// Whether the last event was reported. Keys that changed while reporting was off
    /// were never seen, so `reported` starts over when it comes back on.
    private var isReporting = false

    // Only touched on the main thread.
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?

    /// These run on the main thread.
    var onOpenPicker: () -> Void = {}
    var onMove: (Int) -> Void = { _ in }
    var onSelect: (Int) -> Void = { _ in }
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}
    /// ⌘C or ⌘X was pressed (always passed through untouched).
    var onCopyKey: () -> Void = {}
    /// ⌘ or V went down or up, see `Config.reportKeys`.
    var onKeys: (KeyPractice.Keys) -> Void = { _ in }

    // Replaced in tests.
    var sendPaste: () -> Void = { Paster.sendPasteKeystroke() }
    var sendKey: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    var runOnMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    var commandIsDown: () -> Bool = { CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) }
    var secureInputIsOn: () -> Bool = { IsSecureEventInputEnabled() }
    var pastedJustNow: () -> Bool = { Paster.sentPasteJustNow }

    var isRunning: Bool { tap != nil }

    /// Needs Accessibility permission. Returns false if macOS refuses the event tap.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let interceptor = Unmanaged<KeyInterceptor>.fromOpaque(refcon).takeUnretainedValue()
            return interceptor.handle(type: type, event: event) ? Unmanaged.passUnretained(event) : nil
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        tap = port
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            reset()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            ready.signal()
            CFRunLoopRun()
            reset()
        }
        thread.name = "ClipPill keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return true
    }

    /// Takes the tap out completely. Needed when the Accessibility permission is removed
    /// while ClipPill runs: a tap left in place can leave the keyboard stuck.
    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        if let runLoop { CFRunLoopStop(runLoop) }
        self.tap = nil
        runLoop = nil
    }

    private func reset() {
        holdTimer?.invalidate()
        holdTimer = nil
        if state == .picking { main(onCancel) }
        state = .idle
        vIsDown = false
        swallowNextVUp = false
        reported = KeyPractice.Keys()
        if config.reportKeys { main { [onKeys] in onKeys(KeyPractice.Keys()) } }
    }

    /// Returns true to let the event through, false to swallow it.
    func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Key-ups may have been missed while the tap was off; start over.
            reset()
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        if event.getIntegerValueField(.eventSourceUserData) == Paster.syntheticMarker { return true }

        let config = self.config
        let key = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let command = flags.contains(.maskCommand)
        if config.reportKeys {
            if !isReporting { isReporting = true; reported = KeyPractice.Keys() }
            report(type, isV: key == config.v, command: command)
        } else {
            isReporting = false
        }
        if type == .keyDown, state == .idle, command, key == config.c || key == config.x {
            main(onCopyKey)
            return true
        }
        if state == .idle, !config.enabled {
            if type == .keyUp, key == config.v { vIsDown = false; swallowNextVUp = false }
            return true
        }

        let otherModifiers = !flags.intersection([.maskShift, .maskAlternate, .maskControl]).isEmpty
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        switch type {
        case .keyDown:
            if state == .idle, key == config.v {
                // ⌘ was let go first and V is still held from the paste: its repeats must not
                // end up as "vvv" in the text. A fresh press means the key-up was missed.
                if isRepeat, swallowNextVUp { return false }
                if !isRepeat { swallowNextVUp = false }
            }
            if state == .picking, !command {
                // ⌘ was let go without ClipPill seeing it (for example a password box took
                // over the keyboard). Never eat what is typed after that.
                endPicking()
                main(onCancel)
                return true
            }
            switch state {
            case .idle:
                guard key == config.v, command, !otherModifiers, !isRepeat else { return true }
                // Another keyboard tool may re-send ClipPill's own ⌘V without its marker.
                // Holding that back again would paste forever.
                if pastedJustNow() { return true }
                vIsDown = true
                state = .pending
                startHoldTimer(config.holdDelay)
                return false
            case .pending:
                if key == config.v, command { return false }
                // Another key while ⌘V is held back: paste first, then send this key, so
                // they arrive in the order they were typed.
                finishQuickPaste()
                if let copy = event.copy() {
                    copy.setIntegerValueField(.eventSourceUserData, value: Paster.syntheticMarker)
                    afterCallback { [sendKey] in sendKey(copy) }
                }
                return false
            case .picking:
                switch key {
                case config.v:
                    if !isRepeat {
                        vIsDown = true
                        let delta = flags.contains(.maskShift) ? -1 : 1
                        main { [onMove] in onMove(delta) }
                    }
                case KeyCodes.upArrow: main { [onMove] in onMove(-1) }
                case KeyCodes.downArrow: main { [onMove] in onMove(1) }
                case KeyCodes.escape: endPicking(); main(onCancel)
                case KeyCodes.returnKey: endPicking(); main(onConfirm)
                default:
                    if let index = KeyCodes.numbers[key] { endPicking(); main { [onSelect] in onSelect(index) } }
                }
                return false
            }

        case .keyUp:
            guard key == config.v else { return true }
            vIsDown = false
            switch state {
            case .pending:
                finishQuickPaste()
                return false
            case .picking:
                return false
            case .idle:
                if swallowNextVUp { swallowNextVUp = false; return false }
                return true
            }

        case .flagsChanged:
            if !command {
                if state == .pending {
                    finishQuickPaste()
                } else if state == .picking {
                    endPicking()
                    main(onConfirm)
                }
            }
            return true

        default:
            return true
        }
    }

    private func report(_ type: CGEventType, isV: Bool, command: Bool) {
        var keys = reported
        keys.command = command
        if isV, type == .keyDown { keys.v = true }
        if isV, type == .keyUp { keys.v = false }
        guard keys != reported else { return }
        reported = keys
        main { [onKeys] in onKeys(keys) }
    }

    private func startHoldTimer(_ delay: TimeInterval) {
        holdTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.holdElapsed() }
        RunLoop.current.add(timer, forMode: .common)
        holdTimer = timer
    }

    /// ⌘V has been held long enough to open the picker.
    func holdElapsed() {
        guard state == .pending else { return }
        // ⌘ is already up, or a password box has the keyboard: ClipPill would not see the
        // keys that close the picker, so paste normally instead of opening it.
        guard commandIsDown(), !secureInputIsOn() else {
            finishQuickPaste()
            return
        }
        state = .picking
        main(onOpenPicker)
    }

    private func finishQuickPaste() {
        holdTimer?.invalidate()
        state = .idle
        swallowNextVUp = vIsDown
        afterCallback(sendPaste)
    }

    private func endPicking() {
        state = .idle
        swallowNextVUp = vIsDown
    }

    private func main(_ action: @escaping () -> Void) { runOnMain(action) }

    /// Runs after the current key event has been answered, still on the tap's thread, so a
    /// normal ⌘V is quick even while the rest of ClipPill is busy.
    private func afterCallback(_ action: @escaping () -> Void) {
        let loop = CFRunLoopGetCurrent()
        guard runLoop != nil else { action(); return } // tests
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, action)
        CFRunLoopWakeUp(loop)
    }
}

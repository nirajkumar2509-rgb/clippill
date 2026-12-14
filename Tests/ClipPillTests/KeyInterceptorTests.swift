import AppKit
import Carbon
import Testing
@testable import ClipPill

/// Feeds made-up key events to the hold ⌘V logic. Nothing is typed on the Mac.
@Suite final class KeyInterceptorTests {
    private let keys = KeyInterceptor()
    private var log: [String] = []
    private let v: CGKeyCode = 9, a: CGKeyCode = 0, command: CGKeyCode = 55

    init() {
        keys.runOnMain = { $0() }
        keys.sendPaste = { [unowned self] in log.append("paste") }
        keys.sendKey = { [unowned self] in log.append("key \($0.getIntegerValueField(.keyboardEventKeycode))") }
        keys.commandIsDown = { true }
        keys.secureInputIsOn = { false }
        keys.pastedJustNow = { false }
        keys.onOpenPicker = { [unowned self] in log.append("open") }
        keys.onMove = { [unowned self] in log.append("move \($0)") }
        keys.onSelect = { [unowned self] in log.append("select \($0)") }
        keys.onConfirm = { [unowned self] in log.append("confirm") }
        keys.onCancel = { [unowned self] in log.append("cancel") }
        keys.onCopyKey = { [unowned self] in log.append("copy") }
    }

    /// Sends one event; true means the app in front gets it.
    private func send(_ key: CGKeyCode, _ type: CGEventType, _ flags: CGEventFlags = [], marker: Int64 = 0, isRepeat: Bool = false) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: type == .keyDown)!
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return keys.handle(type: type, event: event)
    }

    private func openPicker() {
        _ = send(v, .keyDown, .maskCommand)
        keys.holdElapsed()
    }

    @Test func quickPressPastesOnce() {
        #expect(!send(v, .keyDown, .maskCommand))
        #expect(!send(v, .keyUp, .maskCommand))
        #expect(log == ["paste"])
        #expect(keys.state == .idle)
    }

    @Test func repeatsWhileHoldingDoNotPaste() {
        _ = send(v, .keyDown, .maskCommand)
        for _ in 0..<5 { #expect(!send(v, .keyDown, .maskCommand, isRepeat: true)) }
        #expect(log.isEmpty)
    }

    @Test func holdMovesAndConfirmsOnRelease() {
        openPicker()
        _ = send(v, .keyUp, .maskCommand)
        _ = send(v, .keyDown, .maskCommand)
        _ = send(v, .keyDown, [.maskCommand, .maskShift])
        #expect(send(command, .flagsChanged))
        #expect(log == ["open", "move 1", "move -1", "confirm"])
        #expect(keys.state == .idle)
    }

    @Test func escapeCancelsAndNumbersPick() {
        openPicker()
        #expect(!send(KeyCodes.escape, .keyDown, .maskCommand))
        openPicker()
        #expect(!send(20, .keyDown, .maskCommand)) // 3
        #expect(log == ["open", "cancel", "open", "select 2"])
    }

    @Test func everythingElsePassesThrough() {
        #expect(send(a, .keyDown))
        #expect(send(v, .keyDown)) // a plain v
        #expect(send(a, .keyDown, .maskCommand))
        #expect(send(v, .keyDown, [.maskCommand, .maskShift])) // paste and match style
        #expect(send(v, .keyDown, [.maskCommand, .maskAlternate]))
        #expect(log.isEmpty)
    }

    @Test func copyKeyIsNoticedButNotSwallowed() {
        #expect(send(8, .keyDown, .maskCommand))
        #expect(log == ["copy"])
    }

    @Test func turnedOffLeavesPasteAlone() {
        keys.config.enabled = false
        #expect(send(v, .keyDown, .maskCommand))
        #expect(send(v, .keyUp, .maskCommand))
        #expect(log.isEmpty)
    }

    @Test func keyTypedRightAfterPasteKeepsItsOrder() {
        _ = send(v, .keyDown, .maskCommand)
        #expect(!send(a, .keyDown))
        #expect(log == ["paste", "key 0"])
    }

    /// ⌘ let go first while V is still held: no "vvv" in the text.
    @Test func heldVAfterPastingTypesNothing() {
        for hold in [false, true] {
            log = []
            _ = send(v, .keyDown, .maskCommand)
            if hold { keys.holdElapsed() }
            #expect(send(command, .flagsChanged))
            #expect(!send(v, .keyDown, isRepeat: true))
            #expect(!send(v, .keyDown, isRepeat: true))
            #expect(!send(v, .keyUp))
            #expect(log == (hold ? ["open", "confirm"] : ["paste"]))
            #expect(send(v, .keyDown)) // typing v again works, also when held
            #expect(send(v, .keyDown, isRepeat: true))
            #expect(send(v, .keyUp))
        }
    }

    @Test func missedVReleaseDoesNotEatTheNextV() {
        _ = send(v, .keyDown, .maskCommand)
        _ = send(command, .flagsChanged) // the key-up of V never arrives
        #expect(send(v, .keyDown))
        #expect(send(v, .keyDown, isRepeat: true))
        #expect(send(v, .keyUp))
    }

    @Test func arrowsReturnAndOtherKeysInThePicker() {
        openPicker()
        #expect(!send(KeyCodes.downArrow, .keyDown, .maskCommand))
        #expect(!send(KeyCodes.upArrow, .keyDown, .maskCommand))
        #expect(!send(a, .keyDown, .maskCommand)) // no Select All while choosing
        #expect(!send(KeyCodes.returnKey, .keyDown, .maskCommand))
        #expect(log == ["open", "move 1", "move -1", "confirm"])
        #expect(send(command, .flagsChanged))
        #expect(log.count == 4) // letting go of ⌘ afterwards doesn't paste again
    }

    @Test func findsVInOtherLayouts() throws {
        func key(_ layout: String, _ modifiers: Int) throws -> CGKeyCode? {
            let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(layout)"] as CFDictionary
            let found = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
            return KeyboardLayout.keyCode(for: "v", modifiers: UInt32(modifiers), in: try #require(found?.first))
        }
        #expect(try key("US", cmdKey) == 9)
        #expect(try key("French", cmdKey) == 9)
        #expect(try key("Dvorak", cmdKey) == 47)
        #expect(try key("DVORAK-QWERTYCMD", cmdKey) == 9)
        #expect(try key("DVORAK-QWERTYCMD", 0) == 47)
    }

    /// ⌘ was released without ClipPill seeing it: typing must not be eaten.
    @Test func missedCommandReleaseNeverEatsTyping() {
        openPicker()
        #expect(send(a, .keyDown))
        #expect(send(v, .keyDown))
        #expect(log == ["open", "cancel"])
        #expect(keys.state == .idle)
    }

    @Test func noPickerInPasswordBoxesOrAfterRelease() {
        keys.secureInputIsOn = { true }
        openPicker()
        #expect(log == ["paste"])
        _ = send(v, .keyUp)
        log = []
        keys.secureInputIsOn = { false }
        keys.commandIsDown = { false }
        openPicker()
        #expect(log == ["paste"])
    }

    @Test func tapTurnedOffBySystemStartsOver() {
        openPicker()
        #expect(send(a, .tapDisabledByTimeout))
        #expect(keys.state == .idle)
        #expect(log == ["open", "cancel"])
        #expect(send(v, .keyUp)) // not swallowed
    }

    @Test func ownPasteIsNeverHeldBackAgain() {
        #expect(send(v, .keyDown, .maskCommand, marker: Paster.syntheticMarker))
        keys.pastedJustNow = { true } // re-sent by another tool without the marker
        #expect(send(v, .keyDown, .maskCommand))
        #expect(log.isEmpty)
    }

    /// The guide only watches the keys: with it showing them, every key gets the same answer
    /// and the same paste, list and copy actions happen.
    @Test func showingKeysInTheGuideChangesNothing() {
        func run(reporting: Bool) -> (log: [String], reports: Int) {
            let keys = KeyInterceptor()
            var log: [String] = [], reports = 0
            keys.runOnMain = { $0() }
            keys.sendPaste = { log.append("paste") }
            keys.sendKey = { log.append("key \($0.getIntegerValueField(.keyboardEventKeycode))") }
            keys.commandIsDown = { true }
            keys.secureInputIsOn = { false }
            keys.pastedJustNow = { false }
            keys.onOpenPicker = { log.append("open") }
            keys.onMove = { log.append("move \($0)") }
            keys.onSelect = { log.append("select \($0)") }
            keys.onConfirm = { log.append("confirm") }
            keys.onCancel = { log.append("cancel") }
            keys.onCopyKey = { log.append("copy") }
            keys.onKeys = { _ in reports += 1 }
            keys.config.reportKeys = reporting
            func send(_ key: CGKeyCode, _ type: CGEventType, _ flags: CGEventFlags = [], isRepeat: Bool = false) {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: type == .keyDown)!
                event.flags = flags
                event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
                let through = keys.handle(type: type, event: event) // may log a paste first
                log.append(through ? "through" : "held")
            }
            let cmd = CGEventFlags.maskCommand
            // A quick ⌘V, with repeats.
            send(command, .flagsChanged, cmd)
            send(v, .keyDown, cmd); send(v, .keyDown, cmd, isRepeat: true); send(v, .keyUp, cmd)
            // Hold, move with V, ⇧V and arrows, let go of ⌘.
            send(v, .keyDown, cmd); keys.holdElapsed(); send(v, .keyUp, cmd)
            send(v, .keyDown, cmd); send(v, .keyUp, cmd); send(v, .keyDown, [.maskCommand, .maskShift])
            send(KeyCodes.downArrow, .keyDown, cmd); send(KeyCodes.upArrow, .keyDown, cmd)
            send(command, .flagsChanged); send(v, .keyUp)
            // Esc, a number, Return, a stray key.
            send(command, .flagsChanged, cmd)
            send(v, .keyDown, cmd); keys.holdElapsed(); send(KeyCodes.escape, .keyDown, cmd); send(v, .keyUp, cmd)
            send(v, .keyDown, cmd); keys.holdElapsed(); send(20, .keyDown, cmd); send(v, .keyUp, cmd)
            send(v, .keyDown, cmd); keys.holdElapsed(); send(a, .keyDown, cmd)
            send(KeyCodes.returnKey, .keyDown, cmd); send(v, .keyUp, cmd)
            // ⌘ let go before V, then ordinary typing, copy, paste and match style.
            send(v, .keyDown, cmd); send(command, .flagsChanged); send(v, .keyDown, isRepeat: true); send(v, .keyUp)
            send(a, .keyDown); send(v, .keyDown); send(v, .keyUp)
            send(command, .flagsChanged, cmd); send(8, .keyDown, cmd); send(7, .keyDown, cmd)
            send(v, .keyDown, [.maskCommand, .maskShift]); send(v, .keyUp, [.maskCommand, .maskShift])
            // A key typed while ⌘V is held back, and the system turning the tap off mid-list.
            send(v, .keyDown, cmd); send(a, .keyDown, cmd); send(v, .keyUp, cmd)
            send(v, .keyDown, cmd); keys.holdElapsed(); send(a, .tapDisabledByTimeout); send(v, .keyUp, cmd)
            send(command, .flagsChanged)
            return (log, reports)
        }
        let watched = run(reporting: true), plain = run(reporting: false)
        #expect(watched.log == plain.log)
        #expect(plain.log.contains("paste") && plain.log.contains("confirm") && plain.log.contains("select 2"))
        #expect(watched.reports > 0 && plain.reports == 0)
    }

    @Test func followsTheKeyboardLayout() {
        keys.config.v = 47 // Dvorak
        #expect(send(v, .keyDown, .maskCommand))
        #expect(!send(47, .keyDown, .maskCommand))
    }
}

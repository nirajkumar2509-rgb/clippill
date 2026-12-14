import AppKit
import Testing
@testable import ClipPill

/// The guide's "Try it" page, driven by made-up key events through the real key logic.
@MainActor
@Suite final class KeyPracticeTests {
    private let keys = KeyInterceptor()
    private let practice = KeyPractice()
    private let v: CGKeyCode = 9, command: CGKeyCode = 55

    init() {
        let practice = self.practice
        keys.runOnMain = { $0() }
        keys.sendPaste = {}
        keys.commandIsDown = { true }
        keys.secureInputIsOn = { false }
        keys.pastedJustNow = { false }
        keys.onOpenPicker = { MainActor.assumeIsolated { practice.listOpened() } }
        keys.onMove = { _ in MainActor.assumeIsolated { practice.moved() } }
        keys.onConfirm = { MainActor.assumeIsolated { practice.picked() } }
        keys.onCancel = { MainActor.assumeIsolated { practice.cancelled() } }
        keys.onKeys = { new in MainActor.assumeIsolated { practice.keysChanged(new) } }
        keys.config.reportKeys = true
        practice.isActive = true
    }

    private func send(_ key: CGKeyCode, _ type: CGEventType, _ flags: CGEventFlags = []) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: type == .keyDown)!
        event.flags = flags
        _ = keys.handle(type: type, event: event)
    }

    private func holdUntilOpen() {
        send(command, .flagsChanged, .maskCommand)
        send(v, .keyDown, .maskCommand)
        keys.holdElapsed()
    }

    @Test func wholeGesture() {
        send(command, .flagsChanged, .maskCommand)
        #expect(practice.keys == .init(command: true, v: false) && practice.line == "Now hold V too.")
        send(v, .keyDown, .maskCommand)
        #expect(practice.keys == .init(command: true, v: true) && practice.stage == .hold)
        #expect(practice.line == "Keep holding…")
        keys.holdElapsed()
        #expect(practice.stage == .letGoOfV)
        send(v, .keyUp, .maskCommand)
        #expect(practice.stage == .tapV && !practice.keys.v)
        send(v, .keyDown, .maskCommand)
        #expect(practice.stage == .letGo && practice.keys.v)
        send(v, .keyUp, .maskCommand)
        send(v, .keyDown, .maskCommand) // moving on is fine
        send(v, .keyUp, .maskCommand)
        #expect(practice.stage == .letGo)
        send(command, .flagsChanged)
        #expect(practice.stage == .pasting && practice.keys == .init())
        practice.textArrived()
        #expect(practice.stage == .done && practice.note == nil)
    }

    @Test func quickPasteSaysHoldLonger() {
        send(command, .flagsChanged, .maskCommand)
        send(v, .keyDown, .maskCommand)
        send(v, .keyUp, .maskCommand)
        practice.textArrived() // the normal paste must not count as done
        #expect(practice.stage == .hold && practice.note == .tooShort)
        holdUntilOpen()
        #expect(practice.note == nil)
    }

    @Test func lettingGoWithoutMovingAsksToTapV() {
        holdUntilOpen()
        send(command, .flagsChanged)
        send(v, .keyUp)
        #expect(practice.stage == .hold && practice.note == .didNotMove)
    }

    @Test func escapeStartsOver() {
        holdUntilOpen()
        send(KeyCodes.escape, .keyDown, .maskCommand)
        #expect(practice.stage == .hold && practice.note == nil)
    }

    @Test func missedPasteStartsOver() {
        holdUntilOpen()
        send(v, .keyUp, .maskCommand)
        send(v, .keyDown, .maskCommand)
        send(v, .keyUp, .maskCommand)
        send(command, .flagsChanged)
        send(command, .flagsChanged, .maskCommand)
        #expect(practice.stage == .hold)
    }

    @Test func nothingIsReportedOutsideThePage() {
        practice.isActive = false
        keys.config.reportKeys = false
        var reports = 0
        keys.onKeys = { _ in reports += 1 }
        holdUntilOpen()
        send(command, .flagsChanged)
        #expect(reports == 0 && practice.stage == .hold && practice.keys == .init())
    }

    /// The guide was closed while ⌘ was down (for example with ⌘W), and ⌘ was let go after.
    /// Opened again, the page must still see ⌘ go down.
    @Test func keysAreSeenWhenTheGuideOpensAgain() {
        send(command, .flagsChanged, .maskCommand)
        practice.isActive = false
        keys.config.reportKeys = false
        send(command, .flagsChanged)
        keys.config.reportKeys = true
        practice.isActive = true
        send(command, .flagsChanged, .maskCommand)
        #expect(practice.keys == .init(command: true, v: false))
    }

    /// The guide ticks a sample off by its text, so each must come out of the store as typed.
    @Test func samplesAreRecognised() {
        func item(_ text: String) -> ClipItem {
            var item = ClipItem(kind: ClipClassifier.isLink(text) ? .link : .text, title: text, contentHash: text)
            item.text = text
            return item
        }
        let items = TryItStep.samples.map(item)
        #expect(Set(TryItStep.samples).count == 3)
        #expect(CopyStep.allCopied(in: items) && !CopyStep.allCopied(in: Array(items.dropLast())))
        #expect(TryItStep.practiceItems(in: items, before: []).count == 3)
    }
}

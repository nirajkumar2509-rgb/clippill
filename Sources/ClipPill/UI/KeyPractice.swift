import SwiftUI

/// Follows the "Try it" page of the guide: which of ⌘ and V are down right now, and how far
/// the hold ⌘V gesture has come. Fed by the same events that drive the real list.
@MainActor
final class KeyPractice: ObservableObject {
    struct Keys: Equatable {
        var command = false
        var v = false
    }

    enum Stage: Equatable {
        case hold      // hold ⌘ and V until the list opens
        case letGoOfV  // the list is open, V is still down
        case tapV      // V is up, ⌘ still down
        case letGo     // moved at least once; letting go of ⌘ pastes
        case pasting   // ⌘ is up, the text is on its way
        case done
    }

    /// What went differently, so the page can say how to fix it.
    enum Note: Equatable { case tooShort, didNotMove }

    @Published private(set) var keys = Keys()
    @Published private(set) var stage = Stage.hold
    @Published private(set) var note: Note?

    /// True while the page is on screen. Keys are only followed then.
    @Published var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            keys = Keys()
            stage = .hold
            note = nil
            onActiveChange(isActive)
        }
    }
    var onActiveChange: (Bool) -> Void = { _ in }

    private var listIsOpen: Bool { [.letGoOfV, .tapV, .letGo].contains(stage) }

    func keysChanged(_ new: Keys) {
        guard isActive else { return }
        let old = keys
        keys = new
        switch stage {
        case .hold:
            // Both were down, but not long enough for the list.
            if old.command, old.v, !(new.command && new.v) { note = .tooShort }
        case .letGoOfV:
            if !new.v { stage = .tapV }
        case .pasting:
            // The text never arrived (for example, the box wasn't selected). Start over.
            if new.command { stage = .hold }
        case .tapV, .letGo, .done:
            break
        }
    }

    func listOpened() {
        guard isActive else { return }
        note = nil
        stage = keys.v ? .letGoOfV : .tapV
    }

    func moved() {
        guard isActive, listIsOpen else { return }
        stage = .letGo
    }

    /// The list closed with a choice. `byNumber` means a number key picked it.
    func picked(byNumber: Bool = false) {
        guard isActive, listIsOpen else { return }
        if stage == .letGo || byNumber {
            stage = .pasting
        } else {
            note = .didNotMove
            stage = .hold
        }
    }

    func cancelled() {
        guard isActive, listIsOpen else { return }
        stage = .hold
    }

    func textArrived() {
        guard isActive, stage == .pasting else { return }
        stage = .done
    }
}

/// The two keys as they are on the keyboard right now, one line that says what to do next,
/// the gesture in three steps, and a box to try it in. The list opens below the box, so
/// everything to read stays in view. Greys only, like the rest of the app.
struct HoldPractice: View {
    @ObservedObject var practice: KeyPractice
    let holdDelay: TimeInterval
    @Binding var typed: String
    var boxFocused: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 10) {
                BigKey(label: "⌘", isDown: practice.keys.command)
                BigKey(label: "V", isDown: practice.keys.v, fillsOver: isHolding ? holdDelay : nil)
                Text(practice.line)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 10)
            }
            .frame(height: 60)

            HStack(spacing: 0) {
                StepLabel(number: 1, text: "Hold ⌘V", state: state(of: 1))
                Spacer()
                StepLabel(number: 2, text: "Tap V", state: state(of: 2))
                Spacer()
                StepLabel(number: 3, text: "Let go of ⌘", state: state(of: 3))
            }

            PracticeBox(typed: $typed, focused: boxFocused)
        }
        .frame(width: 380, alignment: .leading)
        .onChange(of: typed) { _, text in
            if !text.isEmpty { practice.textArrived() }
        }
        .onChange(of: practice.stage) { old, _ in
            if old == .hold || old == .done { typed = "" } // the list opened: a fresh try
        }
    }

    /// Both keys are down and the list hasn't opened yet.
    private var isHolding: Bool { practice.stage == .hold && practice.keys == .init(command: true, v: true) }

    private func state(of step: Int) -> StepLabel.State {
        let current: Int
        switch practice.stage {
        case .hold: current = 1
        case .letGoOfV, .tapV: current = 2
        case .letGo, .pasting: current = 3
        case .done: current = 4
        }
        return step < current ? .done : step == current ? .current : .upcoming
    }
}

extension KeyPractice {
    /// What to do next, in one short sentence.
    var line: String {
        switch stage {
        case .hold:
            if keys.command, keys.v { return "Keep holding…" }
            if keys.command { return "Now hold V too." }
            switch note {
            case .tooShort: return "Too quick. Hold V a little longer."
            case .didNotMove: return "Pasted the first one. Try tapping V before you let go."
            case nil: return "Hold ⌘, then hold V."
            }
        case .letGoOfV: return "Let go of V, keep ⌘ down."
        case .tapV, .letGo: return "Tap V to move. Let go of ⌘ to paste."
        case .pasting: return ""
        case .done: return "Done. Press ⌥V to see all your copies."
        }
    }
}

/// A text box without the blue ring, so the keys stay the loudest thing on the page.
struct PracticeBox: View {
    @Binding var typed: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        TextField("Paste here", text: $typed)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .tint(.primary)
            .focused(focused)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(shape.fill(Color.primary.opacity(0.03)))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
            .frame(width: 380)
    }
}

private struct StepLabel: View {
    enum State { case upcoming, current, done }

    let number: Int
    let text: String
    let state: State

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: state == .done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.system(size: 13))
                .foregroundStyle(state == .current ? .primary : .secondary)
            ZStack(alignment: .leading) {
                Text(text).fontWeight(.semibold).hidden() // keeps its width when it turns bold
                Text(text).fontWeight(state == .current ? .semibold : .regular)
            }
            .font(.system(size: 12))
            .foregroundStyle(state == .current ? .primary : .secondary)
        }
        .opacity(state == .upcoming ? 0.75 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .done ? "Done" : state == .current ? "Now" : "")
    }
}

/// A keyboard key that goes down when the real one does.
private struct BigKey: View {
    let label: String
    let isDown: Bool
    /// Set while the key is being held for the list: a thin bar fills over this time.
    var fillsOver: TimeInterval?

    @Environment(\.colorScheme) private var scheme
    @State private var filled = false

    private static let size: CGFloat = 48
    /// How far the key stands out, and how much of that is left when it's pressed.
    private static let depth: CGFloat = 2.5, pressedDepth: CGFloat = 0.5

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        ZStack(alignment: .top) {
            shape.fill(side)
                .frame(width: Self.size, height: Self.size)
                .offset(y: Self.depth)
                .shadow(color: .black.opacity(scheme == .dark ? 0.18 : 0.035), radius: 4, y: 3)
            Text(label)
                .font(.system(size: 20, weight: .medium, design: .rounded))
                .foregroundStyle(glyph)
                .frame(width: Self.size, height: Self.size)
                .background(shape.fill(LinearGradient(colors: face, startPoint: .top, endPoint: .bottom)
                    .shadow(.inner(color: .black.opacity(isDown ? (scheme == .dark ? 0.35 : 0.12) : 0), radius: 2, y: 1))))
                .overlay(alignment: .bottomLeading) {
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.primary.opacity(0.06))
                        Rectangle().fill(scheme == .dark ? Self.grey(0xAEAEB2) : Self.grey(0x6E6E73))
                            .frame(width: filled ? Self.size : 0)
                    }
                    .frame(height: 2.5)
                    .opacity(fillsOver == nil ? 0 : 1)
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
                .offset(y: isDown ? Self.depth - Self.pressedDepth : 0)
        }
        .frame(width: Self.size, height: Self.size + Self.depth, alignment: .top)
        .animation(.easeOut(duration: 0.08), value: isDown)
        .onChange(of: fillsOver) { _, time in
            if let time {
                withAnimation(.linear(duration: time)) { filled = true }
            } else {
                filled = false
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "⌘" ? "Command key" : "V key")
        .accessibilityValue(isDown ? "Pressed" : "")
    }

    private var face: [Color] {
        switch (scheme, isDown) {
        case (.dark, false): return [Self.grey(0x48484B), Self.grey(0x404043)]
        case (.dark, true): return [Self.grey(0x2E2E30), Self.grey(0x343436)]
        case (_, false): return [.white, Self.grey(0xF7F7F8)]
        case (_, true): return [Self.grey(0xE1E1E5), Self.grey(0xE9E9EC)]
        }
    }

    private var side: Color { Self.grey(scheme == .dark ? 0x2C2C2E : isDown ? 0xD6D6DA : 0xE6E6EA) }

    private var glyph: Color {
        scheme == .dark ? Self.grey(isDown ? 0xFFFFFF : 0xD1D1D6) : Self.grey(isDown ? 0x1C1C1E : 0x48484A)
    }

    private static func grey(_ hex: Int) -> Color {
        Color(.sRGB, red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

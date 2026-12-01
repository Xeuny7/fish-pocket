#if DEBUG
import SwiftUI
import UIKit

/// Opt-in preview for keyboard tracking and standby in the expanded draft editor.
struct DeskPetPrototype: ViewModifier {
    let focus: FocusState<Bool>.Binding

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touching = false
    @State private var activityRevision = 0
    @State private var key: KeyPosition?
    @State private var sleeping = false
    @State private var observedInput: UITextView?

    private struct IdleInput: Equatable {
        let revision: Int
        let canIdle: Bool
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if ProcessInfo.processInfo.arguments.contains("-dshDeskPetPrototype") {
            preview(content)
        } else {
            content
        }
    }

    private func preview(_ content: Content) -> some View {
        let idle = IdleInput(revision: activityRevision, canIdle: !touching && !reduceMotion && scenePhase == .active)
        return VStack(spacing: 8) {
            if let kitty = BotCharacter.named("kitty") {
                Mark(character: kitty, x: key?.x ?? 0, y: key?.y ?? 0, doze: sleeping ? 1 : 0)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 16)
                    .accessibilityHidden(true)
            }
            content
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touching) { _, touching, _ in
            touching = true
        })
        .onChange(of: touching) { _, _ in interact() }
        .onChange(of: scenePhase) { _, _ in interact() }
        .onChange(of: reduceMotion) { _, _ in interact() }
        .onChange(of: focus.wrappedValue, initial: true) { _, hasFocus in
            observedInput = nil
            guard hasFocus else { return }
            // SwiftUI makes the text view first responder after its focus binding changes.
            DispatchQueue.main.async {
                guard focus.wrappedValue else { return }
                observedInput = UIResponder.focusedTextView
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSTextStorage.didProcessEditingNotification)) { note in
            guard let input = observedInput, input.isFirstResponder,
                  let storage = note.object as? NSTextStorage, storage === input.textStorage,
                  storage.editedMask.contains(.editedCharacters) else { return }
            let key = KeyPosition.edited(in: storage.mutableString, range: storage.editedRange)
            // Read the range now and update the view once TextKit has finished the edit.
            DispatchQueue.main.async { [weak input] in
                guard let input, input === observedInput, input.isFirstResponder else { return }
                interact(key: key)
            }
        }
        .onDisappear { observedInput = nil }
        .task(id: idle) {
            guard idle.canIdle else { return }
            do {
                try await Task.sleep(for: .seconds(10))
                try Task.checkCancellation()
            } catch { return }
            withAnimation(.easeInOut(duration: 0.35)) { sleeping = true }
        }
        .task(id: activityRevision) {
            guard key != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(650))
                try Task.checkCancellation()
            } catch { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { key = nil }
        }
    }

    private func interact(key: KeyPosition? = nil) {
        activityRevision &+= 1
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
            sleeping = false
            self.key = reduceMotion ? nil : key
        }
    }

    private struct Mark: View, Animatable {
        let character: BotCharacter
        var x: Double
        var y: Double
        var doze: Double

        var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
            get { .init(x, .init(y, doze)) }
            set {
                x = newValue.first
                y = newValue.second.first
                doze = newValue.second.second
            }
        }

        var body: some View {
            BotMark(character: character, color: BotInk.color("orange") ?? Palette.secondary, size: 60,
                    inputPose: .init(lookX: x, lookY: y, doze: min(1, max(0, doze))))
        }
    }
}

/// UIKit does not expose system-keyboard touches. Infer a letter from the changed UTF-16 range.
private struct KeyPosition {
    let x: Double
    let y: Double

    // Each offset is the width of the non-letter keys leading that row on the reference keyboard.
    private static let rows = [
        (letters: Array("qwertyuiop".utf16), leadingWidth: 1.5),
        (letters: Array("asdfghjkl".utf16), leadingWidth: 1.75),
        (letters: Array("zxcvbnm".utf16), leadingWidth: 2.25),
    ]

    static func edited(in text: NSString, range: NSRange) -> Self? {
        guard range.length == 1, range.location >= 0, range.location < text.length else { return nil }
        let unit = text.character(at: range.location)
        let lower = (65...90).contains(unit) ? unit + 32 : unit
        for (index, row) in rows.enumerated() {
            guard let column = row.letters.firstIndex(of: lower) else { continue }
            // Facing the user mirrors the keyboard. J sits near the center of this projection.
            let x = (8.5 - (row.leadingWidth + Double(column) + 0.5)) / 8.5
            return Self(x: x, y: 0.30 + Double(index) * 0.18)
        }
        return nil
    }
}
#endif

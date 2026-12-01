#if DEBUG
import SwiftUI

/// Opt-in preview for keyboard tracking and standby in the expanded draft editor.
struct DeskPetPrototype: ViewModifier {
    let draft: String

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touching = false
    @State private var activityRevision = 0
    @State private var key: KeyPosition?
    @State private var sleeping = false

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
        .onChange(of: draft) { previous, next in
            interact(key: KeyPosition.inserted(in: next, after: previous))
        }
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

/// UIKit does not expose system keyboard touch coordinates. Use only inferable single ASCII inserts.
private struct KeyPosition {
    let x: Double
    let y: Double

    private static let rows = [Array("qwertyuiop".utf16), Array("asdfghjkl".utf16), Array("zxcvbnm".utf16)]

    static func inserted(in next: String, after previous: String) -> Self? {
        guard next.utf16.count == previous.utf16.count + 1 else { return nil }
        let prefix = zip(previous.utf16, next.utf16).prefix(while: { $0.0 == $0.1 }).count
        let suffix = next.utf16.dropFirst(prefix)
        guard let unit = suffix.first,
              suffix.dropFirst().elementsEqual(previous.utf16.dropFirst(prefix)) else { return nil }
        let lower = (65...90).contains(unit) ? unit + 32 : unit
        for (row, letters) in rows.enumerated() {
            guard let column = letters.firstIndex(of: lower) else { continue }
            let stagger = [0.0, 0.25, 0.75][row]
            let x = (Double(column) + stagger - 4.5) / 4.5
            return Self(x: x, y: 0.30 + Double(row) * 0.18)
        }
        return nil
    }
}
#endif

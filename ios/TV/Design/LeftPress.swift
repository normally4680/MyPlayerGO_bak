import SwiftUI
import UIKit

extension View {
    /// Left is for what has the focus: a number that gets smaller, a line that goes back.
    /// `onMoveCommand` never hears of it in a page of a tab: the system goes into the sidebar,
    /// also where that is hidden. So there is a place beside it that takes the step and hands
    /// the focus back (`back`). Meanwhile it looks as if it had never gone (`isHeld`).
    func takesLeft(_ isOn: Bool, back: @escaping () -> Void, step: @escaping () -> Void) -> some View { modifier(TakesLeft(isOn: isOn, back: back, step: step)) }
}

extension EnvironmentValues {
    /// The focus is beside it for a moment.
    @Entry var isHeld = false
}

private struct TakesLeft: ViewModifier {
    let isOn: Bool
    let back: () -> Void, step: () -> Void
    @State private var isHeld = false

    func body(content: Content) -> some View {
        content.environment(\.isHeld, isHeld)
            .overlay(alignment: .leading) {
                Place(isOpen: isOn || isHeld) {
                    isHeld = true
                    step()
                    back()
                }
                .frame(width: 24).offset(x: -40)
            }
            .onChange(of: isOn) { _, on in if on { isHeld = false } }
            // Gone elsewhere after all.
            .task(id: isHeld) { if isHeld { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { isHeld = false } } }
    }

    private struct Place: UIViewRepresentable {
        let isOpen: Bool, entered: () -> Void
        func makeUIView(context: Context) -> Spot { Spot() }
        func updateUIView(_ v: Spot, context: Context) { (v.isOpen, v.entered) = (isOpen, entered) }
    }

    private final class Spot: UIView {
        /// Only for who has the focus beside it.
        var isOpen = false
        var entered: () -> Void = {}
        override var canBecomeFocused: Bool { isOpen }
        override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
            super.didUpdateFocus(in: context, with: coordinator)
            if context.nextFocusedView === self { DispatchQueue.main.async { [weak self] in self?.entered() } }
        }
    }
}

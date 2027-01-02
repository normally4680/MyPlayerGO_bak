import SwiftUI

/// Where one is among the suggestions: the line of the one shown fills until the
/// next comes. On to the right from the buttons it has the focus, and left and
/// right go through them.
struct HeroPager: View {
    let count: Int, index: Int
    /// Seconds until the next; 0 while nothing turns by itself.
    let seconds: Double
    let turn: (Int) -> Void
    @State private var isFocused = false

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(.white.opacity(i == index ? 0.3 : 0.4)).frame(width: i == index ? 40 : 8, height: 8)
                    .overlay(alignment: .leading) { if i == index { TurnLine(seconds: seconds).id("\(index) \(seconds)").transition(.opacity) } }
                    .clipShape(.capsule)
            }
        }
        .motion(.glide, value: index)
        .padding(.horizontal, 16).frame(height: 24)
        .background { Capsule().fill(isFocused ? Color.white.opacity(0.26) : .black.opacity(0.32)) }
        .scaleEffect(isFocused ? 1.5 : 1)
        .motion(.quick, value: isFocused)
        // A swipe finds it from further away than its line is high.
        .overlay { PagerFocus(canGoBack: index > 0, turn: turn) { isFocused = $0 }.frame(height: 90) }
        .accessibilityElement().accessibilityLabel(L("home.heroSlide", ["index": index + 1])).accessibilityIdentifier("hero.dots")
    }
}

private struct TurnLine: View {
    let seconds: Double
    @State private var isFull = false
    var body: some View {
        Capsule().fill(.white.opacity(0.95)).frame(width: 40, height: 8)
            .offset(x: seconds == 0 || isFull ? 0 : -40)
            .onAppear { if seconds > 0 { withAnimation(.linear(duration: seconds)) { isFull = true } } }
    }
}

/// Three places beside each other, and the focus lives in the middle one. A step to
/// the side lands on a neighbour, which turns the page and hands the focus back:
/// a step that leads nowhere would open the sidebar. At the first page there is no
/// neighbour at the left: from there it goes back to the buttons.
private struct PagerFocus: UIViewRepresentable {
    let canGoBack: Bool
    let turn: (Int) -> Void
    let changed: (Bool) -> Void

    func makeUIView(context: Context) -> Places { Places() }
    func updateUIView(_ v: Places, context: Context) { (v.back.isOpen, v.turn, v.changed) = (canGoBack, turn, changed) }

    final class Places: UIView {
        final class Spot: UIView {
            var isOpen = true
            /// The sides are there only for who is in the middle.
            var needsMiddle: Spot?
            override var canBecomeFocused: Bool { isOpen && (needsMiddle?.isFocused ?? true) }
        }
        let back = Spot(), middle = Spot(), on = Spot()
        var turn: (Int) -> Void = { _ in }
        var changed: (Bool) -> Void = { _ in }
        private var isIn = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = false
            for v in [back, middle, on] { addSubview(v) }
            (back.needsMiddle, on.needsMiddle) = (middle, middle)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            let w = bounds.width, side: CGFloat = 60
            middle.frame = bounds
            back.frame = CGRect(x: -side - 10, y: 0, width: side, height: bounds.height)
            on.frame = CGRect(x: w + 10, y: 0, width: side, height: bounds.height)
        }

        override var preferredFocusEnvironments: [any UIFocusEnvironment] { [middle] }

        override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
            super.didUpdateFocus(in: context, with: coordinator)
            let now = context.nextFocusedView, isHere = now === back || now === middle || now === on
            if isHere != isIn { isIn = isHere; changed(isHere) }
            guard now === back || now === on else { return }
            turn(now === back ? -1 : 1)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                UIFocusSystem.focusSystem(for: self)?.requestFocusUpdate(to: self)
                UIFocusSystem.focusSystem(for: self)?.updateFocusIfNeeded()
            }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if presses.contains(where: { $0.type == .select }) { turn(1) } else { super.pressesEnded(presses, with: event) }
        }
    }
}

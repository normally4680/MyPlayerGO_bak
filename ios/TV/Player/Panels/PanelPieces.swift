import SwiftUI

/// A row of a panel looks as one of the system's menus: under the focus it is
/// white glass and its words are dark.
struct PanelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : .white.opacity(isEnabled ? 1 : 0.4))
                .padding(.horizontal, 24).padding(.vertical, 11)
                .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
                .background { RoundedRectangle(cornerRadius: 30, style: .continuous).fill(.white).opacity(isFocused ? 1 : 0).shadow(color: .black.opacity(isFocused ? 0.3 : 0), radius: 12, y: 6) }
                .scaleEffect(configuration.isPressed && !Motion.isReduced ? 0.98 : 1)
                .motion(.press, value: configuration.isPressed)
                .motion(.quick, value: isFocused)
        }
    }
}

/// A choice: its name, what it is, a tick.
struct PanelChoice: View {
    let title: String
    var details: [String] = []
    let isOn: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 14) {
                // At the left, as in the system's menus.
                Icon(.check, size: 30).opacity(isOn ? 1 : 0).frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.system(size: 28, weight: isOn ? .semibold : .medium)).lineLimit(2)
                    if !details.isEmpty { Text(verbatim: details.joined(separator: "  ")).font(.tvDetail).monospacedDigit().lineLimit(1).opacity(0.62) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(PanelRowStyle())
        .motion(.quick, value: isOn)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// Leads on, switches something or does it: words at the left, how it stands at the right.
struct PanelRow: View {
    let title: String
    var value = ""
    var leads = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Text(verbatim: title).font(.system(size: 28, weight: .medium)).lineLimit(1).fixedSize(horizontal: value.count < 14, vertical: false)
                Spacer(minLength: 12)
                if !value.isEmpty { Text(verbatim: value).font(.system(size: 27)).monospacedDigit().lineLimit(1).opacity(0.62).contentTransition(.opacity) }
                if leads { Icon(.chevronRight, size: 26).opacity(0.5) }
            }
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// Leads to the next panel, and has the focus again when that one closes.
struct PanelLink: View {
    let title: String
    var value = ""
    let to: PlayerPanel
    @Environment(PlayerRemote.self) private var remote
    @FocusState private var isFocused: Bool
    var body: some View {
        PanelRow(title: title, value: value, leads: true) { remote.open(to) }.focused($isFocused).task { if remote.cameFrom == to { isFocused = true } }
    }
}

struct PanelToggle: View {
    let title: String
    let isOn: Bool
    let set: (Bool) -> Void
    var body: some View { PanelRow(title: title, value: L(isOn ? "common.on" : "common.off")) { withMotion(.quick) { set(!isOn) } }.accessibilityAddTraits(isOn ? .isSelected : []) }
}

/// Left and right change it, a click puts it back.
struct PanelStepper: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    var home = 0.0
    let text: (Double) -> String
    /// Told when the ring comes and goes.
    var held: (Bool) -> Void = { _ in }
    let set: (Double) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        Button { set(home) } label: {
            HStack(spacing: 14) {
                Text(verbatim: title).font(.system(size: 28, weight: .medium)).lineLimit(1)
                Spacer(minLength: 12)
                Icon(.chevronLeft, size: 26).opacity(value > range.lowerBound + step / 2 ? isFocused ? 0.75 : 0.35 : 0.12)
                Text(verbatim: text(value)).font(.system(size: 28, weight: .semibold)).rolling(value).frame(minWidth: 96)
                Icon(.chevronRight, size: 26).opacity(value < range.upperBound - step / 2 ? isFocused ? 0.75 : 0.35 : 0.12)
            }
        }
        .buttonStyle(PanelRowStyle())
        .focused($isFocused)
        .onMoveCommand { d in
            guard d == .left || d == .right else { return }
            let new = ((value + (d == .right ? step : -step)) / step).rounded() * step
            set(min(max(new, range.lowerBound), range.upperBound))
        }
        .onChange(of: isFocused) { _, on in held(on) }
        .accessibilityElement(children: .combine).accessibilityValue(text(value)).accessibilityAddTraits(.isButton)
    }
}

/// A few colours; left and right go through them.
struct PanelColors: View {
    let title: String
    let value: String
    let colors: [String]
    let set: (String) -> Void
    @Namespace private var space

    private var index: Int { colors.firstIndex { $0.caseInsensitiveCompare(value) == .orderedSame } ?? -1 }
    var body: some View {
        Button { step(1, around: true) } label: {
            HStack(spacing: 8) {
                Text(verbatim: title).font(.system(size: 28, weight: .medium)).lineLimit(1)
                Spacer(minLength: 12)
                ForEach(Array(colors.enumerated()), id: \.offset) { n, c in
                    Circle().fill(Color(hex: c)).overlay { Circle().strokeBorder(.black.opacity(0.25), lineWidth: 1) }.frame(width: 32, height: 32).frame(width: 46, height: 46)
                        .overlay { if n == index { Circle().strokeBorder(lineWidth: 3).matchedGeometryEffect(id: "ring", in: space) } }
                }
            }
        }
        .buttonStyle(PanelRowStyle())
        .onMoveCommand { d in if d == .left { step(-1) } else if d == .right { step(1) } }
        .accessibilityElement(children: .combine).accessibilityValue(value).accessibilityAddTraits(.isButton)
    }
    private func step(_ d: Int, around: Bool = false) {
        let n = index + d
        guard colors.indices.contains(n) || around else { return }
        withMotion(.glide) { set(colors[(n + colors.count) % colors.count]) }
    }
}

/// Between groups of rows, with their name if they need one.
struct PanelLine: View {
    var title = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
            if !title.isEmpty { Text(verbatim: title).font(.tvDetail.weight(.semibold)).foregroundStyle(.white.opacity(0.6)) }
        }
        .padding(.horizontal, 24).padding(.vertical, 8)
    }
}

/// How something goes, or what went wrong.
struct PanelNote: View {
    let text: String
    var isError = false
    var isBusy = false
    var body: some View {
        HStack(spacing: 14) {
            if isBusy { ProgressView().controlSize(.small).tint(.white) } else if isError { Icon(.circleAlert, size: 28) }
            Text(verbatim: text).font(.tvCard).monospacedDigit().contentTransition(.opacity).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(isError ? Color(hex: "#FFB86B") : .white.opacity(0.68))
        .padding(.horizontal, 24).padding(.vertical, 8)
    }
}

/// The system's keyboard over the whole screen, and what was typed.
struct PanelField: View {
    let prompt: String
    @Binding var text: String
    var isAddress = false
    let done: () -> Void
    var body: some View {
        TextField(prompt, text: $text)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .keyboardType(isAddress ? .URL : .default)
            .submitLabel(isAddress ? .done : .search)
            .onSubmit(done)
            .padding(.horizontal, 8).padding(.bottom, 10)
    }
}

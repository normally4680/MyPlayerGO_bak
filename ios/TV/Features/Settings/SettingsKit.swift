import CoreImage.CIFilterBuiltins
import SwiftUI

/// What stands at the left of a page of the settings: the page's own picture. Only
/// a row that has an address for the phone puts its code there.
@Observable
final class SettingsSide {
    enum Picture: Hashable {
        case icon(IconName)
        /// An address for the phone's camera.
        case code(String)
    }
    let own: Picture
    fileprivate(set) var picture: Picture
    init(_ p: Picture) { own = p; picture = p }
}

extension EnvironmentValues { @Entry var settingsSide: SettingsSide? }

extension View {
    /// The code at the left while this row has the focus.
    func side(code: String) -> some View { modifier(SideOfRow(picture: .code(code))) }
}

extension View {
    /// The page begins here: a field stands further in than the rows below it,
    /// and the system would begin with one of those.
    /// `holds`: against a menu that closes over the page: it has the focus for up to two seconds more.
    func startsHere(_ on: Bool = true, holds: Bool = false) -> some View { modifier(StartOfPage(isWanted: on, steps: holds ? 5 : 1)) }
}

private struct StartOfPage: ViewModifier {
    let isWanted: Bool
    let steps: Int
    @FocusState private var isOn: Bool
    @State private var hasBegun = false
    func body(content: Content) -> some View {
        content.focused($isOn).onChange(of: isWanted, initial: true) { _, wanted in
            guard wanted else { hasBegun = false; return }
            guard !hasBegun else { return }
            hasBegun = true
            // Not there yet when the page is still coming in.
            Task {
                var held = 0
                for _ in 0..<(steps > 1 ? 125 : 25) {
                    isOn = true
                    try? await Task.sleep(for: .milliseconds(40))
                    held = isOn ? held + 1 : 0
                    if held == steps { return }
                }
            }
        }
    }
}

extension View {
    /// What had the focus may go: a row that was removed, or switched off. Then
    /// the page gets it back; with the focus nowhere 返回 would leave the app.
    func keepsFocus() -> some View { modifier(KeepsFocus()) }
}

private struct KeepsFocus: ViewModifier {
    @FocusState private var isHere: Bool
    func body(content: Content) -> some View {
        content.focused($isHere)
            .whenOpen(id: isHere) {
                guard !isHere else { return }
                // A menu or an alert has it, or it is on its way.
                for _ in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(150))
                    if Task.isCancelled { return }
                    FocusMender.mend()
                }
            }
    }
}

extension EnvironmentValues {
    /// The row the search has led to, by its name.
    @Entry var wantedRow: String?
}

extension View {
    /// The row the search finds under `key`; rows of the kit know it by their title.
    func setting(_ key: String) -> some View { modifier(WantedRow(title: L(key))) }
}

private struct WantedRow: ViewModifier {
    let title: String
    @Environment(\.wantedRow) private var wanted
    func body(content: Content) -> some View {
        content.startsHere(wanted == title)
    }
}

/// A row as the system's settings have it: a long pill, white with the focus.
struct SettingRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }
    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var hasFocus
        @Environment(\.isHeld) private var isHeld
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 33, style: .continuous), isFocused = hasFocus || isHeld
            configuration.label
                .font(.system(size: 29, weight: .medium))
                .foregroundStyle(isFocused ? .black : .white)
                .padding(.horizontal, 30).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
                .background { shape.fill(.white.opacity(0.1)); shape.fill(.white).opacity(isFocused ? 1 : 0) }
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 14, y: 8)
                .scaleEffect(configuration.isPressed ? 0.99 : isFocused && !Motion.isReduced ? 1.012 : 1)
                .motion(.quick, value: isFocused).motion(.press, value: configuration.isPressed)
        }
    }
}

/// Keeps the focus while a page has nothing else for it: with it nowhere 返回
/// would leave the app.
struct FocusHolder: View {
    var body: some View { Color.clear.frame(width: 2, height: 2).focusable().focusEffectDisabled().startsHere().accessibilityHidden(true) }
}

private struct SideOfRow: ViewModifier {
    let picture: SettingsSide.Picture
    @Environment(\.settingsSide) private var side
    @FocusState private var isOn: Bool
    func body(content: Content) -> some View {
        content.focused($isOn).onChange(of: isOn) { _, on in
            guard let side else { return }
            if on { withMotion(.fade) { side.picture = picture } } else if side.picture == picture { withMotion(.fade) { side.picture = side.own } }
        }
    }
}

/// A page in the manner of the system's settings: rows at the right, at the
/// left a quiet picture, or something of the page's own.
struct SettingsFrame<Side: View, Rows: View>: View {
    let title: String
    let picture: SettingsSide.Picture
    /// Hundreds of rows: they are made as they come into sight. A few are all
    /// there from the start, for VoiceOver too.
    let isLong: Bool
    /// The tab's own first page; the others stand on top of it, without the tabs.
    let isFirst: Bool
    let own: Side
    @ViewBuilder let rows: Rows
    @State private var side: SettingsSide
    @Environment(Router.self) private var router

    init(_ title: String, _ picture: SettingsSide.Picture, isLong: Bool = false, isFirst: Bool = false, @ViewBuilder side own: () -> Side, @ViewBuilder rows: () -> Rows) {
        (self.title, self.picture, self.isLong, self.isFirst, self.own, self.rows) = (title, picture, isLong, isFirst, own(), rows())
        _side = State(initialValue: SettingsSide(picture))
    }

    var body: some View {
        Group { if isFirst { page } else { page.padding(.horizontal, Measure.side).opened() } }
            .keepsFocus()
            .environment(\.settingsSide, side)
            .environment(\.wantedRow, router.settingsFocus.map { L($0) })
            .task(id: router.settingsFocus) {
                guard router.settingsFocus != nil else { return }
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { router.settingsFocus = nil }
            }
    }

    private var page: some View {
        HStack(spacing: 120) {
            Group { if Side.self == EmptyView.self { SidePicture(picture: side.picture) } else { own } }
                .frame(width: 760).frame(maxHeight: .infinity)
            ScrollView { Group { if isLong { LazyVStack(alignment: .leading, spacing: 14) { rows } } else { VStack(alignment: .leading, spacing: 14) { rows } } }.frame(maxWidth: .infinity, alignment: .leading) }
                .scrollClipDisabled().scrollIndicators(.hidden)
                .contentMargins(.top, isFirst ? 28 : 96, for: .scrollContent).contentMargins(.bottom, Measure.bottom, for: .scrollContent)
                .buttonStyle(SettingRowStyle()).menuStyle(.button)
                // Below the tabs the rows run out; they would shine through them.
                .mask {
                    VStack(spacing: 0) { LinearGradient(colors: [isFirst ? .clear : .black, .black], startPoint: .top, endPoint: .bottom).frame(height: 26); Color.black }
                        .padding(.horizontal, -60).padding(.bottom, -200).padding(.top, isFirst ? 0 : -200)
                }
                .focusSection()
        }
        // In the middle and quiet, as the system's.
        .overlay(alignment: .top) {
            if !isFirst { Text(verbatim: title).font(.system(size: 50, weight: .semibold)).foregroundStyle(.white.opacity(0.42)).lineLimit(1).padding(.top, 14).accessibilityAddTraits(.isHeader) }
        }
    }
}

/// Rows that belong together, under a name; they stay the list's own.
struct SetSection<Rows: View>: View {
    let title: String
    @ViewBuilder let rows: Rows
    init(_ title: String = "", @ViewBuilder rows: () -> Rows) { (self.title, self.rows) = (title, rows()) }
    var body: some View {
        if title.isEmpty { Color.clear.frame(height: 6) } else {
            Text(verbatim: title).font(.tvDetail.weight(.semibold)).foregroundStyle(.white.opacity(0.5)).padding(.leading, 28).padding(.top, 22).accessibilityAddTraits(.isHeader)
        }
        rows
    }
}

extension SettingsFrame where Side == EmptyView {
    init(_ title: String, _ picture: SettingsSide.Picture, isLong: Bool = false, isFirst: Bool = false, @ViewBuilder rows: () -> Rows) { self.init(title, picture, isLong: isLong, isFirst: isFirst, side: { EmptyView() }, rows: rows) }
}

struct SidePicture: View {
    let picture: SettingsSide.Picture
    var body: some View {
        ZStack {
            switch picture {
            case .icon(let i): IconTile(icon: i).id(i).transition(.opacity)
            case .code(let s): PhoneCode(address: s).id(s).transition(.opacity)
            }
        }
    }
}

/// A page's sign: one flat plate, as the system's settings have it.
struct IconTile: View {
    let icon: IconName
    var side: CGFloat = 380
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.235, style: .continuous)
        Icon(icon, size: side * 0.42)
            .foregroundStyle(.white.opacity(0.82))
            .frame(width: side, height: side)
            .background { shape.fill(Color(white: 0.27)) }
            .accessibilityHidden(true)
    }
}

/// An address as a QR code: a television has no browser.
struct PhoneCode: View {
    let address: String
    var size: CGFloat = 340
    /// One that nobody would type isn't written out.
    var showsAddress = true

    private static func image(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8); f.correctionLevel = "M"
        guard let o = f.outputImage, let i = CIContext().createCGImage(o, from: o.extent) else { return nil }
        return UIImage(cgImage: i)
    }

    var body: some View {
        VStack(spacing: 28) {
            if let i = Self.image(address) {
                Image(uiImage: i).resizable().interpolation(.none).frame(width: size, height: size).padding(26).background(.white, in: .rect(cornerRadius: 28, style: .continuous))
            }
            if showsAddress { Text(verbatim: address.replacingOccurrences(of: "https://", with: "")).font(.tvDetail).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center) }
        }
        .accessibilityElement().accessibilityLabel(showsAddress ? address : L("tv.phone.title"))
    }
}

// MARK: Rows

/// A name, and what it is set to at the right, in the row's own colours: they
/// turn round under the focus.
struct RowText: View {
    let title: String
    var value = ""
    var isBad = false
    var icon: IconName?
    /// To a page of its own.
    var leads = false
    init(_ title: String, _ value: String = "", isBad: Bool = false, icon: IconName? = nil, leads: Bool = false) { (self.title, self.value, self.isBad, self.icon, self.leads) = (title, value, isBad, icon, leads) }
    var body: some View {
        HStack(spacing: 28) {
            if let icon { RowIcon(icon, size: 34).frame(width: 40, height: 40).opacity(0.85) }
            Text(verbatim: title).foregroundStyle(isBad ? AnyShapeStyle(.bad) : AnyShapeStyle(.primary)).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 0)
            if !value.isEmpty { Text(verbatim: value).foregroundStyle(.secondary).lineLimit(1).monospacedDigit().contentTransition(.opacity) }
            if leads { RowIcon(.chevronRight, size: 28).opacity(0.45) }
        }
    }
}

/// Leads on: to a page of its own, or into a few steps.
struct SetLink: View {
    let title: String
    var value = ""
    var isBad = false
    var icon: IconName?
    let action: () -> Void
    init(_ title: String, _ value: String = "", isBad: Bool = false, icon: IconName? = nil, action: @escaping () -> Void) { (self.title, self.value, self.isBad, self.icon, self.action) = (title, value, isBad, icon, action) }
    var body: some View { Button(action: action) { RowText(title, value, isBad: isBad, icon: icon, leads: true) }.modifier(WantedRow(title: title)) }
}

struct SetToggle: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; _isOn = isOn }
    var body: some View {
        Button { withMotion(.layout) { isOn.toggle() } } label: { RowText(title, L(isOn ? "common.on" : "common.off")) }
            .modifier(WantedRow(title: title)).accessibilityLabel(title).accessibilityValue(L(isOn ? "common.on" : "common.off"))
    }
}

/// A few choices in the system's menu.
struct SetChoice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var icon: IconName?
    init(_ title: String, _ selection: Binding<Value>, _ options: [(Value, String)], icon: IconName? = nil) { self.title = title; _selection = selection; self.options = options; self.icon = icon }
    var body: some View {
        Menu {
            Picker(title, selection: $selection.animation(Motion.layout.animation)) { ForEach(options, id: \.0) { Text(verbatim: $0.1).tag($0.0) } }.pickerStyle(.inline).labelsHidden()
        } label: { RowText(title, options.first { $0.0 == selection }?.1 ?? "", icon: icon) }
            .modifier(WantedRow(title: title)).accessibilityLabel(title).accessibilityValue(options.first { $0.0 == selection }?.1 ?? "")
    }
}

/// A number: left and right change it at once, the middle opens all of them.
struct SetStep: View {
    let title: String
    @Binding var value: Double
    let steps: [Double]
    let format: (Double) -> String
    @FocusState private var isOn: Bool

    init(_ title: String, _ value: Binding<Double>, _ steps: [Double], format: @escaping (Double) -> String) {
        self.title = title; _value = value; self.steps = steps; self.format = format
    }
    init(_ title: String, _ value: Binding<Int>, _ steps: [Int], format: @escaping (Int) -> String) {
        self.init(title, Binding { Double(value.wrappedValue) } set: { value.wrappedValue = Int($0.rounded()) }, steps.map(Double.init)) { format(Int($0.rounded())) }
    }

    /// The steps of a PC may lie between ours. One below zero is no number and stays the last.
    static func among(_ steps: [Double], _ value: Double) -> [Double] {
        if steps.contains(where: { abs($0 - value) < 0.001 }) { return steps }
        let n = steps.firstIndex { $0 > value || $0 < 0 } ?? steps.count
        return Array(steps[..<n]) + [value] + Array(steps[n...])
    }
    private var all: [Double] { Self.among(steps, value) }
    private var index: Int { all.firstIndex { abs($0 - value) < 0.001 } ?? 0 }
    private func step(_ by: Int) { let l = all, i = index + by; if l.indices.contains(i) { withMotion(.quick) { value = l[i] } } }

    var body: some View {
        Menu {
            Picker(title, selection: Binding { index } set: { value = all[$0] }) { ForEach(all.indices, id: \.self) { Text(verbatim: format(all[$0])).tag($0) } }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 28) {
                Text(verbatim: title).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                HStack(spacing: 18) {
                    Icon(.chevronLeft, size: 24).opacity(index == 0 ? 0.2 : isOn ? 1 : 0.45)
                    Text(verbatim: format(value)).rolling(value).frame(minWidth: 90)
                    Icon(.chevronRight, size: 24).opacity(index == all.count - 1 ? 0.2 : isOn ? 1 : 0.45)
                }
                .foregroundStyle(.secondary)
                .motion(.quick, value: isOn)
            }
        }
        .focused($isOn)
        .onMoveCommand { d in if d == .right { step(1) } }
        .takesLeft(isOn) { isOn = true } step: { step(-1) }
        .modifier(WantedRow(title: title)).accessibilityLabel(title).accessibilityValue(format(value))
    }
}

/// A few colours side by side; left and right go through them.
struct SetColor: View {
    let title: String
    @Binding var hex: String
    let colors: [String]
    @FocusState private var isOn: Bool
    init(_ title: String, _ hex: Binding<String>, _ colors: [String]) { self.title = title; _hex = hex; self.colors = colors }

    /// One chosen elsewhere is kept among them.
    private var all: [String] { index(in: colors) == nil && !hex.isEmpty ? colors + [hex] : colors }
    private func index(in l: [String]) -> Int? { l.firstIndex { $0.caseInsensitiveCompare(hex) == .orderedSame } }
    private func step(_ by: Int, wraps: Bool = false) {
        let l = all, i = (index(in: l) ?? 0) + by
        if wraps { withMotion(.glide) { hex = l[(i + l.count) % l.count] } } else if l.indices.contains(i) { withMotion(.glide) { hex = l[i] } }
    }

    var body: some View {
        Button { step(1, wraps: true) } label: {
            HStack(spacing: 28) {
                Text(verbatim: title).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 14) {
                    ForEach(all, id: \.self) { c in
                        let on = c.caseInsensitiveCompare(hex) == .orderedSame
                        Circle().fill(Color(hex: c)).overlay { Circle().strokeBorder(.gray.opacity(0.6), lineWidth: 1.5) }.frame(width: 34, height: 34)
                            .padding(6).overlay { if on { Circle().strokeBorder(.primary, lineWidth: 3) } }
                    }
                }
            }
        }
        .focused($isOn)
        .onMoveCommand { d in if d == .right { step(1) } }
        .takesLeft(isOn) { isOn = true } step: { step(-1) }
        .modifier(WantedRow(title: title)).accessibilityValue(hex)
    }
}

/// A name and a field; the keyboard covers the screen, or the phone types.
struct SetField: View {
    let title: String
    @Binding var text: String
    var prompt = ""
    var isSecret = false
    init(_ title: String, _ text: Binding<String>, prompt: String = "", isSecret: Bool = false) { self.title = title; _text = text; self.prompt = prompt; self.isSecret = isSecret }
    var body: some View {
        HStack(spacing: 32) {
            Text(verbatim: title).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.75).frame(width: 260, alignment: .leading)
            Group { if isSecret { SecureField(prompt.isEmpty ? title : prompt, text: $text) } else { TextField(prompt.isEmpty ? title : prompt, text: $text) } }
                .textInputAutocapitalization(.never).autocorrectionDisabled().modifier(WantedRow(title: title)).accessibilityLabel(title)
        }
        .font(.system(size: 29))
        .padding(.leading, 30).padding(.trailing, 6).padding(.vertical, 5)
        // The plate of the other rows; the field lies in it.
        .background(.white.opacity(0.1), in: .rect(cornerRadius: 33, style: .continuous))
    }
}

/// A row that does something, after a question when `confirm` has one; what
/// went wrong stands below it.
struct SetAction: View {
    let title: String
    var value = ""
    var isDestructive = false
    var confirm: String?
    let work: () async throws -> Void
    @State private var asks = false
    @State private var isBusy = false
    @State private var error: String?
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, value: String = "", isDestructive: Bool = false, confirm: String? = nil, work: @escaping () async throws -> Void) {
        self.title = title; self.value = value; self.isDestructive = isDestructive; self.confirm = confirm; self.work = work
    }

    var body: some View {
        Button { if confirm == nil { run() } else { asks = true } } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 28) {
                    RowText(title, isBusy ? "" : value, isBad: isDestructive && isEnabled)
                    if isBusy { ProgressView().transition(.opacity) }
                }
                if let error { Text(verbatim: error).font(.tvDetail).foregroundStyle(.bad).lineLimit(3).transition(.opacity) }
            }
            .opacity(isEnabled || isBusy ? 1 : 0.4)
        }
        .modifier(WantedRow(title: title))
        .alert(confirm ?? "", isPresented: $asks) {
            Button(title, role: .destructive, action: run)
            Button(L("common.cancel"), role: .cancel) {}
        }
    }

    private func run() {
        guard !isBusy else { return }
        withMotion(.layout) { isBusy = true; error = nil }
        Task {
            do { try await work(); withMotion(.layout) { isBusy = false } } catch {
                withMotion(.layout) { isBusy = false; if !(error is CancellationError) { self.error = error.localizedDescription } }
            }
        }
    }
}

/// Something in an order: what can be done with it is in the menu of its row.
struct SetMoving<Extra: View>: View {
    let title: String
    var value = ""
    let index: Int, count: Int
    let move: (Int) -> Void
    @ViewBuilder let extra: Extra
    var body: some View {
        Menu {
            if index > 0 { Button { withMotion(.layout) { move(-1) } } label: { Label(L("settings.move.up"), icon: .arrowUp) } }
            if index < count - 1 { Button { withMotion(.layout) { move(1) } } label: { Label(L("settings.move.down"), icon: .arrowDown) } }
            extra
        } label: { RowText(title, value) }
            .accessibilityLabel(title).accessibilityValue(value)
    }
}

extension Array {
    /// One place on or back.
    mutating func shift(_ i: Int, by d: Int) { if indices.contains(i), indices.contains(i + d) { swapAt(i, i + d) } }
}

extension Router {
    static let languageRow = "settings.general.languageLabel"

    /// A setting the search has found: its page, with the focus on the row.
    func openSetting(_ page: SettingsPage, _ key: String) {
        settingsFocus = key
        // It stands on the first page.
        if key == Self.languageRow { go(.settings) } else { go(.settings, .settings(page)) }
    }
}

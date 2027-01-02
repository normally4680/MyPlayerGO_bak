import SwiftUI

/// 欢迎引导 for the remote: the language, where the films come from, done.
/// 返回 goes a step back; from the first one it leaves the app, as everywhere.
struct GuideView: View {
    enum Step: Int, CaseIterable { case welcome, sources, done }
    @Environment(AppModel.self) private var model
    @State private var step = Step.welcome
    @State private var flow: Flow?
    @State private var isThere = false
    /// What there was before something was added.
    @State private var had = ""
    /// The card that opened the steps.
    @State private var left = ""
    @FocusState private var focus: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            scenery
            ZStack(alignment: .bottomLeading) {
                switch step {
                case .welcome: welcome.transition(.opacity)
                case .sources: sources.transition(.opacity)
                case .done: done.transition(.opacity)
                }
            }
            .padding(.horizontal, 120).padding(.bottom, 130)
            .opacity(isThere ? 1 : 0).offset(y: isThere || Motion.isReduced ? 0 : 24)
            // What lies under the steps mustn't get the focus when a keyboard goes away there.
            .disabled(flow != nil)
            dots
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .onAppear { withAnimation(Motion.isReduced ? Motion.fade.animation : .smooth(duration: 0.9).delay(0.15)) { isThere = true } }
        .onExitCommand(perform: exit)
        .fullScreenCover(item: $flow, onDismiss: { settle(has != had ? "next" : left) }) { FlowView(flow: $0).tvLook(model) }
        .onChange(of: flow) { _, f in if let f { had = has; left = f == .signIn ? "account" : "server" } }
        // A phone did it.
        .onChange(of: has) { if step == .sources, flow == nil { settle("next") } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("guide")
    }

    private var has: String { (model.account?.id ?? "") + "|\(model.servers.count)" }

    /// A picture from edge to edge, dark where the words stand; it comes nearer
    /// from step to step.
    private var scenery: some View {
        ZStack {
            Color.canvas
            Image("Landscape").resizable().aspectRatio(contentMode: .fill)
                .scaleEffect(Motion.isReduced ? 1 : 1.02 + Double(step.rawValue) * 0.05, anchor: .init(x: 0.7, y: 0.25))
                .animation(Motion.isReduced ? nil : .smooth(duration: 1.4), value: step)
            LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0), .init(color: .black.opacity(0.3), location: 0.35), .init(color: .black.opacity(0.88), location: 1)], startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .leading, endPoint: .init(x: 0.75, y: 0.5))
        }
        .ignoresSafeArea().accessibilityHidden(true)
    }

    private var dots: some View {
        HStack(spacing: 14) {
            ForEach(Step.allCases, id: \.self) { s in Capsule().fill(.white.opacity(s == step ? 1 : 0.35)).frame(width: s == step ? 40 : 12, height: 12) }
        }
        .motion(.glide, value: step)
        .frame(maxWidth: .infinity).padding(.bottom, 60).accessibilityHidden(true)
    }

    private func words(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(verbatim: title).font(.system(size: 92, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
            if !line.isEmpty { Text(verbatim: line).font(.system(size: 36)).foregroundStyle(.white.opacity(0.75)).lineLimit(2).frame(maxWidth: 1200, alignment: .leading) }
        }
        .contentTransition(.opacity)
        .shadow(color: .black.opacity(0.3), radius: 12)
    }

    // MARK: Steps

    /// The language in its own words: the page speaks it as soon as it has the focus.
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 44) {
            Image("Brand").resizable().frame(width: 150, height: 150).clipShape(.rect(cornerRadius: 34, style: .continuous)).accessibilityHidden(true)
            words("MyPlayerGO", "")
            HStack(spacing: 36) {
                ForEach(Language.Code.allCases) { l in
                    Button { speak(l); go(.sources) } label: { Text(verbatim: l.name).frame(minWidth: 260) }.focused($focus, equals: l.rawValue).accessibilityIdentifier("guide.\(l.rawValue)")
                }
            }
            .focusSection()
        }
        .defaultFocus($focus, Language.shared.code.rawValue, priority: .userInitiated)
        .onChange(of: focus) { _, f in if step == .welcome, let l = f.flatMap(Language.Code.init) { speak(l) } }
    }

    private func speak(_ l: Language.Code) {
        guard Language.shared.code != l || model.settings.language != l.rawValue else { return }
        withMotion(.fade) { model.settings.language = l.rawValue }
    }

    private var sources: some View {
        let has = !model.servers.isEmpty || model.account != nil
        return VStack(alignment: .leading, spacing: 52) {
            words(L("tv.guide.sources"), "")
            HStack(alignment: .top, spacing: 40) {
                if let me = model.account {
                    card(L("tv.guide.account"), me.shownName, done: true) { Avatar(profile: me, size: 84) } action: { settle("next") }.focused($focus, equals: "account")
                } else {
                    card(L("account.signIn"), "") { Icon(.cloud, size: 72) } action: { flow = .signIn }.focused($focus, equals: "account").accessibilityIdentifier("guide.signIn")
                }
                card(L(model.servers.isEmpty ? "onboarding.addServer" : "onboarding.addAnother"), model.servers.map(\.displayName).joined(separator: L("common.listSep")), done: !model.servers.isEmpty) { Icon(.server, size: 72) } action: { flow = .addServer }
                    .focused($focus, equals: "server").accessibilityIdentifier("guide.addServer")
            }
            .buttonStyle(.card).focusSection()
            .frame(maxWidth: .infinity, alignment: .leading)
            // Beside them and on the same line, only higher: a code wants to be large.
            .overlay(alignment: .bottomTrailing) {
                PhoneSetup().padding(.vertical, 34).frame(width: 470).background { Rectangle().fill(.ultraThinMaterial) }.clipShape(.rect(cornerRadius: Measure.radius, style: .continuous))
            }
            Button { go(.done) } label: { Text(L(has ? "onboarding.continue" : "onboarding.later")).frame(minWidth: 260) }.focused($focus, equals: "next").accessibilityIdentifier("guide.next").focusSection()
        }
        .defaultFocus($focus, has ? "next" : "account", priority: .userInitiated)
        .motion(.layout, value: has)
    }

    private func card(_ title: String, _ detail: String, done: Bool = false, @ViewBuilder mark: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    mark().foregroundStyle(.white).frame(height: 84)
                    Spacer()
                    if done { Icon(.check, size: 28).foregroundStyle(.black).frame(width: 46, height: 46).background(.white, in: .circle).transition(.opacity) }
                }
                Spacer(minLength: 0)
                Text(verbatim: title).font(.tvRow).foregroundStyle(.white).lineLimit(1)
                if !detail.isEmpty { Text(verbatim: detail).font(.tvDetail).foregroundStyle(.white.opacity(0.65)).lineLimit(2).multilineTextAlignment(.leading) }
            }
            .padding(34).frame(width: 560, height: 300, alignment: .leading)
            .background { Rectangle().fill(.ultraThinMaterial) }
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 44) {
            if let me = model.account { Avatar(profile: me, size: 150) } else { Icon(.check, size: 84).foregroundStyle(.white).frame(width: 150, height: 150).background(.white.opacity(0.18), in: .circle) }
            words(L("onboarding.doneTitle"), model.account?.shownName ?? "")
            Button { Guide.shared.finish(model) } label: { Text(L("onboarding.finish")).frame(minWidth: 260) }.focused($focus, equals: "finish").accessibilityIdentifier("guide.finish")
        }
        .defaultFocus($focus, "finish", priority: .userInitiated)
        // The app isn't made behind it yet: its sidebar would take the focus away from here.
    }

    // MARK: Going

    private func go(_ s: Step) {
        withMotion(.fade) { step = s }
        settle(s == .sources ? (model.servers.isEmpty && model.account == nil ? "account" : "next") : s == .done ? "finish" : Language.shared.code.rawValue)
    }

    /// The new page has to be there before something on it can have the focus.
    private func settle(_ id: String) { Task { try? await Task.sleep(for: .milliseconds(60)); focus = id } }

    /// nil: the system's own way, out of the app.
    private var exit: (() -> Void)? { step == .welcome && !Guide.shared.isReopened ? nil : { back() } }

    private func back() {
        if let s = Step(rawValue: step.rawValue - 1) { go(s) } else { Guide.shared.finish(model) }
    }
}

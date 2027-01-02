import Observation
import SwiftUI

/// 用手机设置: a phone reads the code on the screen and adds servers, or signs in to an
/// account, by a page this television serves in the home network (`internal/phonelink`).
/// One way more beside the remote, never instead of it.
@Observable
final class PhoneLink {
    static let shared = PhoneLink()

    /// What the code says; nil while it is being made.
    private(set) var address: String?
    /// Why there is none: no network at home.
    private(set) var trouble: String?
    private(set) var news: API.PhoneNews?
    /// Grows with every sign-in: a page that waits for one goes.
    private(set) var signIns = 0

    @ObservationIgnored private var showing = 0
    @ObservationIgnored private var listening: Task<Void, Never>?

    func show() {
        showing += 1
        listen()
        if showing == 1 { news = nil }
        Task { await open() }
    }

    /// A phone that is in the middle of something may go on for a while.
    func hide() {
        showing = max(0, showing - 1)
        if showing == 0 { Task { try? await Backend.shared.hostPhoneLeave() } }
    }

    /// The system may have taken the connection away while the app slept.
    func comeBack() { if showing > 0 { Task { await open() } } }

    private func open() async {
        #if DEBUG
        if CommandLine.arguments.contains("-alone") { try? await Backend.shared.hostPhoneLab() }
        #endif
        do {
            let c = try await Backend.shared.hostPhoneOpen(UIDevice.current.name)
            withMotion(.fade) { address = c.address; trouble = nil }
            #if DEBUG
            if let to = ProcessInfo.processInfo.environment["MPG_PHONE_CODE"] { try? c.address.write(toFile: to, atomically: true, encoding: .utf8) }
            #endif
        } catch { withMotion(.fade) { address = nil; trouble = error.localizedDescription } }
    }

    private func listen() {
        guard listening == nil else { return }
        let all = Backend.shared.events(API.Events.phoneNews)
        listening = Task { [weak self] in for await n in all { await self?.take(n) } }
    }

    private func take(_ n: API.PhoneNews) async {
        let model = AppModel.shared
        switch n.phase {
        // What was changed here a moment ago is kept before anything changes there.
        case "here": await model.saveNow()
        case "added":
            await model.refresh()
            if showing == 0 { Toast.show(L("tv.phone.added", ["name": n.name]), icon: .check) }
        case "signedIn":
            await model.refresh()
            await model.refreshLive()
            signIns += 1
            Toast.show(L("tv.phone.signedIn", ["name": n.name]), icon: .check)
        default: break
        }
        withMotion(.fade) { news = n }
    }
}

/// The code, what it is for, and how the phone gets on.
struct PhoneSetup: View {
    var size: CGFloat = 300
    private let link = PhoneLink.shared
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 26) {
            ZStack {
                if let a = link.address { PhoneCode(address: a, size: size, showsAddress: false).transition(.opacity) } else {
                    RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white.opacity(0.08)).frame(width: size + 52, height: size + 52)
                        .overlay { if link.trouble == nil { ProgressView() } else { Icon(.circleAlert, size: 70).foregroundStyle(.white.opacity(0.5)) } }
                }
            }
            // One line: what it is for, then how it goes.
            Group { if let t = link.trouble { Text(verbatim: t) } else { said } }
                .font(.tvRow).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.75).multilineTextAlignment(.center)
        }
        .frame(width: size + 120)
        .accessibilityElement(children: .combine).accessibilityIdentifier("phone.setup")
        .whenOpen { begin() }
        .onCovered { end() }
    }

    private func begin() { if !isShown { isShown = true; link.show() } }
    private func end() { if isShown { isShown = false; link.hide() } }

    @ViewBuilder private var said: some View {
        let n = link.news, who = n?.name ?? ""
        ZStack {
            switch n?.phase {
            // The iPhone app shows the same number beside this television's name.
            case "here": Text(verbatim: [L("tv.phone.here"), n?.check ?? ""].filter { !$0.isEmpty }.joined(separator: "  "))
            case "testing": Text(L("tv.phone.testing", ["name": who]))
            case "added": Text(L("tv.phone.added", ["name": who])).foregroundStyle(.ok)
            case "signedIn": Text(L("tv.phone.signedIn", ["name": who])).foregroundStyle(.ok)
            case "failed": Text(verbatim: [n?.name ?? "", n?.error ?? ""].filter { !$0.isEmpty }.joined(separator: "  ")).foregroundStyle(.bad)
            default: Text(L("tv.phone.title"))
            }
        }
        .id((n?.phase ?? "") + (n?.name ?? "")).transition(.opacity)
    }
}

import SwiftUI

/// Who the account is: picture, name, signature; a new one also its 用户名,
/// fixed afterwards, and what it starts from.
struct AccountEditor: View {
    enum Mode { case create, add, edit }
    let mode: Mode
    /// The empty sync folder it is made in.
    var cloudAt: API.LocalProfile?
    @Environment(AppModel.self) private var model
    @Environment(\.endFlow) private var end
    @State private var draft = API.LocalProfile()
    /// The username follows the name until it is typed in.
    @State private var typedUsername = false
    @State private var copies = true

    private var username: String { AccountText.username(draft.username.isEmpty ? draft.name : draft.username) }

    var body: some View {
        SettingsFrame(L(mode == .edit ? "account.editTitle" : mode == .add ? "account.addTitle" : "account.createTitle"), .icon(.userRound)) {
            VStack(spacing: 28) {
                Avatar(profile: draft, size: 280).motion(.quick, value: draft.emoji).motion(.quick, value: draft.avatar).motion(.quick, value: draft.initials)
                Text(verbatim: draft.name.isEmpty ? " " : draft.name).font(.tvPage).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
            }
        } rows: {
            SetSection {
                SetField(L("account.displayName"), $draft.name, prompt: L("account.namePlaceholder")).startsHere().accessibilityIdentifier("account.name")
                if mode != .edit {
                    SetLink(L("account.randomOne")) { shuffle() }.accessibilityIdentifier("account.shuffle")
                    SetField(L("account.accountUsername"), Binding { draft.username } set: { draft.username = $0; typedUsername = true }).accessibilityIdentifier("account.username")
                }
                SetField(L("account.signature"), $draft.signature, prompt: L("common.optional"))
                    .onChange(of: draft.signature) { _, s in if s.count > 30 { draft.signature = String(s.prefix(30)) } }
            }
            SetSection(L("account.emoji")) { Faces(draft: $draft) }
            if mode == .add {
                SetSection { SetChoice(L("account.startFrom"), $copies, [(true, L("account.copyPrefs")), (false, L("account.fresh"))]) }
            }
            SetSection { SetAction(L("common.save"), work: save).disabled(username.isEmpty).accessibilityIdentifier("account.save") }
        }
        .onAppear(perform: begin)
        .onChange(of: draft.name) { _, n in
            if mode != .edit, !typedUsername { draft.username = AccountText.username(n) }
            draft.initials = String(n.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
        }
    }

    private func begin() {
        guard draft == API.LocalProfile() else { return }
        let r = AccountText.random(), me = model.profile ?? API.LocalProfile()
        switch mode {
        case .edit: draft = me
        case .create:
            draft = me
            if me.isUnnamed { draft.name = r.name }
            if me.emoji.isEmpty, me.avatar.isEmpty { draft.emoji = r.emoji }
            draft.username = AccountText.username(draft.name)
        case .add: (draft.name, draft.emoji, draft.username) = (r.name, r.emoji, AccountText.username(r.name))
        }
        draft.initials = String(draft.name.prefix(1)).uppercased()
    }

    private func shuffle() {
        let r = AccountText.random()
        withMotion(.quick) {
            draft.name = r.name
            if draft.avatar.isEmpty { draft.emoji = r.emoji }
        }
    }

    private func save() async throws {
        var p = draft
        p.name = p.name.trimmingCharacters(in: .whitespaces)
        if p.name.isEmpty { p.name = AccountText.random().name }
        p.username = username
        if mode == .edit {
            try await Accounts.shared.update { ($0.name, $0.emoji, $0.avatar, $0.signature) = (p.name, p.emoji, p.avatar, p.signature) }
        } else {
            try await Accounts.shared.create(p, isFirst: mode == .create, copiesSettings: copies)
            // Should syncing fail, the account stays, a local one for now.
            if let at = cloudAt {
                do { model.receive(try await Backend.shared.accountCloudEnable(at, mode: "new", username: "")) } catch { Toast.error(L("account.createdNoSync", ["reason": error.localizedDescription])) }
            }
        }
        end()
    }
}

/// The pictures to choose from, and the letter of the name.
private struct Faces: View {
    @Binding var draft: API.LocalProfile
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6), spacing: 14) {
            face("") { Text(verbatim: draft.initials.isEmpty ? "A" : draft.initials).font(.system(size: 38, weight: .semibold)) }
            ForEach(AccountText.emoji, id: \.self) { e in face(e) { Text(verbatim: e).font(.system(size: 46)) } }
        }
        .buttonStyle(.borderless).buttonBorderShape(.circle)
        .padding(.vertical, 14)
        
        .focusSection()
    }

    private func face(_ e: String, @ViewBuilder _ label: () -> some View) -> some View {
        let on = draft.avatar.isEmpty && draft.emoji == e
        return Button { withMotion(.quick) { draft.emoji = e; draft.avatar = "" } } label: {
            label().frame(width: 92, height: 92).background(.white.opacity(on ? 0.3 : 0.09), in: .circle)
                .overlay { if on { Circle().strokeBorder(.white, lineWidth: 4) } }
                .hoverEffect(.highlight)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("face.\(e.isEmpty ? "letter" : e)")
    }
}

/// 账户密码: set, changed or removed, or given to this device.
struct PasswordPage: View {
    enum Mode: Hashable { case set, change, enter }
    let mode: Mode
    @Environment(AppModel.self) private var model
    @Environment(\.endFlow) private var end
    @State private var current = ""
    @State private var pass = ""
    @State private var again = ""

    private var isReady: Bool { mode == .enter ? !pass.isEmpty : (mode == .set || !current.isEmpty) && !pass.isEmpty && again == pass }

    var body: some View {
        SettingsFrame(L(mode == .set ? "settings.account.passwordSetTitle" : mode == .change ? "settings.account.passwordChangeTitle" : "settings.account.passwordEnterTitle"), .icon(.lock)) {
            VStack(spacing: 50) {
                SidePicture(picture: .icon(.lock))
                // It can't be had back: that has to be known before.
                if mode == .set { Text(L("tv.password.lost")).font(.tvDetail).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).frame(maxWidth: 620) }
            }
        } rows: {
            SetSection {
                if mode == .change { SetField(L("settings.account.passwordCurrent"), $current, isSecret: true).startsHere().accessibilityIdentifier("password.current") }
                if mode == .change { SetField(L("settings.account.passwordNew"), $pass, isSecret: true).accessibilityIdentifier("password.new") } else {
                    SetField(L("settings.account.password"), $pass, isSecret: true).startsHere().accessibilityIdentifier("password.new")
                }
                if mode != .enter { SetField(L("settings.account.passwordAgain"), $again, isSecret: true).accessibilityIdentifier("password.again") }
                if !again.isEmpty, again != pass { Text(L("settings.account.passwordMismatch")).font(.tvDetail).foregroundStyle(.bad) }
            }
            SetSection {
                SetAction(L("common.save")) { try await run(next: pass) }.disabled(!isReady).accessibilityIdentifier("password.save")
                if mode == .change { SetAction(L("settings.account.passwordRemove"), isDestructive: true) { try await run(next: "") }.disabled(current.isEmpty) }
            }
        }
    }

    private func run(next: String) async throws {
        if mode == .enter { try await Backend.shared.accountPasswordEnter(next) } else { try await Backend.shared.accountPasswordSet(current, next: next) }
        await model.refresh()
        (current, pass, again) = ("", "", "")
        end()
    }
}

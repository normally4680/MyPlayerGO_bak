import Observation
import SwiftUI

/// Why a folder on a server is looked for: to sign in to an account it holds,
/// to put this account into one, or into another.
enum CloudPurpose: Hashable {
    case signIn, enable, move
    /// The servers an account can sync through.
    static let kinds = ["WebDAV", "SMB", "SFTP", "NFS", "FTP"]
    var title: String { L(self == .signIn ? "account.signIn" : self == .move ? "account.cloudMoveTitle" : "account.cloudEnableTitle") }
}

/// One folder of a server: the accounts in it, its folders, a new one.
@Observable
final class SyncFolder {
    let server, path: String
    private(set) var listing: Loadable<API.Listing> = .loading
    /// nil: not known yet, or nothing can be kept here.
    private(set) var accounts: [API.RemoteAccount]?
    private(set) var error: String?
    private(set) var isBusy = false
    static let suggested = "MyPlayerGO"

    init(server: String, path: String) { (self.server, self.path) = (server, path) }

    var location: API.LocalProfile { .init(server: server, folder: path) }
    var folders: [API.Entry] { (listing.value?.entries ?? []).filter { $0.media == nil && ["folder", "share"].contains($0.kind) } }
    /// Only the server's shares: nothing can be kept beside them.
    var isShares: Bool { listing.value?.entries.contains { $0.kind == "share" } == true }
    /// Its accounts are still being looked for.
    var isLooking: Bool { listing.value != nil && !isShares && accounts == nil && error == nil }
    var isTop: Bool { path == "/" && !isShares }
    /// The folder an account usually lies in. `isFirst`: the first page of a server.
    func suggestion(isFirst: Bool) -> API.Entry? { isTop || isFirst ? folders.first { $0.name.caseInsensitiveCompare(Self.suggested) == .orderedSame } : nil }

    func load() async {
        if listing.value == nil { listing = .loading }
        do {
            let l = try await Backend.shared.listDirectory(server, path: path)
            withMotion(.fade) { listing = .loaded(l) }
            guard !isShares else { return }
            let found = try await Backend.shared.accountListRemote(location)
            withMotion(.layout) { accounts = found }
        } catch is CancellationError {} catch {
            // The folder is there; only its accounts couldn't be read.
            withMotion(.layout) { if listing.value == nil { listing = .failed(error.localizedDescription) } else { self.error = error.localizedDescription } }
        }
    }

    /// The new folder's path; nil: it couldn't be made, or has no name.
    func make(_ raw: String) async -> String? {
        let clean = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"[\\/:*?"<>|]+"#, with: "", options: .regularExpression)
        guard !clean.isEmpty, !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        let to = (path == "/" ? "" : path) + "/" + clean
        do { try await Backend.shared.serverMakeFolder(server, path: to); return to } catch {
            withMotion(.layout) { self.error = error.localizedDescription }
            return nil
        }
    }

    enum Outcome { case done, conflict(API.RemoteAccount), failed }

    /// The active account goes in here. Never merges on its own: an account of
    /// the same name is asked about.
    func use() async -> Outcome {
        guard !isBusy else { return .failed }
        let model = AppModel.shared, me = model.profile
        if let same = accounts?.first(where: { AccountText.username($0.username).lowercased() == AccountText.username(me?.username ?? "").lowercased() && $0.id != me?.syncId }) { return .conflict(same) }
        withMotion(.quick) { isBusy = true; error = nil }
        defer { withMotion(.quick) { isBusy = false } }
        do {
            model.receive(try await Backend.shared.accountCloudEnable(location, mode: "new", username: ""))
            Haptics.success()
            return .done
        } catch { Haptics.error(); withMotion(.layout) { self.error = error.localizedDescription }; return .failed }
    }
}

/// An account found in a sync folder: signing in to it, or what becomes of this
/// device's account of the same 用户名.
@Observable
final class CloudAccount {
    let account: API.RemoteAccount
    let location: API.LocalProfile
    var password = ""
    /// This device has records of its own: what becomes of them?
    private(set) var asks = false
    /// The answer being carried out ("" the plain sign-in).
    private(set) var busy: String?
    private(set) var error: String?

    init(_ account: API.RemoteAccount, at location: API.LocalProfile) { (self.account, self.location) = (account, location) }

    /// `mode`: "" as it is, "merge" with what is here, "new" beside it. True once signed in.
    func signIn(_ mode: String) async -> Bool {
        await run(mode) { model in
            let r = try await Backend.shared.accountSignIn(self.location, remoteID: self.account.id, pass: self.password, mode: mode)
            if r.ask { withMotion(.layout) { self.asks = true; self.busy = nil }; return false }
            await model.refresh()
            await model.refreshLive()
            self.password = ""
            return true
        }
    }

    /// The active account: merged with this one ("merge"), or beside it under another name ("new").
    func enable(_ mode: String, username: String = "") async -> Bool {
        await run(mode) { model in
            model.receive(try await Backend.shared.accountCloudEnable(self.location, mode: mode, username: mode == "new" ? username : ""))
            return true
        }
    }

    func forgetError() { error = nil }

    private func run(_ mode: String, _ body: (AppModel) async throws -> Bool) async -> Bool {
        guard busy == nil else { return false }
        withMotion(.layout) { busy = mode; error = nil }
        await AppModel.shared.saveNow()
        do {
            guard try await body(.shared) else { return false }
            Haptics.success()
            return true
        } catch {
            Haptics.error()
            withMotion(.layout) { busy = nil; self.error = error.localizedDescription }
            return false
        }
    }
}

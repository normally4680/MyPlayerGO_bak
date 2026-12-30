import SwiftUI

extension API.ScrapeSource {
    /// Its name, or the host of its address.
    var title: String { name.isEmpty ? URL(string: url)?.host() ?? url : name }
}

/// What is asked for in the page of a 自定义刮削源.
struct SourceForm: Equatable {
    var id = "", address = "", token = "", name = ""
    init() {}
    init(_ s: API.ScrapeSource, token: String) { (id, address, self.token, name) = (s.id, s.url, token, s.name) }
    var isReady: Bool { !address.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// 自定义刮削源: servers of the user's own. The backend asks one before it keeps
/// it, and keeps the token on this device only.
extension AppModel {
    func form(ofSource id: String) -> SourceForm {
        settings.scrapeSources.first { $0.id == id }.map { SourceForm($0, token: settings.scrapeTokens[$0.url] ?? "") } ?? SourceForm()
    }

    /// The name the server gives itself.
    func testSource(_ f: SourceForm) async throws -> String {
        do {
            let r = try await Backend.shared.metaSourceTest(f.address, token: f.token)
            return r.name.isEmpty ? L("settings.sources.open") : r.name
        } catch { throw Self.plain(error) }
    }

    func saveSource(_ f: SourceForm) async throws {
        try await changeSources(asksAgain: true) { try await Backend.shared.metaSourceSave(f.id, name: f.name, address: f.address, token: f.token) }
    }

    func removeSource(_ id: String) async throws { try await changeSources { try await Backend.shared.metaSourceRemove(id) } }

    func switchSource(_ id: String, on: Bool) async throws { try await changeSources(asksAgain: on) { try await Backend.shared.metaSourceSwitch(id, on: on) } }

    /// The backend moves one a place forward at a time.
    func orderSources(_ ids: [String]) async throws {
        var now = settings.scrapeSources.map(\.id)
        guard now.sorted() == ids.sorted() else { return }
        try await changeSources {
            for (to, id) in ids.enumerated() {
                while let at = now.firstIndex(of: id), at > to { try await Backend.shared.metaSourceUp(id); now.swapAt(at, at - 1) }
            }
        }
    }

    private func changeSources(asksAgain: Bool = false, _ work: () async throws -> Void) async throws {
        // What was changed a moment ago mustn't be written over what comes now.
        await saveNow()
        do { try await work() } catch { throw Self.plain(error) }
        let now = try await Backend.shared.getState()
        withMotion(.layout) { receive(now) }
        // The backend has forgotten which files nobody knew.
        if asksAgain { MetaStore.shared.forgetAll() }
    }

    /// In words, without Go's.
    private static func plain(_ e: Error) -> Error {
        let t = e.localizedDescription
        func has(_ all: [String]) -> Bool { all.contains { t.localizedCaseInsensitiveContains($0) } }
        if has(["deadline exceeded", "timeout", "timed out"]) { return Backend.Failure(message: L("settings.scrape.errTimeout")) }
        if has(["no such host", "dial tcp", "connection refused", "unreachable", "reset by"]) { return Backend.Failure(message: L("settings.scrape.errConnect")) }
        return e
    }
}

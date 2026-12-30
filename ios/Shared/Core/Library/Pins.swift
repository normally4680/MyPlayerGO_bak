import Foundation

extension API.SidebarPin {
    static func newId(_ n: Int = 0) -> String { "pin-" + String(Int(Date.now.timeIntervalSince1970 * 1000) + n, radix: 36) }
    func isSame(as o: API.SidebarPin) -> Bool { kind == o.kind && serverId == o.serverId && path == o.path }
    var route: Route { kind == "shortcut" ? .shortcut(serverId, path: path) : .folder(server: serverId, path: path) }
}

extension AppModel {
    func isPinned(_ p: API.SidebarPin) -> Bool { pins.contains { $0.isSame(as: p) } }
    func togglePin(_ p: API.SidebarPin) async throws {
        var p = p
        p.id = API.SidebarPin.newId()
        try await savePins(isPinned(p) ? pins.filter { !$0.isSame(as: p) } : pins + [p])
    }
    /// Of a server that was removed there is nothing to open.
    var shownPins: [API.SidebarPin] { pins.filter { p in p.kind == "shortcut" ? shortcuts.contains { $0.id == p.serverId } : server(p.serverId) != nil } }
}

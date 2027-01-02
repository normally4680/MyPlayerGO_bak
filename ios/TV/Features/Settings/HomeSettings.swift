import SwiftUI

/// 主页: how it is put together, and which shelves show in which order.
struct HomeSettings: View {
    @Environment(AppModel.self) private var model
    private let layout = HomeLayout.shared

    var body: some View {
        @Bindable var own = Preferences.shared
        @Bindable var layout = layout
        let all = HomeContent.libraries(model)
        let added = layout.arranged(all.filter { HomeContent.isAdded($0, model) }) { $0.id }
        let rest = all.filter { !HomeContent.isAdded($0, model) }
        SettingsFrame(TVTab.home.title, .icon(.home)) {
            HomeSketch(shelves: added.filter { !layout.hidden.contains($0.id) }.map(\.name) + (layout.hidden.contains("favorites") ? [] : [L("nav.favorites")]))
        } rows: {
            if !model.mediaServers.isEmpty {
                SetSection {
                    SetChoice(L("settings.general.homeStyleLabel"), Binding { own.homeStyle == .media ? .media : .library } set: { own.homeStyle = $0 },
                              [(Preferences.HomeStyle.library, L("home.styles.library")), (.media, L("home.styles.media"))]).accessibilityIdentifier("home.style")
                    if !HomeContent.isMerged, model.mediaServers.count > 1 {
                        SetChoice(L("common.library"), Binding { HomeContent.current(model)?.id ?? "" } set: { layout.server = $0 }, model.mediaServers.map { ($0.id, $0.displayName) }).accessibilityIdentifier("home.server")
                    }
                }
            }
            SetSection(L("tv.shelves")) {
                ForEach(Array(added.enumerated()), id: \.element.id) { i, s in
                    let on = !layout.hidden.contains(s.id)
                    SetMoving(title: name(s), value: L(on ? "common.show" : "common.hide"), index: i, count: added.count) { d in
                        var ids = added.map(\.id)
                        ids.shift(i, by: d)
                        layout.setOrder(ids)
                    } extra: {
                        Button { withMotion(.layout) { layout.setHidden(s.id, on) } } label: { Label(L(on ? "common.hide" : "common.show"), icon: on ? .eyeOff : .eye) }
                        if case .server(let v) = s.source, !HomeContent.isCurrent(v, model) {
                            Button(role: .destructive) { withMotion(.layout) { model.setOnHome(v.serverId, "/" + v.id, false) } } label: { Label(L("menus.removeFromHome"), icon: .circleMinus) }
                        }
                    }
                    .accessibilityIdentifier("home.shelf.\(s.name)")
                }
                let on = !layout.hidden.contains("favorites")
                SetLink(L("nav.favorites"), L(on ? "common.show" : "common.hide")) { withMotion(.layout) { layout.setHidden("favorites", on) } }.accessibilityIdentifier("home.favorites")
            }
            if !rest.isEmpty {
                SetSection(L("home.addable")) {
                    ForEach(rest) { s in
                        Button {
                            guard case .server(let v) = s.source else { return }
                            withMotion(.layout) { layout.setOrder(added.map(\.id) + [s.id]); layout.setHidden(s.id, false); model.setOnHome(v.serverId, "/" + v.id, true) }
                        } label: { HStack { RowText(name(s)); Icon(.circlePlus, size: 32) } }
                    }
                }
            }
        }
        .whenOpen {
            await LibraryStore.shared.load()
            for s in model.mediaServers { await MediaServers.shared.refresh(s.id, olderThan: 300) }
        }
    }

    /// Two servers may both have a 电影.
    private func name(_ s: HomeShelf) -> String { s.place.isEmpty || s.place == s.name ? s.name : L("home.libraryWhere", ["name": s.name, "where": s.place]) }
}

/// The home in small: its shelves in their order.
private struct HomeSketch: View {
    let shelves: [String]
    private struct Row: Identifiable { let id: String }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Capsule().fill(.white.opacity(0.5)).frame(width: 150, height: 14).padding(.top, 44)
            ForEach(shelves.prefix(3).map(Row.init)) { r in
                VStack(alignment: .leading, spacing: 9) {
                    Text(verbatim: r.id).font(.system(size: 23, weight: .semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    HStack(spacing: 10) { ForEach(0..<8, id: \.self) { _ in RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.16)).frame(width: 78, height: 46) } }
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, 34)
        .frame(width: 700, height: 394, alignment: .topLeading)
        .background {
            Image("Landscape").resizable().aspectRatio(contentMode: .fill).overlay { LinearGradient(colors: [.canvas.opacity(0.25), .canvas.opacity(0.85), .canvas], startPoint: .top, endPoint: .bottom) }
        }
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 2) }
        .motion(.layout, value: shelves)
        .accessibilityHidden(true)
    }
}

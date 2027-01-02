import SwiftUI

/// An actor or director: who they are, and what the servers and the folders
/// have of them.
struct PersonScreen: View {
    @State private var model: PersonModel
    @State private var isSlow = false
    @FocusState private var headerHasFocus: Bool
    @FocusState private var firstHasFocus: Bool
    /// Something of the page took the focus over.
    @State private var hasLanded = false
    init(server: String, id: String, name: String) { _model = State(initialValue: PersonModel(server: server, id: id, name: name)) }

    private var name: String { model.person?.name.isEmpty == false ? model.person!.name : model.name }

    var body: some View {
        let films = (model.works ?? []).filter { $0.type != "Series" }, shows = (model.works ?? []).filter { $0.type == "Series" }
        let isBare = model.works != nil && films.isEmpty && shows.isEmpty && model.own.isEmpty
        ScrollView {
            VStack(alignment: .leading, spacing: Measure.rows) {
                header(isEmpty: films.isEmpty && shows.isEmpty && model.own.isEmpty || !hasLanded)
                if let e = model.error { Trouble(text: e) { Task { await model.load() } }.padding(.horizontal, Measure.side).focusSection() } else if isBare {
                    Label { Text(verbatim: L("ms.personEmpty")) } icon: { Icon(.film, size: 40) }.font(.tvBody).foregroundStyle(.ink2).padding(.horizontal, Measure.side)
                        .accessibilityIdentifier("person.empty")
                }
                if model.works == nil, model.error == nil, isSlow { ProgressView().frame(maxWidth: .infinity).padding(.top, 80).transition(.opacity) }
                group(L("common.movie"), films.map(Tile.server), isFirst: true)
                group(L("common.series"), shows.map(Tile.server), isFirst: films.isEmpty)
                group(L("person.files"), model.own.map(Tile.work), isFirst: films.isEmpty && shows.isEmpty)
            }
            .padding(.top, 70).padding(.bottom, Measure.bottom)
        }
        // From the empty page to what came.
        .onChange(of: films.isEmpty && shows.isEmpty && model.own.isEmpty) { _, isEmpty in if !isEmpty { Task { try? await Task.sleep(for: .milliseconds(120)); firstHasFocus = true } } }
        .onChange(of: headerHasFocus) { was, on in if was, !on, model.works != nil { hasLanded = true } }
        // The first row and the person are one screen.
        .scrollTargetBehavior(Top()).scrollClipDisabled().scrollIndicators(.hidden).ignoresSafeArea()
        .background { LightBackground(address: model.image) }
        .toolbar(.hidden, for: .tabBar)
        .task { if model.works == nil { await model.load() } }
        .task { try? await Task.sleep(for: .milliseconds(250)); withMotion(.fade) { isSlow = true } }
    }

    private func header(isEmpty: Bool) -> some View {
        HStack(alignment: .center, spacing: 64) {
            Portrait(image: model.image, name: name, side: 260)
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: name).font(.tvPage).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                if !model.facts.isEmpty { VStack(alignment: .leading, spacing: 6) { ForEach(model.facts, id: \.self) { Text(verbatim: $0).lineLimit(1) } }.font(.tvFacts).foregroundStyle(.white.opacity(0.7)) }
                let o = model.person?.overview.paragraphs ?? ""
                if !o.isEmpty { Story(title: name, text: o, lines: 3).padding(.top, 6) }
            }
            .frame(maxWidth: 1250, alignment: .leading)
        }
        .padding(.horizontal, Measure.side).frame(maxWidth: .infinity, minHeight: 280, alignment: .leading)
        // Without anything else on the page, and until it is there: with the focus
        // nowhere 返回 would leave the app.
        .background(alignment: .topLeading) { if isEmpty { Color.clear.frame(width: 2, height: 2).focusable().focused($headerHasFocus).focusEffectDisabled().task { headerHasFocus = true } } }
        .focusSection()
        .motion(.fade, value: model.person)
    }

    @ViewBuilder private func group(_ title: String, _ tiles: [Tile], isFirst: Bool) -> some View {
        if !tiles.isEmpty {
            VStack(alignment: .leading, spacing: 22) {
                Text(verbatim: title).font(.tvRow).foregroundStyle(.white).padding(.horizontal, Measure.side).accessibilityAddTraits(.isHeader)
                TileGrid(tiles: tiles, first: isFirst ? $firstHasFocus : nil)
            }
        }
    }
}

private struct Top: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) { if target.rect.minY < 300 { target.rect.origin.y = 0 } }
}

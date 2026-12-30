import PlayerEngine
import SwiftUI

/// 在线字幕: every source is asked at once; what is picked shows at once.
struct OnlineSubtitlesSheet: View {
    let ui: PlayerUI
    @State private var search = OnlineSubtitles()

    var body: some View {
        SheetPage(L("onlineSubs.title")) {
            List {
                Section {
                    FlowLayout(spacing: 8) {
                        ForEach(search.sources) { s in
                            let on = s.on && s.ready
                            Button { search.toggle(s) } label: {
                                HStack(spacing: 6) {
                                    if s.isBusy { Spinner(size: 14).blurFade() } else if s.error != nil { Icon(.circleAlert, size: 15).blurFade() } else if on { Icon(.check, size: 15).blurFade() }
                                    Text(verbatim: OnlineSubtitles.name(s.id))
                                    if on, !s.isBusy, s.error == nil, search.hasAnswer { Text(verbatim: "\(search.found[s.id]?.count ?? 0)").monospacedDigit().opacity(0.6) }
                                }
                                .font(.system(.footnote, weight: .medium)).foregroundStyle(on ? .ink1 : .ink3)
                                .padding(.horizontal, 13).frame(minHeight: 34).background(on ? .controlPressed : .control, in: .capsule).contentShape(.capsule)
                            }
                            .buttonStyle(PressStyle()).disabled(!s.ready).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    let locked = search.locked
                    if !locked.isEmpty { Text(verbatim: "\(locked.joined(separator: L("common.listSep")))  \(L("onlineSubs.needKey"))").font(.footnote).foregroundStyle(.ink3) }
                    ForEach(search.sources.filter { $0.error != nil }) { s in ErrorLine("\(OnlineSubtitles.name(s.id))  \(s.error!)") }
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                if !search.rows.isEmpty {
                    Section { ForEach(search.rows) { row($0) } }
                } else if search.hasAnswer, !search.isBusy {
                    EmptyState(.subtitles, L(search.sources.contains { $0.on && $0.ready } ? "onlineSubs.empty" : "onlineSubs.noSource")).padding(.top, 30)
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            }
            .kitForm()
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("onlineSubs.query"))
            .onSubmit(of: .search) { search.search() }
            .motion(.layout, value: search.rows.map(\.id))
            .safeAreaInset(edge: .bottom) {
                if let note = search.note {
                    Text(verbatim: note.text).font(.footnote.weight(.medium)).foregroundStyle(note.isError ? .bad : .ink1).multilineTextAlignment(.center)
                        .padding(.horizontal, 18).padding(.vertical, 11).glassEffect(.regular, in: .capsule).padding(.bottom, 8).blurFade()
                }
            }
        }
        .task { await search.start() }
    }

    private func row(_ r: API.SubfindResult) -> some View {
        HStack(spacing: 12) {
            Button { search.apply(r, save: false) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: r.name).font(.callout).foregroundStyle(.ink1).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        if r.best { Text(verbatim: L("onlineSubs.fits")).foregroundStyle(.ok) }
                        if let l = PlayerText.language(r.lang) { Text(verbatim: l) }
                        Text(verbatim: r.ext.uppercased())
                        if r.durationSec > 0 { Text(verbatim: PlayerText.time(r.durationSec)).monospacedDigit() }
                        Text(verbatim: OnlineSubtitles.name(r.source))
                    }
                    .font(.caption).foregroundStyle(.ink3).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            ZStack {
                if search.working == r.id { Spinner(size: 20).foregroundStyle(.ink2).blurFade() }
                else if search.saved.contains(r.id) { Icon(.check, size: 20).foregroundStyle(.ok).accessibilityLabel(L("onlineSubs.saved")).blurFade() }
                else { RoundButton(.save, L("common.save"), size: .small) { search.apply(r, save: true) }.blurFade() }
            }
            .frame(width: 44, height: 44)
        }
        .listRowBackground(search.picked == r.id ? Color.controlPressed : Color.raised)
        .accessibilityElement(children: .contain).accessibilityAddTraits(search.picked == r.id ? .isSelected : [])
    }
}

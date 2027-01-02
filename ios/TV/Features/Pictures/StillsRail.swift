import SwiftUI

/// 剧照 of a film or show; nothing when there are none. One opens over the whole
/// screen with the others beside it.
struct StillsRail: View {
    let of: API.StillsReq?
    @FocusState private var focus: String?

    var body: some View {
        if let of {
            let all = Stills.shared.slot(of).list
            if !all.isEmpty {
                VStack(alignment: .leading, spacing: 22) {
                    RowTitle(L("detail.stills"))
                    ScrollViewReader { reader in
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: Measure.gap) {
                                ForEach(all) { p in
                                    Button { open(p, all, reader) } label: {
                                        Color.clear.aspectRatio(16 / 9, contentMode: .fit).overlay { RemoteImage(p.thumb, icon: .image) }
                                            .clipShape(.rect(cornerRadius: Measure.radius, style: .continuous)).hoverEffect(.highlight)
                                    }
                                    .buttonStyle(.borderless).frame(width: Measure.wide)
                                    .focused($focus, equals: p.id).id(p.id)
                                    .accessibilityLabel(p.title.isEmpty ? L("detail.stills") : p.title).accessibilityIdentifier("still")
                                }
                            }
                        }
                        .contentMargins(.horizontal, Measure.side, for: .scrollContent).scrollIndicators(.hidden).scrollClipDisabled()
                    }
                }
                .focusSection()
                .transition(.opacity)
            }
        }
    }

    private func open(_ p: Picture, _ all: [Picture], _ reader: ScrollViewProxy) {
        PictureViewer.open(all, at: p) { last, isGone in if isGone { focus = last.id } else { reader.scrollTo(last.id) } }
    }
}

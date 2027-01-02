import SwiftUI

/// The playlists: how many channels, what went wrong; one more.
struct LiveSourcesScreen: View {
    @Environment(AppModel.self) private var model
    @State private var flow: Flow?
    /// The playlists there were when the editor came.
    @State private var known: [String] = []
    @FocusState private var focus: String?
    private let store = LiveStore.shared

    var body: some View {
        SettingsFrame(SettingsPage.live.title, .icon(.tv)) {
            if !store.sources.isEmpty {
                SetSection(L("live.playlists")) {
                    ForEach(store.sources) { s in
                        Button { flow = .playlist(s) } label: { row(s) }
                            .focused($focus, equals: s.id)
                            .contextMenu { Button { Task { await store.refresh(s.id) } } label: { Label(L("iptv.menu.refreshSource"), icon: .rotateCw) } }
                            .accessibilityIdentifier("source.\(s.name)")
                    }
                }
            }
            if store.state.value == nil { FocusHolder() } else {
                SetSection {
                    SetLink(L("iptv.addPlaylist")) { flow = .playlist(nil) }.focused($focus, equals: "add").accessibilityIdentifier("live.sources.add")
                    if !store.sources.isEmpty {
                        Button { if store.busy.isEmpty { Task { await store.refresh() } } } label: { HStack { RowText(L("iptv.refreshAll")); if !store.busy.isEmpty { ProgressView() } } }
                    }
                }
            }
        }
        .whenOpen { await store.load() }
        .onChange(of: flow) { _, f in if f != nil { known = store.sources.map(\.id) } }
        // A keyboard that goes away over it may give the focus to what lies here.
        .disabled(flow != nil)
        .fullScreenCover(item: $flow, onDismiss: {
            guard store.sources.map(\.id) != known else { return }
            let next = store.sources.last { !known.contains($0.id) }?.id ?? store.sources.first?.id ?? "add"
            // After the system has given it back to the row it was opened from.
            Task { try? await Task.sleep(for: .milliseconds(250)); focus = next }
        }) { FlowView(flow: $0).tvLook(model) }
    }

    private func row(_ s: API.Source) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 28) {
                RowText(s.name, s.channelCount > 0 ? L("iptv.source.stats", ["channels": s.channelCount, "groups": s.groupCount]) : "")
                if store.busy.contains(s.id) { ProgressView().transition(.opacity) }
            }
            if !s.lastError.isEmpty { Text(verbatim: LiveError.plain(s.lastError)).font(.tvDetail).foregroundStyle(.bad).lineLimit(2) }
            else if !s.epgError.isEmpty { Text(L("iptv.source.epgFailed")).font(.tvDetail).foregroundStyle(.bad) }
        }
        .motion(.quick, value: store.busy)
    }
}

struct PlaylistEditor: View {
    /// What it was; nil for a new one.
    let source: API.Source?
    @Environment(\.endFlow) private var end
    @State private var draft: API.Source
    @State private var asks = false

    init(source: API.Source?) { self.source = source; _draft = State(initialValue: source ?? API.Source()) }

    /// A file picked on another device: its address is no one's to edit here.
    private var isFile: Bool { LiveFiles.isFile(draft.url) }
    private var address: String { draft.url.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var now: API.Source? { LiveStore.shared.sources.first { $0.id == source?.id } ?? source }

    var body: some View {
        SettingsFrame(L(source == nil ? "iptv.source.addTitle" : "iptv.source.editTitle"), .icon(.tv)) {
            VStack(spacing: 44) {
                SidePicture(picture: .icon(isFile ? .fileText : .tv))
                if let s = now { facts(s) }
            }
        } rows: {
            SetSection {
                if isFile { RowText(LiveFiles.name(draft.url)) } else {
                    SetField(L("live.address"), $draft.url, prompt: "https://example.com/playlist.m3u").keyboardType(.URL).startsHere().accessibilityIdentifier("live.address")
                }
                SetField(L("iptv.source.name"), $draft.name, prompt: L("common.optional")).accessibilityIdentifier("live.name")
                SetField(L("live.guideAddress"), $draft.epgUrl, prompt: L(draft.playlistEpg.isEmpty ? "common.optional" : "live.fromPlaylist")).keyboardType(.URL).accessibilityIdentifier("live.epg")
                SetField("User-Agent", $draft.userAgent, prompt: L("common.default"))
                if !isFile {
                    SetChoice(L("iptv.source.refreshEvery"), $draft.refreshHours,
                              [(6, L("iptv.source.every6h")), (12, L("iptv.source.every12h")), (0, L("iptv.source.daily")), (168, L("iptv.source.weekly")), (-1, L("iptv.source.never"))])
                }
            }
            SetSection {
                SetAction(L(source == nil ? "iptv.source.add" : "common.save"), work: save).disabled(address.isEmpty).accessibilityIdentifier("live.save")
                if source != nil { SetLink(L("iptv.source.delete"), isBad: true) { asks = true }.accessibilityIdentifier("live.delete") }
            }
        }
        .alert(L("iptv.source.deleteTitle"), isPresented: $asks, presenting: source) { s in
            Button(L("iptv.source.deleteConfirm"), role: .destructive) {
                Task {
                    do { try await LiveStore.shared.remove(s); Toast.show(L("iptv.toast.removed", ["name": s.name]), icon: .check); end() } catch { Toast.error(error.localizedDescription) }
                }
            }
            Button(L("common.cancel"), role: .cancel) {}
        } message: { s in Text(L("iptv.source.deleteBody", ["name": s.name, "count": s.channelCount])) }
    }

    private func facts(_ s: API.Source) -> some View {
        VStack(spacing: 14) {
            if s.channelCount > 0 { fact(L("live.channels"), "\(s.channelCount)") }
            if s.epgChannels > 0 { fact(L("live.guideFor"), "\(s.epgChannels)") }
            if s.updatedAt > 0 { fact(L("live.updated"), LiveTime.day(Date(ms: s.updatedAt)) + " " + LiveTime.clock(s.updatedAt)) }
            ForEach([s.lastError, s.epgError].filter { !$0.isEmpty }, id: \.self) { Text(verbatim: LiveError.plain($0)).foregroundStyle(.bad).multilineTextAlignment(.center).lineLimit(3).padding(.top, 10) }
        }
        .font(.tvFacts).frame(width: 560)
    }
    private func fact(_ name: String, _ value: String) -> some View {
        HStack { Text(verbatim: name).foregroundStyle(.white.opacity(0.55)); Spacer(); Text(verbatim: value).foregroundStyle(.white).monospacedDigit() }
    }

    private func save() async throws {
        var s = draft
        s.url = address
        if !isFile, !s.url.contains("://") { s.url = "http://" + s.url }
        let kept = try await LiveStore.shared.save(s)
        Toast.show(source == nil ? L("iptv.toast.added", ["name": kept.name, "count": kept.channelCount]) : L("iptv.toast.saved", ["name": kept.name]), icon: .check)
        end()
    }
}

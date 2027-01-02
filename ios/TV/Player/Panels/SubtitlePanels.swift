import PlayerEngine
import SwiftUI

struct SubtitlePanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model
    @FocusState private var focus: Int?

    var body: some View {
        let e = session.engine, s = model.subtitleStyle
        PanelChoice(title: L("common.off"), isOn: e.selectedSubtitleTrack == nil) { e.selectSubtitleTrack(nil); session.rememberTracks() }
            .focused($focus, equals: -1).accessibilityIdentifier("player.subtitle.off")
            .onAppear { if remote.cameFrom == nil { focus = e.selectedSubtitleTrack ?? -1 } }
        ForEach(e.subtitleTracks) { t in
            PanelChoice(title: PlayerText.name(t), details: PlayerText.details(t), isOn: t.id == e.selectedSubtitleTrack) {
                if e.selectedSecondarySubtitleTrack == t.id { e.selectSubtitleTrack(nil, for: .secondary) }
                e.selectSubtitleTrack(t.id)
                session.rememberTracks()
            }
            .focused($focus, equals: t.id).accessibilityIdentifier("player.subtitle.\(t.id)")
        }
        PanelLine()
        PanelStepper(title: L("player.delay.label"), value: e.subtitleDelay, range: -60...60, step: 0.1, text: { L("player.delay.seconds", ["sec": PlayerText.signed($0)]) }) { e.subtitleDelay = $0; session.rememberTracks() }
            .accessibilityIdentifier("player.subtitles.delay")
        PanelStepper(title: L("player.subStyle.globalScale"), value: Double(s.globalScale == 0 ? 100 : s.globalScale), range: 50...200, step: 5, home: 100, text: { "\(Int($0))%" }, held: { remote.isAdjusting = $0 }) { model.subtitleStyle.globalScale = Int($0) }
            .accessibilityIdentifier("player.subtitles.size")
        PanelStepper(title: L("player.subStyle.position"), value: Double(s.verticalPos == 0 ? 100 : s.verticalPos), range: 40...100, step: 2, home: 100, text: { "\(Int($0))%" }, held: { remote.isAdjusting = $0 }) { model.subtitleStyle.verticalPos = Int($0) }
        PanelLine()
        if e.subtitleTracks.count > 1 {
            PanelLink(title: L("pl.second"), value: e.subtitleTracks.first { $0.id == e.selectedSecondarySubtitleTrack }.map { PlayerText.name($0) } ?? L("common.off"), to: .secondSubtitle)
                .accessibilityIdentifier("player.subtitles.second")
        }
        PanelLink(title: L("player.subStyle.title"), to: .subtitleStyle).accessibilityIdentifier("player.subtitles.style")
        if session.kind == .video { PanelLink(title: L("onlineSubs.title"), to: .onlineSubtitles).accessibilityIdentifier("player.subtitles.online") }
        if e.subtitleTracks.contains(where: { $0.kind != .bitmap }) { PanelLink(title: L("subTrans.title"), to: .translation).accessibilityIdentifier("player.subtitles.translate") }
    }
}

struct SecondSubtitlePanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @Environment(AppModel.self) private var model
    var body: some View {
        let e = session.engine, bottom = model.subtitleStyle.secondaryPos == "bottom"
        PanelChoice(title: L("common.off"), isOn: e.selectedSecondarySubtitleTrack == nil) { e.selectSubtitleTrack(nil, for: .secondary) }
        ForEach(e.subtitleTracks.filter { $0.id != e.selectedSubtitleTrack && !$0.isDrawnBySystem }) { t in
            PanelChoice(title: PlayerText.name(t), details: PlayerText.details(t), isOn: t.id == e.selectedSecondarySubtitleTrack) { e.selectSubtitleTrack(t.id, for: .secondary) }
                .accessibilityIdentifier("player.second.\(t.id)")
        }
        PanelLine(title: L("player.subStyle.position"))
        PanelChoice(title: L("player.subStyle.secondaryTop"), isOn: !bottom) { model.subtitleStyle.secondaryPos = "top" }
        PanelChoice(title: L("player.subStyle.secondaryBottom"), isOn: bottom) { model.subtitleStyle.secondaryPos = "bottom" }
    }
}

/// The look, with the picture and a line in sight: all the desktop's panel has.
struct SubtitleStylePanel: View {
    let remote: PlayerRemote
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = model.subtitleStyle
        // First what one misses over a film that is too bright.
        PanelToggle(title: L("player.subStyle.hdrPeakLimit"), isOn: s.sdrPeak) { v in withMotion(.layout) { model.subtitleStyle.sdrPeak = v } }
            .onAppear { remote.isAdjusting = true }.onDisappear { if remote.panel != .subtitleStyle { remote.isAdjusting = false } }
            .accessibilityIdentifier("player.style.hdr")
        if s.sdrPeak {
            PanelStepper(title: L("player.subStyle.subBrightness"), value: Double(s.sdrPeakLevel == 0 ? 100 : s.sdrPeakLevel), range: 5...100, step: 5, home: 100, text: { "\(Int($0))%" }) { model.subtitleStyle.sdrPeakLevel = Int($0) }
                .transition(.opacity).accessibilityIdentifier("player.style.brightness")
        }
        text(s)
        frame(s)
        PanelLine(title: L("player.subStyle.position"))
        PanelStepper(title: L("player.subStyle.scaleX"), value: Double(s.scaleX == 0 ? 100 : s.scaleX), range: 70...130, step: 5, home: 100, text: { "\(Int($0))%" }) { model.subtitleStyle.scaleX = Int($0) }.accessibilityIdentifier("player.style.scaleX")
        PanelStepper(title: L("player.subStyle.scaleY"), value: Double(s.scaleY == 0 ? 100 : s.scaleY), range: 70...130, step: 5, home: 100, text: { "\(Int($0))%" }) { model.subtitleStyle.scaleY = Int($0) }
        PanelToggle(title: L("player.subStyle.dialogueOnly"), isOn: s.posDialogueOnly) { model.subtitleStyle.posDialogueOnly = $0 }
        PanelLine(title: L("player.subStyle.assLabel"))
        let all = s.assOverrideScope == "force-all"
        PanelChoice(title: L("player.subStyle.assTextOnly"), isOn: !all) { model.subtitleStyle.assOverrideScope = "text-only" }
        PanelChoice(title: L("player.subStyle.assForceAll"), isOn: all) { model.subtitleStyle.assOverrideScope = "force-all" }
    }

    @ViewBuilder private func text(_ s: API.SubtitleStyleSettings) -> some View {
        PanelLine(title: L("player.subStyle.groupText"))
        PanelLink(title: L("player.subStyle.font"), value: s.fontFamily.isEmpty ? L("common.default") : s.fontFamily, to: .subtitleFont).accessibilityIdentifier("player.style.font")
        PanelStepper(title: L("player.subStyle.fontSize"), value: Double(s.fontSize), range: 24...72, step: 1, home: 40, text: { "\(Int($0))" }) { model.subtitleStyle.fontSize = Int($0) }
        PanelColors(title: L("player.subStyle.color"), value: s.textColor, colors: SubtitleSettings.colors) { model.subtitleStyle.textColor = $0 }.accessibilityIdentifier("player.style.color")
        PanelStepper(title: L("player.subStyle.textOpacityAria"), value: Double(s.textOpacity == 0 ? 100 : s.textOpacity), range: 20...100, step: 5, home: 100, text: { "\(Int($0))%" }) { model.subtitleStyle.textOpacity = Int($0) }.accessibilityIdentifier("player.style.opacity")
        PanelToggle(title: L("player.subStyle.bold"), isOn: s.bold) { model.subtitleStyle.bold = $0 }
        PanelToggle(title: L("player.subStyle.italic"), isOn: s.italic) { model.subtitleStyle.italic = $0 }.accessibilityIdentifier("player.style.italic")
    }

    /// What is around the letters: a box takes the place of outline and shadow.
    @ViewBuilder private func frame(_ s: API.SubtitleStyleSettings) -> some View {
        if !s.background {
            PanelToggle(title: L("player.subStyle.outline"), isOn: s.outline) { v in withMotion(.layout) { model.subtitleStyle.outline = v } }.accessibilityIdentifier("player.style.outline")
            if s.outline {
                PanelStepper(title: L("player.subStyle.thickness"), value: s.outlineWidth, range: 0.5...5, step: 0.1, home: 2, text: { String(format: "%.1f", $0) }) { model.subtitleStyle.outlineWidth = ($0 * 10).rounded() / 10 }.transition(.opacity)
                PanelColors(title: L("player.subStyle.outlineColor"), value: s.outlineColor, colors: SubtitleSettings.outlines) { model.subtitleStyle.outlineColor = $0 }.transition(.opacity)
            }
            PanelToggle(title: L("player.subStyle.shadow"), isOn: s.shadow) { v in withMotion(.layout) { model.subtitleStyle.shadow = v } }
            if s.shadow {
                PanelStepper(title: L("player.subStyle.distance"), value: s.shadowOffset, range: 0.5...4, step: 0.1, home: 1, text: { String(format: "%.1f", $0) }) { model.subtitleStyle.shadowOffset = ($0 * 10).rounded() / 10 }.transition(.opacity)
            }
        }
        PanelToggle(title: L("player.subStyle.background"), isOn: s.background) { v in withMotion(.layout) { model.subtitleStyle.background = v } }.accessibilityIdentifier("player.style.background")
        if s.background {
            PanelStepper(title: L("player.subStyle.bgOpacityAria"), value: Double(s.backgroundOpacity == 0 ? 60 : s.backgroundOpacity), range: 20...100, step: 5, home: 60, text: { "\(Int($0))%" }) { model.subtitleStyle.backgroundOpacity = Int($0) }.transition(.opacity)
        }
    }
}

struct SubtitleFontPanel: View {
    @Environment(AppModel.self) private var model
    @State private var fonts: [API.SubtitleFont] = []
    var body: some View {
        LazyVStack(spacing: 4) {
            row("", L("common.default"))
            ForEach(fonts, id: \.family) { row($0.family, $0.label) }
        }
        .task { let all = await SubtitleFonts.all(); withMotion(.fade) { fonts = all } }
    }
    private func row(_ family: String, _ label: String) -> some View {
        Button { withMotion(.quick) { model.subtitleStyle.fontFamily = family } } label: {
            HStack {
                Text(verbatim: label).font(family.isEmpty ? .system(size: 28, weight: .medium) : .custom(family, fixedSize: 28)).lineLimit(1)
                Spacer(minLength: 12)
                if model.subtitleStyle.fontFamily == family { Icon(.check, size: 32) }
            }
        }
        .buttonStyle(PanelRowStyle())
    }
}

/// 在线字幕: a click shows it at once, a long press keeps it.
struct OnlineSubtitlePanel: View {
    @State private var search = OnlineSubtitles()

    var body: some View {
        @Bindable var search = search
        PanelField(prompt: L("onlineSubs.query"), text: $search.query) { search.search() }.accessibilityIdentifier("player.online.query")
            .task { await search.start() }
        if let note = search.note { PanelNote(text: note.text, isError: note.isError).transition(.opacity) }
        ForEach(search.sources) { s in
            let on = s.on && s.ready
            PanelRow(title: OnlineSubtitles.name(s.id), value: !s.ready ? L("common.notReady") : s.isBusy ? L("player.loading") : on && search.hasAnswer && s.error == nil ? "\(search.found[s.id]?.count ?? 0)" : L(on ? "common.on" : "common.off")) { search.toggle(s) }
                .disabled(!s.ready)
            if let e = s.error { PanelNote(text: e, isError: true) }
        }
        if !search.locked.isEmpty { PanelNote(text: "\(search.locked.joined(separator: L("common.listSep")))  \(L("settings.scrape.needsKey"))") }
        PanelLine()
        if !search.rows.isEmpty {
            ForEach(search.rows) { row($0) }
        } else if search.hasAnswer, !search.isBusy {
            PanelNote(text: L(search.sources.contains { $0.on && $0.ready } ? "onlineSubs.empty" : "onlineSubs.noSource"))
        } else { PanelNote(text: L("player.loading"), isBusy: true) }
    }

    private func row(_ r: API.SubfindResult) -> some View {
        let facts = [r.best ? L("onlineSubs.fits") : "", PlayerText.language(r.lang) ?? "", r.ext.uppercased(), r.durationSec > 0 ? PlayerText.time(r.durationSec) : "", OnlineSubtitles.name(r.source),
                     search.saved.contains(r.id) ? L("onlineSubs.saved") : search.working == r.id ? L("player.loading") : ""].filter { !$0.isEmpty }
        return PanelChoice(title: r.name, details: facts, isOn: search.picked == r.id) { search.apply(r, save: false) }
            .contextMenu { Button { search.apply(r, save: true) } label: { Label(L("common.save"), icon: .save) } }
            .accessibilityIdentifier("player.online.\(r.id)")
    }
}

/// 翻译字幕: the selected subtitle into another language, shown as it comes.
struct TranslationPanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @State private var refused: String?

    var body: some View {
        let state = session.translation, isBusy = SubtitleTranslation.isBusy(state), loading = SubtitleTranslation.loading
        PanelRow(title: L(isBusy ? "common.stop" : state.phase == "error" ? "common.retry" : "subTrans.start"), value: SubtitleTranslation.service(state)) {
            run { isBusy ? try await Backend.shared.subTransStop() : try await SubtitleTranslation.start() }
        }
        .disabled(loading != nil).accessibilityIdentifier("player.translate.start")
        .task(id: session.request?.displayPath) { try? await session.translation { try await Backend.shared.subTransGet() } }
        PanelLink(title: L("subTrans.target"), value: SubtitleTranslation.name(state.lang), to: .translationLanguage)
        PanelToggle(title: L("subTrans.both"), isOn: state.both) { b in run { try await Backend.shared.subTransOptions(state.lang, both: b) } }
        if isBusy || loading != nil {
            GeometryReader { g in Capsule().fill(.white.opacity(0.2)).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: g.size.width * SubtitleTranslation.part(state)) } }
                .frame(height: 7).padding(.horizontal, 24).padding(.vertical, 12).transition(.opacity)
        }
        if let note = refused.map({ (text: $0, isError: true) }) ?? SubtitleTranslation.note(state) { PanelNote(text: note.text, isError: note.isError).transition(.opacity) }
    }

    private func run(_ work: @escaping () async throws -> API.SubTransState) {
        refused = nil
        Task { do { try await session.translation(from: work) } catch { withMotion(.layout) { refused = error.localizedDescription } } }
    }
}

struct TranslationLanguagePanel: View {
    let remote: PlayerRemote
    @Environment(PlayerSession.self) private var session
    @FocusState private var focus: String?
    var body: some View {
        let state = session.translation
        ForEach(SubtitleTranslation.languages, id: \.0) { code, _ in
            PanelChoice(title: SubtitleTranslation.name(code), isOn: state.lang == code) {
                Task { do { try await session.translation { try await Backend.shared.subTransOptions(code, both: state.both) }; remote.closePanel() } catch { Toast.error(error.localizedDescription) } }
            }
            .focused($focus, equals: code)
        }
        .onAppear { focus = state.lang }
    }
}

import SwiftUI

/// The style of subtitles, with two lines of a film beside it that follow at once.
struct SubtitleSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    /// The second line is being looked at.
    @FocusState private var touchesSecond: Bool
    @FocusState private var isHere: Bool
    @State private var showsSecond = false
    static let colors = ["#BEBEBE", "#FFFFFF", "#FFE066", "#8FD3FF", "#A8E6A1"], outlines = ["#000000", "#2B2B2B", "#14233F", "#3F1414"]

    var body: some View {
        @Bindable var model = model
        let s = $model.subtitleStyle, style = model.subtitleStyle
        SettingsFrame(SettingsPage.subtitles.title, .icon(.subtitles)) { SubtitleStage(second: showsSecond) } rows: {
            // Where more of them come from, before how they look.
            SetSection {
                SetLink(SettingsPage.online.title) { router.push(.settings(.online)) }.accessibilityIdentifier("settings.online")
                SetLink(SettingsPage.translation.title) { router.push(.settings(.translation)) }.accessibilityIdentifier("settings.translation")
            }
            SetSection(L("player.subStyle.groupText")) {
                SetLink(L("player.subStyle.font"), style.fontFamily.isEmpty ? L("common.default") : style.fontFamily) { router.push(.setting(.fonts)) }.accessibilityIdentifier("subtitles.font")
                SetStep(L("player.subStyle.fontSize"), s.fontSize, Array(stride(from: 24, through: 72, by: 2))) { "\($0)" }.accessibilityIdentifier("subtitles.size")
                SetColor(L("player.subStyle.color"), s.textColor, Self.colors).accessibilityIdentifier("subtitles.color")
                SetStep(L("player.subStyle.textOpacityAria"), Binding { style.textOpacity == 0 ? 100 : style.textOpacity } set: { model.subtitleStyle.textOpacity = $0 }, Array(stride(from: 20, through: 100, by: 10))) { "\($0)%" }.setting("player.subStyle.textOpacityAria").accessibilityIdentifier("subtitles.opacity")
                SetToggle(L("player.subStyle.bold"), isOn: s.bold).accessibilityIdentifier("subtitles.bold")
                SetToggle(L("player.subStyle.italic"), isOn: s.italic)
            }
            if !style.background {
                SetSection {
                    SetToggle(L("player.subStyle.outline"), isOn: s.outline)
                    if style.outline {
                        SetStep(L("player.subStyle.thickness"), s.outlineWidth, Self.tenths(5, 50, by: 5)) { String(format: "%.1f", $0) }
                        SetColor(L("player.subStyle.outlineColor"), s.outlineColor, Self.outlines)
                    }
                }
                SetSection {
                    SetToggle(L("player.subStyle.shadow"), isOn: s.shadow)
                    if style.shadow { SetStep(L("player.subStyle.distance"), s.shadowOffset, Self.tenths(5, 40, by: 5)) { String(format: "%.1f", $0) } }
                }
            }
            SetSection {
                SetToggle(L("player.subStyle.background"), isOn: s.background).accessibilityIdentifier("subtitles.background")
                if style.background {
                    SetStep(L("player.subStyle.opacity"), Binding { style.backgroundOpacity == 0 ? 60 : style.backgroundOpacity } set: { model.subtitleStyle.backgroundOpacity = $0 }, Array(stride(from: 20, through: 100, by: 10))) { "\($0)%" }
                }
            }
            SetSection {
                SetStep(L("player.subStyle.scaleX"), Binding { style.scaleX == 0 ? 100 : style.scaleX } set: { model.subtitleStyle.scaleX = $0 }, Array(stride(from: 70, through: 130, by: 5))) { "\($0)%" }.accessibilityIdentifier("subtitles.scaleX")
                SetStep(L("player.subStyle.scaleY"), Binding { style.scaleY == 0 ? 100 : style.scaleY } set: { model.subtitleStyle.scaleY = $0 }, Array(stride(from: 70, through: 130, by: 5))) { "\($0)%" }
                SetStep(L("player.subStyle.position"), s.verticalPos, Array(stride(from: 60, through: 100, by: 2))) { "\($0)%" }.accessibilityIdentifier("subtitles.position")
                SetToggle(L("player.subStyle.dialogueOnly"), isOn: s.posDialogueOnly).accessibilityIdentifier("subtitles.dialogueOnly")
            }
            SetSection(L("player.subStyle.groupSecondary")) {
                SetChoice(L("player.subStyle.position"), Binding { style.secondaryPos == "bottom" ? "bottom" : "top" } set: { model.subtitleStyle.secondaryPos = $0 },
                          [("top", L("player.subStyle.secondaryTop")), ("bottom", L("player.subStyle.secondaryBottom"))]).focused($touchesSecond).environment(\.wantedRow, nil).setting("player.subStyle.groupSecondary").accessibilityIdentifier("subtitles.second")
            }
            SetSection(L("player.subStyle.groupAll")) {
                SetStep(L("player.subStyle.globalScale"), s.globalScale, Array(stride(from: 50, through: 200, by: 10))) { "\($0)%" }
                SetChoice(L("player.subStyle.assLabel"), Binding { style.assOverrideScope == "text-only" ? "text-only" : "force-all" } set: { model.subtitleStyle.assOverrideScope = $0 },
                          [("text-only", L("player.subStyle.assTextOnly")), ("force-all", L("player.subStyle.assForceAll"))])
                SetToggle(L("player.subStyle.hdrPeakLimit"), isOn: s.sdrPeak)
                if style.sdrPeak {
                    SetStep(L("player.subStyle.subBrightness"), Binding { style.sdrPeakLevel == 0 ? 100 : style.sdrPeakLevel } set: { model.subtitleStyle.sdrPeakLevel = $0 }, Array(stride(from: 5, through: 100, by: 5))) { "\($0)%" }.accessibilityIdentifier("subtitles.brightness")
                }
            }
            SetSection {
                SetToggle(L("settings.playback.autoExternalSubLabel"), isOn: $model.settings.autoLoadExternalSub)
                SetAction(L("common.restoreDefault")) { try await model.resetSubtitleStyle() }
            }
        }
        .focused($isHere)
        // It stays while the row's menu is open: that has the focus then, not the page.
        .onChange(of: touchesSecond) { _, on in if on || isHere { showsSecond = on } }
        .onChange(of: isHere) { _, here in if here { showsSecond = touchesSecond } }
    }

    private static func tenths(_ a: Int, _ b: Int, by: Int) -> [Double] { stride(from: a, through: b, by: by).map { Double($0) / 10 } }
}

/// The preview as a small television.
struct SubtitleStage: View {
    var second = false
    @Environment(AppModel.self) private var model
    var body: some View {
        SubtitlePreview(style: model.subtitleStyle, second: second, letters: 610).frame(width: 760)
            .clipShape(.rect(cornerRadius: 28, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 2) }
            .accessibilityIdentifier("subtitles.preview")
    }
}

/// The fonts of the system and of the user's folders, each in its own letters.
struct FontPage: View {
    @Environment(AppModel.self) private var model
    @State private var fonts: [API.SubtitleFont] = []

    var body: some View {
        SettingsFrame(L("player.subStyle.font"), .icon(.type), isLong: true) { SubtitleStage() } rows: {
            SetSection { row("", L("common.default")) }
            SetSection { ForEach(fonts, id: \.family) { row($0.family, $0.label) } }
        }
        .task { fonts = await SubtitleFonts.all() }
    }

    private func row(_ id: String, _ label: String) -> some View {
        Button { withMotion(.quick) { model.subtitleStyle.fontFamily = id } } label: {
            HStack {
                Text(verbatim: label).font(id.isEmpty ? .system(size: 29) : .custom(id, fixedSize: 29)).lineLimit(1)
                Spacer()
                if model.subtitleStyle.fontFamily == id { Icon(.check, size: 32).transition(.opacity) }
            }
        }
        .accessibilityAddTraits(model.subtitleStyle.fontFamily == id ? .isSelected : [])
    }
}

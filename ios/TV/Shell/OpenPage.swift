import SwiftUI

/// Whether a page is the one in sight, told by the router. With the sidebar tvOS tells a
/// page neither that another one covers it nor that it is there again: `onAppear`,
/// `onDisappear` and `task` run once and never more (tried on tvOS 27; with the tabs they did).
extension EnvironmentValues {
    /// Over the app (a sheet, the guide) there are no such pages: always true.
    @Entry var isOpenPage = true
}

/// Around every page of a tab; `page` is nil for its first one.
struct PageFrame<Content: View>: View {
    let tab: TVTab, page: Page?
    @ViewBuilder let content: Content
    @Environment(Router.self) private var router
    var body: some View { content.modifier(FindsFocus()).environment(\.isOpenPage, router.tab == tab && router.paths[tab]?.last == page) }
}

/// Gives the focus to something when nothing has it.
enum FocusMender {
    static var isNeeded: Bool {
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, let system = UIFocusSystem.focusSystem(for: w) else { return false }
        return system.focusedItem == nil
    }

    static func mend() {
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, let system = UIFocusSystem.focusSystem(for: w), system.focusedItem == nil else { return }
        var top = w.rootViewController
        while let next = top?.presentedViewController { top = next }
        system.requestFocusUpdate(to: top ?? w)
        system.updateFocusIfNeeded()
    }
}

/// Before tvOS 27 a page that is still loading when it opens has the focus nowhere, and
/// keeps it there when its cards come: 返回 would leave the app then.
private struct FindsFocus: ViewModifier {
    func body(content: Content) -> some View {
        if #available(tvOS 27, *) { content } else {
            content.whenOpen {
                var missing = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    missing = FocusMender.isNeeded ? missing + 1 : 0
                    // Twice: on its way from one to the next nobody has it for a moment.
                    if missing > 1, !Task.isCancelled { FocusMender.mend() }
                }
            }
        }
    }
}

extension View {
    /// `task`, and again each time one comes back to the page.
    func whenOpen(_ work: @escaping () async -> Void) -> some View { whenOpen(id: 0, work) }
    func whenOpen<ID: Equatable>(id: ID, _ work: @escaping () async -> Void) -> some View { modifier(WhenOpen(id: id, work: work)) }
    /// Another page lies over it, or it is gone.
    func onCovered(_ work: @escaping () -> Void) -> some View { modifier(OnCovered(work: work)) }
}

private struct WhenOpen<ID: Equatable>: ViewModifier {
    let id: ID, work: () async -> Void
    @Environment(\.isOpenPage) private var isOpen
    private struct Turn: Equatable { var id: ID, isOpen: Bool }
    func body(content: Content) -> some View { content.task(id: Turn(id: id, isOpen: isOpen)) { if isOpen { await work() } } }
}

private struct OnCovered: ViewModifier {
    let work: () -> Void
    @Environment(\.isOpenPage) private var isOpen
    func body(content: Content) -> some View { content.onChange(of: isOpen) { _, on in if !on { work() } }.onDisappear(perform: work) }
}

import SwiftUI

/// A page's title where reading starts, and the page below it: the system's
/// own is grey and stands in the middle.
struct Titled<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: title).font(.title2.weight(.bold)).foregroundStyle(.ink1).lineLimit(1).accessibilityAddTraits(.isHeader)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

extension View {
    /// The row with the focus is larger than the others: a list would cut its edge.
    func roomForFocus() -> some View { scrollClipDisabled().contentMargins(.top, 24, for: .scrollContent) }
}

extension View {
    /// The rows of a system form are plates of their own: glass on a plate would be two of them.
    func glassRows() -> some View { listRowBackground(Color.clear).listRowInsets(EdgeInsets()).buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 24)) }
}

/// Nothing to show, or something went wrong: an icon, a line, one action.
struct Notice: View {
    let icon: IconName
    let title: String
    let detail: String
    let action: String?
    let perform: () -> Void

    init(_ icon: IconName, _ title: String, _ detail: String = "", action: String? = nil, perform: @escaping () -> Void = {}) {
        (self.icon, self.title, self.detail, self.action, self.perform) = (icon, title, detail, action, perform)
    }

    var body: some View {
        VStack(spacing: 28) {
            Icon(icon, size: 88).foregroundStyle(.ink3)
            Text(verbatim: title).font(.title3.weight(.semibold)).foregroundStyle(.ink1)
            if !detail.isEmpty { Text(verbatim: detail).font(.callout).foregroundStyle(.ink2) }
            if let action { Button(action, action: perform).padding(.top, 12) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 1100, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
    }
}

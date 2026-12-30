import SwiftUI

/// An account's picture, emoji or initials.
struct Avatar: View {
    let profile: API.LocalProfile
    var size: CGFloat = 36
    @Environment(\.accent) private var accent
    var body: some View {
        ZStack {
            Circle().fill(.control)
            if !profile.avatar.isEmpty { AvatarImage(source: profile.avatar) }
            else if !profile.emoji.isEmpty { Text(verbatim: profile.emoji).font(.system(size: size * 0.56)) }
            else if !profile.initials.isEmpty { Text(verbatim: profile.initials).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.ink1) }
            else { Icon(.user, size: size * 0.6) }
        }
        .dynamicTypeSize(.large)
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}

/// The desktop keeps avatars as data: addresses.
private struct AvatarImage: View {
    let source: String
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            if source.hasPrefix("data:") {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            } else { RemoteImage(source, icon: .user) }
        }
        .task(id: source) {
            guard source.hasPrefix("data:"), let comma = source.firstIndex(of: ","), let d = Data(base64Encoded: String(source[source.index(after: comma)...])) else { return }
            image = UIImage(data: d)
        }
    }
}

extension AppModel {
    /// The account the user made; nil while there is only the unnamed first one.
    var account: API.LocalProfile? { settings.accountEnabled ? profile : nil }
}

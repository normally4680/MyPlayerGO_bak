import SwiftUI

/// 模糊成人海报: the backend marks the addresses of these pictures
/// (internal/vfs/adult.go); with the setting on they are shown out of focus,
/// except on the film's own page.
enum Veil {
    static func covers(_ address: String) -> Bool { address.contains("adult=1") && AppModel.shared.settings.blurAdult }
    /// The picture as it may be shown; nothing of it when it can't be blurred.
    static func over(_ i: UIImage, _ address: String) -> UIImage { covers(address) ? Haze.thick.of(i) ?? UIImage() : i }
}

extension EnvironmentValues {
    /// A film's own page: nothing is blurred there.
    @Entry var liftsVeil = false
}

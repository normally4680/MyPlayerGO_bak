import SwiftUI
import UIKit

/// Where a picture stands on the page, to grow out of there and go back.
struct PictureSpot: UIViewRepresentable {
    let id: String
    private static let all = NSMapTable<NSString, UIView>.strongToWeakObjects()
    static func view(_ id: String) -> UIView? {
        guard let v = all.object(forKey: id as NSString), let w = v.window, w.bounds.intersects(v.convert(v.bounds, to: w)) else { return nil }
        return v
    }

    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: UIView, context: Context) { Self.all.setObject(v, forKey: id as NSString) }
}

/// A picture's small copy; a tap opens it, with the others before and after it.
struct PictureTile: View {
    let picture: Picture
    let all: [Picture]
    var shape = CardShape.square
    var radius: CGFloat = 8
    @Environment(\.cardWidth) private var width

    var body: some View {
        Button { PictureViewer.open(all, at: picture) } label: {
            Artwork(image: picture.thumb, shape: shape, icon: .image, radius: radius)
                .background { PictureSpot(id: picture.id) }
                .frame(width: width)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(picture.title).accessibilityIdentifier("picture." + picture.title)
    }
}

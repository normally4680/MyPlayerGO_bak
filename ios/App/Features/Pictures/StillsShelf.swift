import SwiftUI

/// A row of them on the page; nothing when there are none.
struct StillsShelf: View {
    let of: API.StillsReq?
    var body: some View {
        if let of {
            let all = Stills.shared.slot(of).list
            if !all.isEmpty { Shelf(L("detail.stills"), .thumb, items: all) { PictureTile(picture: $0, all: all, shape: .thumb, radius: Radius.card) }.transition(.opacity) }
        }
    }
}

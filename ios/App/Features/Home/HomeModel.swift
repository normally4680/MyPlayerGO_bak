import SwiftUI

struct TileCard: View {
    let tile: Tile
    var shape: CardShape = .poster
    let space: String
    var body: some View {
        switch tile {
        case .server(let i): ServerCard(item: i, shape: shape, space: space)
        case .work(let w): WorkCard(work: w, shape: shape, space: space)
        }
    }
}

import SwiftUI

/// The pictures of a folder, close together.
struct PictureWall: View {
    let all: [API.Entry]
    let focus: FocusState<String?>.Binding
    let actions: FolderActions

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: 5), spacing: 28) {
            ForEach(all) { e in
                Button { actions.open(e, all) } label: {
                    Color.clear.aspectRatio(4 / 3, contentMode: .fit)
                        .overlay { RemoteImage(Picture(e)?.thumb, icon: .image) }
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        .hoverEffect(.highlight)
                }
                .buttonStyle(.borderless)
                .focused(focus, equals: e.id).id(e.id)
                .accessibilityLabel(e.name).accessibilityIdentifier("picture." + e.name)
            }
        }
        .padding(.horizontal, Measure.side)
    }
}

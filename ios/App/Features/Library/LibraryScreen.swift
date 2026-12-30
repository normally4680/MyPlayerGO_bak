import SwiftUI

/// The films and shows of a folder, as a wall.
struct FolderWallScreen: View {
    let id: String, name: String
    @AppStorage("wall.files.order") private var order = "added"
    @AppStorage("wall.files.filter") private var filter = ""
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router

    var body: some View {
        let shelf = LibraryStore.shared.shelves.first { $0.id == id }
        let works = WorkWall.arranged(shelf?.works ?? [], order: order, filter: filter, model)
        Group {
            if works.isEmpty { EmptyState(.film, L(filter.isEmpty ? "home.emptyShelf" : "ms.libNoMatch"), action: filter.isEmpty ? nil : L("library.clearFilters")) { filter = "" } } else {
                ScrollView { PosterGrid(items: works) { WorkCard(work: $0, space: "files") }.padding(.vertical, Space.m) }.fastScroller(works.count) { WorkWall.place(works, $0, order: order) }
            }
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .refreshable { await LibraryStore.shared.scan(byUser: true) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker(L("browser.sortMode"), selection: $order.animation(Motion.layout.animation)) { ForEach(["added", "name", "premiere", "rating"], id: \.self) { Text(verbatim: L("ms.sorts." + $0)).tag($0) } }
                    Picker(L("library.filter"), selection: $filter.animation(Motion.layout.animation)) {
                        Text(verbatim: L("ms.filters.all")).tag("")
                        Text(verbatim: L("ms.filters.unplayed")).tag("unplayed")
                        Text(verbatim: L("ms.filters.favorite")).tag("favorite")
                    }
                    if let shelf { Section { Button { router.push(shelf.route) } label: { Label(L("menus.openFolder"), icon: .folderOpen) } } }
                } label: { Label(L("browser.sortMode"), icon: .sort, style: .line) }
            }
        }
    }
}

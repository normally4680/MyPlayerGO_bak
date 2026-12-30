import SwiftUI

/// One of a few choices in a menu, with a line below its name. (A `Picker`
/// makes two rows of it.)
struct MenuOption: View {
    let name: String, detail: String, isOn: Bool
    let pick: () -> Void
    init(_ name: String, _ detail: String = "", isOn: Bool, pick: @escaping () -> Void) { self.name = name; self.detail = detail; self.isOn = isOn; self.pick = pick }
    var body: some View {
        Toggle(isOn: Binding { isOn } set: { _ in pick() }) {
            Text(verbatim: name)
            if !detail.isEmpty { Text(verbatim: detail) }
        }
    }
}

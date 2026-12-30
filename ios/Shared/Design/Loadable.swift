import Foundation

enum Loadable<Value> {
    case loading, loaded(Value), failed(String)
    var value: Value? { if case .loaded(let v) = self { v } else { nil } }
    var phase: Int { switch self { case .loading: 0; case .loaded: 1; case .failed: 2 } }
}

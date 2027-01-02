import Foundation

/// Objects a test leaves alive. Under XCTest the Swift of tvOS 26 ends the
/// process when an object of the main actor goes outside a task: the test
/// framework binds task-local values there, the app doesn't.
@MainActor private var kept: [AnyObject] = []

@MainActor func keep<T: AnyObject>(_ x: T) -> T { kept.append(x); return x }

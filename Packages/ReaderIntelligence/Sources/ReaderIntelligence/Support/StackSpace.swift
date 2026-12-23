import Foundation

/// The room that is left on the stack of the thread that made it.
///
/// Source can be nested without end, in generated code or in a file that is not what it seems. A reader that calls
/// itself for each level would use up the stack, which ends the app. Such a reader stops when the room `isLow`, and
/// what is nested deeper is left out.
struct StackSpace {
    /// More than the calls between two checks need.
    private static let reserve: UInt = 96 * 1024

    private let end: UInt

    init() {
        let thread = pthread_self()
        // The stack grows down from this address.
        end = UInt(bitPattern: pthread_get_stackaddr_np(thread)) - UInt(pthread_get_stacksize_np(thread)) + Self.reserve
    }

    var isLow: Bool {
        var marker: UInt8 = 0
        return withUnsafePointer(to: &marker) { UInt(bitPattern: $0) < end }
    }
}

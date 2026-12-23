import Foundation

/// Text returned by a native library, copied into Swift and released by the library that allocated it.
enum NativeBuffer {
    typealias Pointer = UnsafeMutablePointer<CChar>

    /// Reads text from `Native/Git`.
    static func git(_ pointer: Pointer?) -> String? {
        take(pointer, release: reader_dispose)
    }

    /// Decodes JSON from `Native/Semantics`. Returns `nil` when there is none or it has another shape.
    static func semantics<Value: Decodable>(_ pointer: Pointer?, as type: Value.Type = Value.self) -> Value? {
        take(pointer, release: reader_free).flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
    }

    private static func take(_ pointer: Pointer?, release: (Pointer?) -> Void) -> String? {
        guard let pointer else { return nil }
        defer { release(pointer) }
        return String(cString: pointer)
    }
}

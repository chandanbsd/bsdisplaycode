import Foundation

/// A problem described in words for the person reading.
struct ReaderError: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

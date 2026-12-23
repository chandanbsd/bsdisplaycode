import Foundation

/// Facts about one Java file that the shared `FileIndexSnapshot` fields cannot carry. Each table is keyed by
/// the UTF-16 offset of the declared or called name.
public struct JavaFileFacts: Codable, Hashable, Sendable {
    var package = ""
    /// Where the scope of a declaration ends: its body, or for a variable the block that holds it.
    var scopeEnds: [Int: Int] = [:]
    /// The written type of a field, parameter or variable, or a method's return type.
    var types: [Int: String] = [:]
    /// How many parameters a method declares, or how many arguments a call passes.
    var arity: [Int: Int] = [:]
    /// Annotation names on a declaration, with the text of their arguments.
    var annotations: [Int: [String: String]] = [:]
}

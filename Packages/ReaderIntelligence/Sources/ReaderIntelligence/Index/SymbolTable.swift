import Foundation

/// The indexed files of one workspace, with their declarations and references found by name.
///
/// It is a plain value: a resolver holds the table it was made with and answers from that moment's files.
struct SymbolTable: Sendable {
    private(set) var files: [String: FileIndexSnapshot] = [:]
    private(set) var declarations = NameIndex<SymbolDeclaration>()
    private(set) var references = NameIndex<SymbolReference>()
    /// Types filed under the last name of each type they inherit from or conform to.
    private(set) var subtypes = NameIndex<SymbolDeclaration>()
    private var pathsByLanguage: [LanguageID: Set<String>] = [:]

    func paths(of language: LanguageID) -> Set<String> {
        pathsByLanguage[language] ?? []
    }

    func files(in language: LanguageID) -> [FileIndexSnapshot] {
        paths(of: language).compactMap { files[$0] }
    }

    /// The narrowest reference that covers an offset, so the member in `a.b` wins over a whole call.
    func reference(at offset: Int, in path: String) -> SymbolReference? {
        files[path]?.references
            .filter { $0.range.contains(utf16Offset: offset) }
            .min { $0.range.length < $1.range.length }
    }

    func declaration(for target: NavigationTarget) -> SymbolDeclaration? {
        files[target.filePath]?.declarations.first { $0.id == target.id }
    }

    /// Adds a file, replacing what was known about it.
    mutating func insert(_ file: FileIndexSnapshot) {
        remove(path: file.filePath)
        files[file.filePath] = file
        pathsByLanguage[file.language, default: []].insert(file.filePath)
        for declaration in file.declarations {
            declarations.insert(declaration, name: declaration.name, file: file.filePath)
            for base in declaration.conformances {
                subtypes.insert(declaration, name: Self.baseName(of: base), file: file.filePath)
            }
        }
        for reference in file.references {
            references.insert(reference, name: reference.name, file: file.filePath)
        }
    }

    mutating func remove(path: String) {
        guard let file = files.removeValue(forKey: path) else { return }
        pathsByLanguage[file.language]?.remove(path)
        declarations.remove(file: path, names: file.declarations.map(\.name))
        subtypes.remove(file: path, names: file.declarations.flatMap { $0.conformances.map(Self.baseName) })
        references.remove(file: path, names: file.references.map(\.name))
    }

    /// `Store` for `api.Store<String>` and `api::Store<String>`.
    static func baseName(of type: String) -> String {
        let withoutGenerics = type.prefix { $0 != "<" }
        let name = withoutGenerics.split(separator: ".").last ?? withoutGenerics
        return name.range(of: "::", options: .backwards).map { String(name[$0.upperBound...]) } ?? String(name)
    }
}

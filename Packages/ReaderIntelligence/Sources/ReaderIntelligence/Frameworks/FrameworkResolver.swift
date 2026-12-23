import Foundation

/// A language whose calls framework relations can follow. The rules say what a string means, and the resolver
/// says what the code around it refers to.
protocol FrameworkResolver: SymbolResolver {
    var language: LanguageID { get }

    func callSites(in file: FileIndexSnapshot) -> [CallSite]
    func stringConstants(in file: FileIndexSnapshot) -> [StringConstant]

    /// The full name of what a call runs, when that is outside the workspace, such as `flask.Flask.route`.
    func externalCallee(of call: CallSite, in file: FileIndexSnapshot) -> String?

    /// The declarations that a string in `call` names, for a `symbol` relation.
    func declarations(
        named name: String, kinds: [SymbolKind], at call: CallSite, in file: FileIndexSnapshot
    ) -> [SymbolDeclaration]

    /// The modules a string names, for a `module` relation.
    func modules(named name: String, from path: String) -> [NavigationTarget]

    /// The fields that a string such as `Orders` or `Orders.Items` names, for a `field` relation.
    func fields(named names: [String], at call: CallSite, in file: FileIndexSnapshot) -> [SymbolDeclaration]
}

extension FrameworkResolver {
    func externalCallee(of call: CallSite, in file: FileIndexSnapshot) -> String? {
        reference(at: call.calleeRange, in: file).flatMap { resolve($0, in: file).external?.dotted }
    }

    func reference(at range: SourceRange, in file: FileIndexSnapshot) -> SymbolReference? {
        file.references.first { $0.range.offset == range.offset && $0.range.length == range.length }
    }

    func modules(named name: String, from path: String) -> [NavigationTarget] { [] }

    func fields(named names: [String], at call: CallSite, in file: FileIndexSnapshot) -> [SymbolDeclaration] { [] }
}

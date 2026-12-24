import Foundation

/// A language whose calls framework relations can follow. The rules say what a string means, and the resolver
/// says what the code around it refers to.
protocol FrameworkResolver: SymbolResolver {
    var language: LanguageID { get }

    func callSites(in file: FileIndexSnapshot) -> [CallSite]
    func stringConstants(in file: FileIndexSnapshot) -> [StringConstant]

    /// The full name of what a call runs, when that is outside the workspace, such as `flask.Flask.route`.
    func externalCallee(of call: CallSite, in file: FileIndexSnapshot) -> String?

    /// The one of `names` that a call runs, whether the framework is outside the workspace or in it.
    func callee(of call: CallSite, in file: FileIndexSnapshot, among names: Set<String>) -> String?

    /// A function of the module that a route is served by, for `handlerMember` and `actions`.
    func members(named name: String, of module: NavigationTarget) -> [SymbolDeclaration]

    /// The files where a `label` relation looks first, before all others.
    func labelFiles(for file: FileIndexSnapshot) -> [FileIndexSnapshot]

    /// What the framework's scopes put in front of a route's path.
    func pathPrefix(of call: CallSite, in file: FileIndexSnapshot) -> String

    /// What a full name such as `axum::Router::route` declares, when the framework's own source is in the workspace,
    /// as it is under Go's `vendor`.
    func declarations(fullNamed name: String) -> [SymbolDeclaration]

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

    func callee(of call: CallSite, in file: FileIndexSnapshot, among names: Set<String>) -> String? {
        if let external = externalCallee(of: call, in: file) { return names.contains(external) ? external : nil }
        guard let reference = reference(at: call.calleeRange, in: file) else { return nil }
        // Resolving is the slow part, so a call whose last name no rule has is left out first.
        let possible = names.filter { SymbolTable.baseName(of: $0) == reference.name }
        guard !possible.isEmpty, let target = callee(of: reference, in: file) else { return nil }
        return possible.first { declarations(fullNamed: $0).contains { $0.id == target.id } }
    }

    func declarations(fullNamed name: String) -> [SymbolDeclaration] { [] }

    func members(named name: String, of module: NavigationTarget) -> [SymbolDeclaration] { [] }

    func labelFiles(for file: FileIndexSnapshot) -> [FileIndexSnapshot] { [file] }

    func pathPrefix(of call: CallSite, in file: FileIndexSnapshot) -> String { "" }

    func reference(at range: SourceRange, in file: FileIndexSnapshot) -> SymbolReference? {
        file.references.first { $0.range.offset == range.offset && $0.range.length == range.length }
    }

    func modules(named name: String, from path: String) -> [NavigationTarget] { [] }

    func fields(named names: [String], at call: CallSite, in file: FileIndexSnapshot) -> [SymbolDeclaration] { [] }
}

import Foundation

/// What rule packs say about the code of frameworks, for resolvers that cannot see it: what functions return, what modules
/// import into those that use them, and which calls put a prefix in front of names.
struct FrameworkResults: Sendable, Equatable {
    static let none = FrameworkResults([])

    private var types: [LanguageID: [String: String]] = [:]
    private var imports: [LanguageID: [String: [String]]] = [:]
    private let scopes: [FrameworkScopeRule]

    init(_ rules: [FrameworkResultRule], imports: [FrameworkImportRule] = [], scopes: [FrameworkScopeRule] = []) {
        self.scopes = scopes
        for rule in rules {
            for callee in rule.callees { types[rule.language, default: [:]][callee] = rule.type }
        }
        for rule in imports { self.imports[rule.language, default: [:]][rule.module, default: []] += rule.imports }
    }

    /// The type that calling `function` gives, or `nil` when no pack says.
    func type(returnedBy function: String, in language: LanguageID) -> String? { types[language]?[function] }

    /// The modules that `use module` imports, or `nil` when no pack says.
    func imports(byUsing module: String, in language: LanguageID) -> [String]? { imports[language]?[module] }

    /// What the scopes around a place put in front of the names and paths there, from the outside in.
    func prefix(
        at offset: Int, in file: FileIndexSnapshot, resolver: any FrameworkResolver
    ) -> (path: String, module: [String]) {
        var prefix = (path: "", module: [String]())
        let scopes = scopes.filter { $0.language == resolver.language }
        guard !scopes.isEmpty else { return prefix }
        let callees = Set(scopes.flatMap(\.callees))
        for call in resolver.callSites(in: file) {
            guard let body = call.body, body.offset <= offset, offset < body.end,
                  let callee = resolver.callee(of: call, in: file, among: callees) else { continue }
            for scope in scopes where scope.callees.contains(callee) {
                func value(_ selector: FrameworkArgumentSelector?, _ kind: CallArgument.Kind) -> String? {
                    selector.flatMap { selector in call.arguments.first { $0.kind == kind && selector.matches($0, of: call) }?.value }
                }
                if let path = value(scope.path, .string) { prefix.path = Self.joining(prefix.path, path) }
                if let module = value(scope.module, .name) { prefix.module.append(module) }
            }
        }
        return prefix
    }

    /// `/api/orders` for `/api` and `/orders`.
    static func joining(_ first: String, _ second: String) -> String {
        guard !first.isEmpty else { return second }
        let parts = (first.split(separator: "/") + second.split(separator: "/")).joined(separator: "/")
        return "/" + parts
    }
}

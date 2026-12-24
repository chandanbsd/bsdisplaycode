import Foundation

/// What to offer for Erlang's modules, which Elixir code calls by an atom. This reader does not read Erlang.
enum ErlangDocumentation {
    static func fallback(for dotted: String, lockFile: MixLockFile?) -> ExternalSymbolFallback? {
        let name = ElixirSymbolName(dotted)
        guard ElixirNames.isErlang(name.module) else { return nil }
        let module = String(name.module.dropFirst())
        let title = "\(name.module)\(name.member.map { ".\($0)" } ?? "")\(name.arity.map { "/\($0)" } ?? "")"
        let package = lockFile?.packages.filter { module == $0.app || module.hasPrefix($0.app + "_") }.max { $0.app.count < $1.app.count }
        guard module.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else {
            return ExternalSymbolFallback(symbolName: title, reason: "This is a module of Erlang, whose source this reader does not show.")
        }
        if let package {
            return ExternalSymbolFallback(
                symbolName: title, reason: "'\(name.module)' comes from \(package.package) \(package.version), which is written in Erlang. This reader does not read Erlang.",
                links: URL(string: "https://hexdocs.pm/\(package.package)/\(package.version)").map { [DocumentationLink(title: "\(package.package) on HexDocs", url: $0)] } ?? []
            )
        }
        return ExternalSymbolFallback(
            symbolName: title, reason: "'\(name.module)' is a module of Erlang, whose source this reader does not show.",
            links: URL(string: "https://www.erlang.org/doc/man/\(module).html").map { [DocumentationLink(title: "\(module) in the Erlang documentation", url: $0)] } ?? []
        )
    }
}

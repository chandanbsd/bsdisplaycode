import Foundation

/// What to offer for names that a Lua workspace does not set. Lua's own libraries are written in C, so their manual is
/// what there is to read, and LuaRocks states no checksums that a download could be checked against.
enum LuaDocumentation {
    /// The functions and tables that every version of Lua, or most of them, has.
    private static let standard: Set<String> = [
        "_G", "_VERSION", "assert", "collectgarbage", "dofile", "error", "getfenv", "getmetatable", "ipairs", "load", "loadfile", "loadstring",
        "module", "next", "pairs", "pcall", "print", "rawequal", "rawget", "rawlen", "rawset", "require", "select", "setfenv", "setmetatable",
        "tonumber", "tostring", "type", "unpack", "warn", "xpcall",
    ]
    private static let libraries: Set<String> = ["bit32", "coroutine", "debug", "io", "math", "os", "package", "string", "table", "utf8"]

    private static let programs: Set<String> = ["bit", "ffi", "jit", "love", "ngx", "vim"]

    /// Whether a global name belongs to Lua or to a program that runs it, also when the workspace sets one like it.
    static func covers(_ root: String) -> Bool { standard.contains(root) || libraries.contains(root) || programs.contains(root) }

    /// The functions that every string has as methods.
    static let stringMethods: Set<String> = [
        "byte", "char", "dump", "find", "format", "gmatch", "gsub", "len", "lower", "match", "pack", "packsize", "rep", "reverse", "sub", "unpack",
        "upper",
    ]

    static func fallback(for dotted: String, fromFile file: String, summary: LuaProjectSummary) -> ExternalSymbolFallback? {
        let name = dotted.replacingOccurrences(of: "()", with: "")
        let root = String(name.prefix { $0 != "." })
        let isWhole = dotted == name
        func result(_ reason: String, _ title: String, _ address: String) -> ExternalSymbolFallback {
            ExternalSymbolFallback(symbolName: name, reason: reason, links: URL(string: address).map { [DocumentationLink(title: title, url: $0)] } ?? [])
        }
        if standard.contains(name) || libraries.contains(root) {
            let version = summary.version(forFile: file) ?? "5.4"
            // What a call gives, such as the file of `io.open`, has its own part in the manual.
            let anchor = !isWhole ? (root == "io" ? "#6.8" : "") : name.contains(".") || standard.contains(name) ? "#pdf-\(name)" : ""
            return result(
                "'\(name)' belongs to Lua itself, whose libraries are written in C.", "Lua \(version) Reference Manual",
                "https://www.lua.org/manual/\(version)/manual.html\(anchor)"
            )
        }
        switch root {
        case "bit", "ffi", "jit":
            return result("'\(name)' belongs to LuaJIT.", "LuaJIT extensions", "https://luajit.org/extensions.html")
        case "vim":
            let page = name.hasPrefix("vim.api.") ? "api.html#\(name.dropFirst("vim.api.".count))()"
                : name.hasPrefix("vim.fn.") ? "vimfn.html#\(name.dropFirst("vim.fn.".count))()"
                : name.hasPrefix("vim.lsp.") ? "lsp.html#\(name)()" : name.hasPrefix("vim.treesitter.") ? "treesitter.html#\(name)()" : "lua.html#\(name)()"
            return result("'\(name)' belongs to Neovim.", "Neovim documentation", "https://neovim.io/doc/user/\(page)")
        case "love":
            return result("'\(name)' belongs to LÖVE.", "LÖVE wiki", "https://love2d.org/wiki/\(name)")
        case "ngx":
            return result("'\(name)' belongs to OpenResty.", "Lua module for nginx", "https://github.com/openresty/lua-nginx-module#readme")
        default:
            break
        }
        let package = summary.rockspecs.flatMap(\.dependencies).map { String($0.prefix { $0 != " " && $0 != ">" && $0 != "=" && $0 != "~" }) }
            .first { $0.lowercased() == root.lowercased() || $0.lowercased() == "lua\(root.lowercased())" || $0.lowercased() == "lua-\(root.lowercased())" }
        guard let package else { return nil }
        return result(
            "'\(name)' seems to come from the package \(package). LuaRocks states no checksums, so this reader does not download from it. To read it here, install it into the project with `luarocks install --tree lua_modules \(package)`.",
            "\(package) on LuaRocks", "https://luarocks.org/search?q=\(package)"
        )
    }
}

import Foundation

/// The names that Elixir gives a meaning to.
enum ElixirNames {
    /// Macros that declare something, which take its name and not a call.
    static let definitions: Set<String> = [
        "def", "defdelegate", "defexception", "defguard", "defguardp", "defimpl", "defmacro", "defmacrop", "defmodule", "defp",
        "defprotocol", "defstruct",
    ]
    static let directives: Set<String> = ["alias", "import", "require", "use"]
    static let controlWords: Set<String> = [
        "after", "case", "catch", "cond", "else", "for", "if", "raise", "receive", "rescue", "reraise", "throw", "try", "unless", "with",
    ]
    /// Shown as keywords, though they are macros.
    static let keywordMacros: Set<String> = definitions.union(directives).union(["defoverridable", "quote", "super", "unquote", "unquote_splicing"])

    /// Forms that the compiler handles itself. Their documentation is in this module.
    static let specialForms: Set<String> = [
        "__CALLER__", "__DIR__", "__ENV__", "__MODULE__", "__STACKTRACE__", "alias", "case", "cond", "for", "import", "quote", "receive",
        "require", "super", "try", "unquote", "unquote_splicing", "with",
    ]

    /// What `Kernel` offers everywhere, from every Elixir release up to 1.20.
    static let kernel: Set<String> = [
        "abs", "alias!", "apply", "binary_part", "binary_slice", "binding", "bit_size", "byte_size", "ceil", "dbg", "def", "defdelegate",
        "defexception", "defguard", "defguardp", "defimpl", "defmacro", "defmacrop", "defmodule", "defoverridable", "defp", "defprotocol",
        "defstruct", "destructure", "div", "elem", "exit", "floor", "function_exported?", "get_and_update_in", "get_in", "hd", "if", "inspect",
        "is_atom", "is_binary", "is_bitstring", "is_boolean", "is_exception", "is_float", "is_function", "is_integer", "is_list", "is_map",
        "is_map_key", "is_nil", "is_non_struct_map", "is_number", "is_pid", "is_port", "is_reference", "is_struct", "is_tuple", "length",
        "macro_exported?", "make_ref", "map_size", "match?", "max", "min", "node", "pop_in", "put_elem", "put_in", "raise", "rem", "reraise",
        "round", "self", "send", "spawn", "spawn_link", "spawn_monitor", "struct", "struct!", "tap", "then", "throw", "tl", "to_char_list",
        "to_charlist", "to_string", "to_timeout", "trunc", "tuple_size", "unless", "update_in", "use", "var!",
    ]

    /// Types that need no module.
    static let types: Set<String> = [
        "any", "arity", "as_boolean", "atom", "binary", "bitstring", "boolean", "byte", "char", "charlist", "cons", "float", "fun", "function",
        "identifier", "improper_list", "integer", "iodata", "iolist", "keyword", "list", "map", "maybe_improper_list", "mfa", "module",
        "neg_integer", "no_return", "node", "non_neg_integer", "none", "nonempty_binary", "nonempty_bitstring", "nonempty_charlist",
        "nonempty_improper_list", "nonempty_list", "nonempty_maybe_improper_list", "number", "pid", "port", "pos_integer", "reference",
        "string", "struct", "term", "timeout", "tuple",
    ]

    /// Attributes that instruct the compiler or a tool, and hold no value of the module's own.
    static let reservedAttributes: Set<String> = [
        "after_compile", "after_verify", "before_compile", "behaviour", "callback", "compile", "deprecated", "derive", "describetag",
        "dialyzer", "doc", "enforce_keys", "external_resource", "fallback_to_any", "file", "for", "impl", "macrocallback", "moduledoc", "moduletag",
        "nifs", "on_definition", "on_load", "opaque", "optional_callbacks", "protocol", "spec", "tag", "type", "typedoc", "typep", "undefined_impl_description",
        "vsn",
    ]

    /// Calls whose block declares the fields of the module's struct, and the calls in it that do.
    static let schemas: Set<String> = ["schema", "embedded_schema"]
    static let schemaFields: Set<String> = [
        "belongs_to", "embeds_many", "embeds_one", "field", "has_many", "has_one", "many_to_many",
    ]
    /// Calls that take a pattern for their last argument in front of a block.
    static let contextMacros: Set<String> = ["feature", "property", "setup", "setup_all", "test"]
    /// Calls that match their first argument.
    static let matchMacros: Set<String> = ["assert_receive", "assert_received", "destructure", "match?", "refute_receive", "refute_received"]
    /// Ecto's query macros. They bind the names in a list, and in front of `in`: `from o in Order, where: o.paid`.
    static let queryMacros: Set<String> = [
        "distinct", "dynamic", "from", "group_by", "having", "join", "limit", "offset", "or_having", "or_where", "order_by", "preload",
        "select", "select_merge", "update", "where", "windows",
    ]
    /// Calls that give a template a value under a name.
    static let assigning: Set<String> = ["assign", "assign_async", "assign_new", "stream", "stream_configure", "update"]

    /// Values that Phoenix gives every template.
    static let phoenixAssigns: Set<String> = [
        "conn", "flash", "inner_block", "inner_content", "live_action", "myself", "socket", "streams", "uploads",
    ]

    /// `total` for `total/2`.
    static func withoutArity(_ name: String) -> String { name.lastIndex(of: "/").map { String(name[..<$0]) } ?? name }

    static func lastPart(of module: String) -> String { module.split(separator: ".").last.map(String.init) ?? module }

    /// Erlang's modules are written as atoms, such as `:ets`.
    static func isErlang(_ module: String) -> Bool { module.hasPrefix(":") }
}

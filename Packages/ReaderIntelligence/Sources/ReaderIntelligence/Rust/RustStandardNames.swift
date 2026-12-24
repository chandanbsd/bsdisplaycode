import Foundation

/// What Rust makes available everywhere, and how the standard library's containers pass on what they hold. The
/// library's source is not in a workspace, so the resolver cannot read this from it.
enum RustStandardNames {
    static let primitives: Set<String> = [
        "bool", "char", "f32", "f64", "i8", "i16", "i32", "i64", "i128", "isize", "str", "u8", "u16", "u32", "u64",
        "u128", "usize",
    ]

    /// The standard library's path for a name of the prelude.
    static let prelude: [String: String] = {
        let modules: [String: [String]] = [
            "std::option::Option": ["None", "Some"], "std::result::Result": ["Err", "Ok"],
            "std::option": ["Option"], "std::result": ["Result"], "std::vec": ["Vec"], "std::boxed": ["Box"],
            "std::string": ["String", "ToString"], "std::borrow": ["ToOwned"], "std::clone": ["Clone"],
            "std::marker": ["Copy", "Send", "Sized", "Sync", "Unpin"], "std::ops": ["Drop", "Fn", "FnMut", "FnOnce"],
            "std::mem": ["align_of", "align_of_val", "drop", "size_of", "size_of_val"],
            "std::convert": ["AsMut", "AsRef", "From", "Into", "TryFrom", "TryInto"], "std::default": ["Default"],
            "std::iter": [
                "DoubleEndedIterator", "ExactSizeIterator", "Extend", "FromIterator", "IntoIterator", "Iterator",
            ],
            "std::cmp": ["Eq", "Ord", "PartialEq", "PartialOrd"], "std::fmt": ["Debug"], "std::hash": ["Hash"],
            "std::future": ["Future", "IntoFuture"],
        ]
        return Dictionary(uniqueKeysWithValues: modules.flatMap { module, names in names.map { ($0, "\(module)::\($0)") } })
    }()

    static let macros: Set<String> = [
        "assert", "assert_eq", "assert_ne", "cfg", "column", "compile_error", "concat", "dbg", "debug_assert",
        "debug_assert_eq", "debug_assert_ne", "env", "eprint", "eprintln", "file", "format", "format_args", "include",
        "include_bytes", "include_str", "line", "matches", "module_path", "option_env", "panic", "print", "println",
        "stringify", "thread_local", "todo", "unimplemented", "unreachable", "vec", "write", "writeln",
    ]

    /// Methods that any type can have through a trait of the prelude.
    static let traitMethods: [String: String] = [
        "as_ref": "std::convert::AsRef::as_ref", "as_mut": "std::convert::AsMut::as_mut",
        "clone": "std::clone::Clone::clone", "cmp": "std::cmp::Ord::cmp", "default": "std::default::Default::default",
        "eq": "std::cmp::PartialEq::eq", "from": "std::convert::From::from", "into": "std::convert::Into::into",
        "partial_cmp": "std::cmp::PartialOrd::partial_cmp", "to_owned": "std::borrow::ToOwned::to_owned",
        "to_string": "std::string::ToString::to_string", "try_from": "std::convert::TryFrom::try_from",
        "try_into": "std::convert::TryInto::try_into",
    ]

    /// Traits that have no methods besides those above and the ones an implementation writes itself.
    static let closedTraits: Set<String> = [
        "Clone", "Copy", "Debug", "Default", "Deref", "DerefMut", "Display", "Drop", "Eq", "Error", "From", "FromStr", "Hash", "Into",
        "Ord", "PartialEq", "PartialOrd", "Send", "Sync", "TryFrom", "Unpin",
    ]

    // MARK: - Containers

    /// Types whose members are those of what they hold.
    static let pointers: Set<String> = [
        "Arc", "Box", "Cow", "LazyCell", "LazyLock", "MutexGuard", "Pin", "Rc", "Ref", "RefMut", "RwLockReadGuard",
        "RwLockWriteGuard",
    ]
    static let cells: Set<String> = ["Mutex", "OnceCell", "OnceLock", "RefCell", "RwLock"]
    static let maps: Set<String> = ["BTreeMap", "HashMap", "IndexMap"]
    static let optionals: Set<String> = ["Option", "Result"]

    /// Methods that give a value of the type they are called on, or an iterator over the same elements.
    static let transparentMethods: Set<String> = [
        "as_deref", "as_deref_mut", "as_mut", "as_mut_slice", "as_ref", "as_slice", "by_ref", "chain", "clone", "cloned",
        "context", "copied", "drain", "filter", "fuse", "inspect", "into_iter", "iter", "iter_mut", "map_err", "ok",
        "ok_or", "ok_or_else", "or", "or_else", "peekable", "rev", "skip", "skip_while", "step_by", "take", "take_while",
        "to_owned", "to_vec", "with_context",
    ]
    static let unwrappingMethods: Set<String> = [
        "expect", "unwrap", "unwrap_or", "unwrap_or_default", "unwrap_or_else", "unwrap_unchecked",
    ]
    static let openingMethods: Set<String> = [
        "blocking_lock", "blocking_read", "blocking_write", "borrow", "borrow_mut", "get", "get_mut", "get_or_init",
        "into_inner", "lock", "read", "write",
    ]
    /// Methods that give one element, or one value of a map, in an `Option`.
    static let selectingMethods: Set<String> = [
        "back", "back_mut", "find", "first", "first_mut", "front", "front_mut", "get", "get_mut", "last", "last_mut",
        "max_by_key", "min_by_key", "next", "next_back", "nth", "peek", "pop", "pop_back", "pop_front", "remove",
    ]

    /// Functions of the standard library's types that return the type itself.
    static let constructors: Set<String> = [
        "default", "from", "from_iter", "from_micros", "from_millis", "from_secs", "from_str", "new", "now", "open",
        "with_capacity",
    ]
}

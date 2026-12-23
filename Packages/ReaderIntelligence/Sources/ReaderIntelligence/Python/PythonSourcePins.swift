import Foundation

/// Pinned sources for the Python standard library. Everything the reader downloads is fetched by commit,
/// never by a moving branch, and every pin is recorded with its license in `THIRD_PARTY_INVENTORY.json`.
/// Nothing here is bundled in the app.
public enum PythonSourcePins {
    public struct CPythonRelease: Hashable, Sendable {
        public let minor: String
        public let tag: String
        public let commit: String
    }

    /// The last release of each supported minor series at the time of the pin. A project that states only a
    /// minor version, or a range, gets the source of this release, and the header says so.
    public static let cpython: [CPythonRelease] = [
        CPythonRelease(minor: "3.8", tag: "v3.8.20", commit: "39b2f82717a69dde7212bc39b673b0f55c99e6a3"),
        CPythonRelease(minor: "3.9", tag: "v3.9.25", commit: "0bbaf5de9744ae1acea3e2c9ad2257d1cc68e847"),
        CPythonRelease(minor: "3.10", tag: "v3.10.22", commit: "acb4dc12b6df8615af7b43120ef601e04072f7d2"),
        CPythonRelease(minor: "3.11", tag: "v3.11.18", commit: "26badd80b6dc7786cd8fb63c3608a31f04754219"),
        CPythonRelease(minor: "3.12", tag: "v3.12.16", commit: "2c2462afc5d978d31f3d073001fc202d269917ff"),
        CPythonRelease(minor: "3.13", tag: "v3.13.18", commit: "0d4bd512fc429e3d4eacdd113c975e161f21644d"),
        CPythonRelease(minor: "3.14", tag: "v3.14.11", commit: "28de0e370c679378fe11ef1de8aecc6df1329e99"),
        CPythonRelease(minor: "3.15", tag: "v3.15.3", commit: "3c3c05ec04b647b404a16fc93ec6ab8bd2e1e2d3"),
    ]

    /// The typeshed commit whose `stdlib/` stubs the reader shows for builtins and C extensions.
    public static let typeshedCommit = "93cacbfd349f35fd174b25d1d66d8829ee5dee12"

    public static let cpythonLicense = "PSF-2.0"
    public static let typeshedLicense = "Apache-2.0"
}

/// Which CPython source to open, from what the project states about its Python version.
public enum PythonVersionSelection: Hashable, Sendable {
    /// `ref` is a tag for an exact stated release and a commit for a minor series.
    case source(ref: String, version: String, note: String?)
    case unavailable(reason: String)

    public static func select(from stated: String?) -> PythonVersionSelection {
        guard var text = stated?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return .unavailable(reason: "The project states no Python version, so no CPython source was chosen. Add `requires-python` to pyproject.toml or a `.python-version` file.")
        }
        let original = text
        if text.lowercased().hasPrefix("cpython-") { text = String(text.dropFirst("cpython-".count)) }
        if text.lowercased().contains("pypy") || text.lowercased().contains("graalpy") {
            return .unavailable(reason: "The project names \(original), which has no pinned source in this reader.")
        }

        // An exact release: `3.12.4` or `==3.12.4`.
        let exact = text.hasPrefix("==") ? String(text.dropFirst(2)) : text
        if let release = match(exact, pattern: #"^(\d+)\.(\d+)\.(\d+)$"#) {
            let minor = "\(release[0]).\(release[1])"
            guard PythonSourcePins.cpython.contains(where: { $0.minor == minor }) else { return unsupported(minor) }
            return .source(ref: "v\(exact)", version: exact, note: nil)
        }
        // A minor series: `3.12`, `3.12.*` or `==3.12.*`.
        let series = exact.replacingOccurrences(of: ".*", with: "")
        if let minorParts = match(series, pattern: #"^(\d+)\.(\d+)$"#) {
            return pinned(minor: "\(minorParts[0]).\(minorParts[1])", note: "the project states Python \(original), not a patch release")
        }
        // A range: the lowest version it allows.
        if let lower = match(text, pattern: #"(?:>=|~=|\^|~)\s*(\d+)\.(\d+)"#) {
            return pinned(minor: "\(lower[0]).\(lower[1])", note: "the project requires Python \(original), so this is the lowest series it allows")
        }
        return .unavailable(reason: "The project's Python version \"\(original)\" does not identify a CPython release to open.")
    }

    private static func pinned(minor: String, note: String) -> PythonVersionSelection {
        guard let release = PythonSourcePins.cpython.first(where: { $0.minor == minor }) else { return unsupported(minor) }
        return .source(ref: release.commit, version: String(release.tag.dropFirst()), note: note)
    }

    private static func unsupported(_ minor: String) -> PythonVersionSelection {
        .unavailable(reason: "This reader has no pinned CPython source for Python \(minor).")
    }

    private static func match(_ text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<found.numberOfRanges).compactMap { index in
            Range(found.range(at: index), in: text).map { String(text[$0]) }
        }
    }
}

/// Top-level module names of the standard library, with those typeshed stubs cover, across supported
/// versions. A name here is looked up in the pinned CPython source and stubs, not in dependencies.
public enum PythonStdlibModules {
    public static let names: Set<String> = [
        "__future__", "_collections_abc", "_thread", "_typeshed", "abc", "aifc", "annotationlib",
        "antigravity", "argparse", "array", "ast", "asynchat", "asyncio", "asyncore", "atexit", "audioop",
        "base64", "bdb", "binascii", "bisect", "builtins", "bz2", "cProfile", "calendar", "cgi", "cgitb",
        "chunk", "cmath", "cmd", "code", "codecs", "codeop", "collections", "colorsys", "compileall",
        "compression", "concurrent", "configparser", "contextlib", "contextvars", "copy", "copyreg", "crypt",
        "csv", "ctypes", "curses", "dataclasses", "datetime", "dbm", "decimal", "difflib", "dis", "distutils",
        "doctest", "email", "encodings", "ensurepip", "enum", "errno", "faulthandler", "fcntl", "filecmp",
        "fileinput", "fnmatch", "fractions", "ftplib", "functools", "gc", "genericpath", "getopt", "getpass",
        "gettext", "glob", "graphlib", "grp", "gzip", "hashlib", "heapq", "hmac", "html", "http", "idlelib",
        "imaplib", "imghdr", "imp", "importlib", "inspect", "io", "ipaddress", "itertools", "json", "keyword",
        "lib2to3", "linecache", "locale", "logging", "lzma", "mailbox", "mailcap", "marshal", "math",
        "mimetypes", "mmap", "modulefinder", "msilib", "msvcrt", "multiprocessing", "netrc", "nis", "nntplib",
        "nt", "ntpath", "nturl2path", "numbers", "opcode", "operator", "optparse", "os", "ossaudiodev",
        "pathlib", "pdb", "pickle", "pickletools", "pipes", "pkgutil", "platform", "plistlib", "poplib",
        "posix", "posixpath", "pprint", "profile", "pstats", "pty", "pwd", "py_compile", "pyclbr", "pydoc",
        "pydoc_data", "pyexpat", "queue", "quopri", "random", "re", "readline", "reprlib", "resource",
        "rlcompleter", "runpy", "sched", "secrets", "select", "selectors", "shelve", "shlex", "shutil",
        "signal", "site", "smtpd", "smtplib", "sndhdr", "socket", "socketserver", "spwd", "sqlite3",
        "sre_compile", "sre_constants", "sre_parse", "ssl", "stat", "statistics", "string", "stringprep",
        "struct", "subprocess", "sunau", "symtable", "sys", "sysconfig", "syslog", "tabnanny", "tarfile",
        "telnetlib", "tempfile", "termios", "textwrap", "this", "threading", "time", "timeit", "tkinter",
        "token", "tokenize", "tomllib", "trace", "traceback", "tracemalloc", "tty", "turtle", "turtledemo",
        "types", "typing", "typing_extensions", "unicodedata", "unittest", "urllib", "uu", "uuid", "venv",
        "warnings", "wave", "weakref", "webbrowser", "winreg", "winsound", "wsgiref", "xdrlib", "xml",
        "xmlrpc", "zipapp", "zipfile", "zipimport", "zlib", "zoneinfo",
    ]
}

/// Maps an import name to the distributions that may provide it. Most match by normalised name
/// (`flask_cors` and `flask-cors`). The table covers well-known cases where the import name differs.
public enum PythonDistributionNames {
    public static func candidates(forImport dotted: String) -> [String] {
        let parts = dotted.split(separator: ".").map(String.init)
        var result: [String] = []
        // Longest known namespace first, such as `google.protobuf`.
        for end in stride(from: min(parts.count, 3), through: 1, by: -1) {
            let prefix = parts[0..<end].joined(separator: ".")
            if let alias = aliases[prefix] { result.append(contentsOf: alias) }
        }
        if let top = parts.first { result.append(PythonPackageName.normalize(top)) }
        var seen = Set<String>()
        return result.map(PythonPackageName.normalize).filter { seen.insert($0).inserted }
    }

    static let aliases: [String: [String]] = [
        "yaml": ["PyYAML"], "PIL": ["Pillow"], "bs4": ["beautifulsoup4"], "cv2": ["opencv-python", "opencv-python-headless"],
        "sklearn": ["scikit-learn"], "skimage": ["scikit-image"], "dateutil": ["python-dateutil"],
        "dotenv": ["python-dotenv"], "jwt": ["PyJWT"], "OpenSSL": ["pyOpenSSL"], "attr": ["attrs"], "attrs": ["attrs"],
        "google.protobuf": ["protobuf"], "serial": ["pyserial"], "usb": ["pyusb"], "git": ["GitPython"],
        "MySQLdb": ["mysqlclient"], "psycopg2": ["psycopg2", "psycopg2-binary"], "magic": ["python-magic"],
        "Crypto": ["pycryptodome", "pycryptodomex"], "markdown": ["Markdown"], "jose": ["python-jose"],
        "docx": ["python-docx"], "pptx": ["python-pptx"], "slugify": ["python-slugify"], "multipart": ["python-multipart"],
        "socks": ["PySocks"], "zmq": ["pyzmq"], "lxml": ["lxml"], "nacl": ["PyNaCl"], "fitz": ["PyMuPDF"],
        "engineio": ["python-engineio"], "socketio": ["python-socketio"], "ldap": ["python-ldap"],
        "wx": ["wxPython"], "gi": ["PyGObject"], "mpl_toolkits": ["matplotlib"], "pkg_resources": ["setuptools"],
        "_yaml": ["PyYAML"], "tensorflow": ["tensorflow", "tensorflow-cpu"], "grpc": ["grpcio"],
    ]
}

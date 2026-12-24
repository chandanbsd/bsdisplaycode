import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("RustSourceStore")
struct RustSourceStoreTests {
    private static let web = ArchiveFixture.tarGz([
        "web-1.2.0/Cargo.toml": """
        [package]
        name = "web"
        version = "1.2.0"
        license = "MIT"
        [dependencies]
        web-core = "0.3"
        """,
        "web-1.2.0/src/lib.rs": "mod router;\npub mod task;\npub use task::spawn;\nverb!(get, GET);\npub use router::Router;\npub use web_core::Handler;\npub mod prelude { pub use crate::*; }\n",
        "web-1.2.0/src/task/mod.rs": "mod spawn;\npub use spawn::spawn;\n", "web-1.2.0/src/task/spawn.rs": "\npub fn spawn() {}\n",
        "web-1.2.0/src/router.rs": "pub struct Router { inner: u8 }\nimpl Router {\n    pub fn route(self) -> Self { self }\n}\n",
        "web-1.2.0/build.py": "print('never kept')\n",
        "web-1.2.0/../evil.rs": "fn evil() {}\n",
    ])
    private static let core = ArchiveFixture.tarGz([
        "web-core-0.3.1/Cargo.toml": "[package]\nname = \"web-core\"\nversion = \"0.3.1\"\nlicense = \"Apache-2.0\"\n",
        "web-core-0.3.1/src/lib.rs": "\npub trait Handler { fn call(&self); }\n",
    ])
    private static let standard = ArchiveFixture.tarGz(Dictionary(uniqueKeysWithValues: [
        "core/Cargo.toml": "[package]\nname = \"core\"\n", "core/src/lib.rs": "pub mod option;\npub mod str;\n#[macro_use]\nmod num;\n",
        "core/src/option.rs": "pub enum Option<T> { None, Some(T) }\nimpl<T> Option<T> { pub fn map(self) {} }\n",
        "core/src/str.rs": "impl str {\n    pub fn len(&self) -> usize { 0 }\n}\n", "core/src/num/mod.rs": "",
        "core/src/num/uint_macros.rs": "macro_rules! uint_impl { ($t:ty) => {\n    pub const fn pow(self) -> Self { self }\n} }\n",
        "alloc/Cargo.toml": "[package]\nname = \"alloc\"\n[dependencies]\ncore = { path = \"../core\" }\n",
        "alloc/src/lib.rs": "pub mod vec;\npub mod string;\n",
        "alloc/src/string.rs": "use core::ops;\nuse core::str;\npub struct String { vec: u8 }\nimpl ops::Deref for String { type Target = str; }\n", "alloc/src/vec.rs": "pub struct Vec<T>(T);\nimpl<T> Vec<T> { pub fn push(&mut self) {} }\n",
        "std/Cargo.toml": "[package]\nname = \"std\"\n[dependencies]\nalloc = { path = \"../alloc\" }\ncore = { path = \"../core\" }\n",
        "std/src/lib.rs": "extern crate alloc as alloc_crate;\npub use core::option;\npub use alloc_crate::vec;\npub use alloc_crate::string;\npub mod fs;\n#[macro_use]\nmod macros;\n",
        "std/src/fs.rs": "use crate::option;\npub fn read() -> option::Option<String> { None }\n",
        "std/src/macros.rs": "#[macro_export]\nmacro_rules! println { ($($arg:tt)*) => {} }\n",
    ].map { ("rust-src-1.75.0/rust-src/lib/rustlib/src/rust/library/\($0.key)", $0.value) }))

    private static func manifest(url: String = "https://static.rust-lang.org/dist/2023-12-28/rust-src-1.75.0.tar.gz") -> String {
        """
        manifest-version = "2"
        [pkg.rust]
        version = "1.75.0 (82e1608df 2023-12-21)"
        [pkg.rust-src]
        version = "1.75.0 (82e1608df 2023-12-21)"
        [pkg.rust-src.target."*"]
        available = true
        url = "\(url)"
        hash = "\(ContentHash.hex(of: standard))"
        [pkg.rust-std]
        version = "x"
        """
    }

    private func transport() -> FakeTransport {
        let transport = FakeTransport()
        transport.serve("https://static.crates.io/crates/web/web-1.2.0.crate", Self.web)
        transport.serve("https://static.crates.io/crates/web-core/web-core-0.3.1.crate", Self.core)
        for channel in ["1.75", "1.75.0"] {
            transport.serve("https://static.rust-lang.org/dist/channel-rust-\(channel).toml", text: Self.manifest())
        }
        transport.serve("https://static.rust-lang.org/dist/2023-12-28/rust-src-1.75.0.tar.gz", Self.standard)
        return transport
    }

    private func summary(
        checksum: String = ContentHash.hex(of: web), lock: Bool = true, requirement: String = "1", extra: [String: String] = [:]
    ) -> RustProjectSummary {
        var manifests = ["Cargo.toml": """
        [package]
        name = "app"
        version = "0.1.0"
        rust-version = "1.75"
        [dependencies]
        web = "\(requirement)"
        fork = { git = "https://example.com/fork" }
        """]
        if lock {
            manifests["Cargo.lock"] = """
            [[package]]
            name = "app"
            version = "0.1.0"
            dependencies = ["fork", "web"]
            [[package]]
            name = "fork"
            version = "0.1.0"
            source = "git+https://example.com/fork#abc"
            [[package]]
            name = "web"
            version = "1.2.0"
            source = "registry+https://github.com/rust-lang/crates.io-index"
            checksum = "\(checksum)"
            dependencies = ["web-core 0.3.1"]
            [[package]]
            name = "web-core"
            version = "0.3.1"
            source = "registry+https://github.com/rust-lang/crates.io-index"
            checksum = "\(ContentHash.hex(of: Self.core))"
            [[package]]
            name = "web-core"
            version = "0.2.0"
            source = "registry+https://github.com/rust-lang/crates.io-index"
            checksum = "00"
            """
        }
        return RustProjectSummary(manifests: manifests.merging(extra) { $1 })
    }

    private func follow(
        _ path: String, _ store: RustSourceStore, _ summary: RustProjectSummary, from file: String = "src/main.rs"
    ) async throws -> String {
        switch await store.locate(ExternalSymbolReference(language: .rust, dotted: path), fromFile: file, summary: summary) {
        case .found(let location):
            let line = try LibraryLookupLine(fileURL: location.fileURL, offset: location.offset)
            return "\(location.packageName) \(location.version) (\(location.license)): \(line)"
        case .unavailable(let reason):
            return reason
        }
    }

    @Test("Opens a dependency at its locked version, through re-exports into other crates")
    func dependencies() async throws {
        let folder = try TemporaryDirectory()
        let store = RustSourceStore(directory: folder.url, transport: transport())
        #expect(try await follow("web::Router", store, summary()) == "web 1.2.0 (MIT): pub struct Router { inner: u8 }")
        #expect(try await follow("web::Router::route", store, summary()) == "web 1.2.0 (MIT): pub fn route(self) -> Self { self }")
        #expect(try await follow("web::prelude::Router", store, summary()) == "web 1.2.0 (MIT): pub struct Router { inner: u8 }")
        #expect(try await follow("web::Handler", store, summary()) == "web-core 0.3.1 (Apache-2.0): pub trait Handler { fn call(&self); }")
        #expect(try await follow("web::spawn", store, summary()) == "web 1.2.0 (MIT): pub fn spawn() {}")
        #expect(try await follow("web::get", store, summary()) == "web 1.2.0 (MIT): verb!(get, GET);")
        #expect(try await follow("web", store, summary()) == "web 1.2.0 (MIT): mod router;")
        // Only source and the manifest are kept, and nothing leaves the crate's folder.
        let kept = Set(FileManager.default.subpaths(atPath: folder.url.path)!.map { ($0 as NSString).lastPathComponent })
        #expect(kept.isSuperset(of: ["lib.rs", "router.rs", "Cargo.toml"]))
        #expect(kept.isDisjoint(with: ["build.py", "evil.rs"]))
    }

    @Test("Opens the standard library at the version the project states")
    func standardLibrary() async throws {
        let store = RustSourceStore(directory: try TemporaryDirectory().url, transport: transport())
        let prefix = "Rust standard library 1.75.0 (MIT OR Apache-2.0): "
        for (path, line) in [
            ("std::option::Option::Some", "pub enum Option<T> { None, Some(T) }"),
            ("std::option::Option::map", "impl<T> Option<T> { pub fn map(self) {} }"),
            ("std::vec::Vec::push", "impl<T> Vec<T> { pub fn push(&mut self) {} }"), ("std::println", "macro_rules! println { ($($arg:tt)*) => {} }"),
            ("std::primitive::str::len", "pub fn len(&self) -> usize { 0 }"),
            ("std::string::String::len", "pub fn len(&self) -> usize { 0 }"), ("std::fs::read()?.len", "pub fn len(&self) -> usize { 0 }"),
            ("std::primitive::u32::pow", "pub const fn pow(self) -> Self { self }"),
        ] {
            #expect(try await follow(path, store, summary()) == prefix + line)
        }
        #expect(try await follow("std::nothing", store, summary()).contains("was not found in Rust standard library 1.75.0"))
    }

    @Test("Says why a version was chosen, or why none was")
    func versions() async throws {
        let store = RustSourceStore(directory: try TemporaryDirectory().url, transport: transport())
        let name = ExternalSymbolReference(language: .rust, dotted: "std::option::Option")
        guard case .found(let oldest) = await store.locate(name, fromFile: "src/main.rs", summary: summary()) else { Issue.record("not found"); return }
        #expect(oldest.note?.contains("oldest version it allows") == true)
        let pinned = summary(extra: ["rust-toolchain.toml": "[toolchain]\nchannel = \"1.75.0\"\n"])
        guard case .found(let exact) = await store.locate(name, fromFile: "src/main.rs", summary: pinned) else { Issue.record("not found"); return }
        #expect(exact.note == nil)
        let stable = summary(extra: ["rust-toolchain": "stable\n"])
        #expect(try await follow("std::option::Option", store, stable).contains("'stable' channel"))
        let silent = RustProjectSummary(manifests: ["Cargo.toml": "[package]\nname = \"a\"\n"])
        #expect(try await follow("std::option::Option", store, silent).contains("states no Rust version"))
    }

    @Test("Never opens a version that the project does not fix")
    func unpinned() async throws {
        let store = RustSourceStore(directory: try TemporaryDirectory().url, transport: transport())
        #expect(try await follow("web::Router", store, summary(lock: false)).contains("not fixed to one version"))
        #expect(try await follow("fork::X", store, summary()).contains("crates.io only"))
        #expect(try await follow("missing::X", store, summary()).contains("Cargo.toml declares"))
    }

    @Test("A crate in a folder outside the workspace is never looked up by its name", arguments: [
        ("web = { path = \"../web\" }", "", true), ("web = { path = \"../web\", version = \"=1.2.0\" }", "", false),
        ("web = \"1\"", "[patch.crates-io]\nweb = { path = \"../web\" }", true),
        // Only the lock file says that this one has no source.
        ("web = \"1\"", "", true),
    ])
    func localCrate(dependency: String, rest: String, isLocked: Bool) async throws {
        var manifests = ["Cargo.toml": "[package]\nname = \"app\"\n[dependencies]\n\(dependency)\n\(rest)\n"]
        if isLocked { manifests["Cargo.lock"] = "[[package]]\nname = \"web\"\nversion = \"1.2.0\"\n" }
        let summary = RustProjectSummary(manifests: manifests)
        let transport = transport()
        let store = RustSourceStore(directory: try TemporaryDirectory().url, transport: transport)
        #expect(try await follow("web::Router", store, summary).contains("folder outside this workspace"))
        _ = await store.downloadDependencies(of: summary)
        #expect(!transport.requests.contains { "\($0)".contains("crates.io") })
    }

    @Test("A crate from Git or another registry is never looked up on crates.io, with or without a lock file", arguments: [
        ("web = { version = \"=1.2.0\", registry = \"corp\" }", "", "the registry 'corp'"),
        ("web = { version = \"=1.2.0\", registry-index = \"https://corp.example/index\" }", "", "https://corp.example/index"),
        ("web = { version = \"=1.2.0\", git = \"https://corp.example/web\" }", "", "https://corp.example/web"),
        ("web = \"=1.2.0\"", "[patch.crates-io]\nweb = { git = \"https://corp.example/web\" }", "https://corp.example/web"),
        ("web = \"=1.2.0\"", "[patch.crates-io]\nours = { package = \"web\", registry = \"corp\" }", "the registry 'corp'"),
        ("web = \"=1.2.0\"", "[patch.\"https://github.com/rust-lang/crates.io-index\"]\nweb = { path = \"../web\" }", "folder outside"),
        ("web = \"=1.2.0\"", "[patch.crates-io]\nweb = { path = \"../web\" }", "folder outside"),
    ], [false, true])
    func otherSources(_ crate: (dependency: String, rest: String, reason: String), isLocked: Bool) async throws {
        var manifests = ["Cargo.toml": "[package]\nname = \"app\"\n[dependencies]\n\(crate.dependency)\n\(crate.rest)\n"]
        // The lock file is older than the manifest, or lists the crate because another one uses it.
        if isLocked {
            manifests["Cargo.lock"] = """
            [[package]]
            name = "web"
            version = "1.2.0"
            source = "registry+https://github.com/rust-lang/crates.io-index"
            """
        }
        let summary = RustProjectSummary(manifests: manifests)
        let transport = transport()
        let store = RustSourceStore(directory: try TemporaryDirectory().url, transport: transport)
        #expect(try await follow("web::Router", store, summary).contains(crate.reason))
        #expect(await store.downloadDependencies(of: summary)["web"]?.contains(crate.reason) != false)
        #expect(!transport.requests.contains { "\($0)".contains("crates.io") })
    }

    @Test("Two registries can publish the same version, and then the lock file's first one is not taken for the right one")
    func sameVersionTwice() async throws {
        let entry = "[[package]]\nname = \"web\"\nversion = \"1.2.0\"\nsource = "
        let transport = transport()
        let store = RustSourceStore(directory: try TemporaryDirectory().url, transport: transport)
        let summary = RustProjectSummary(manifests: [
            "Cargo.toml": "[package]\nname = \"app\"\n[dependencies]\nweb = \"1\"\n",
            "Cargo.lock": """
            [[package]]
            name = "app"
            version = "0.1.0"
            dependencies = ["web 1.2.0 (registry+https://corp.example/index)"]
            \(entry)"registry+https://github.com/rust-lang/crates.io-index"
            \(entry)"registry+https://corp.example/index"
            """,
        ])
        #expect(try await follow("web::Router", store, summary).contains("does not say which one"))
        #expect(transport.requests.isEmpty)
    }

    @Test("An exact requirement is enough without a lock file, with the checksum from the crates.io index")
    func exactRequirement() async throws {
        let transport = transport()
        transport.serve("https://index.crates.io/3/w/web", text: """
        {"name":"web","vers":"1.1.0","cksum":"00"}
        {"name":"web","vers":"1.2.0","cksum":"\(ContentHash.hex(of: Self.web))"}
        """)
        let store = RustSourceStore(directory: try TemporaryDirectory().url, transport: transport)
        #expect(try await follow("web::Router", store, summary(lock: false, requirement: "=1.2.0")).hasPrefix("web 1.2.0"))
        // Naming crates.io, or patching another crate, changes nothing.
        let named = RustProjectSummary(manifests: ["Cargo.toml": """
        [package]
        name = "app"
        [dependencies]
        web = { version = "=1.2.0", registry = "crates-io" }
        [patch.crates-io]
        other = { git = "https://corp.example/other" }
        """])
        #expect(try await follow("web::Router", store, named).hasPrefix("web 1.2.0"))
    }

    @Test("Refuses an archive that is not the one that was published")
    func integrity() async throws {
        let folder = try TemporaryDirectory()
        let store = RustSourceStore(directory: folder.url, transport: transport())
        #expect(try await follow("web::Router", store, summary(checksum: String(repeating: "0", count: 64))).contains("SHA-256"))
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "crates/web/1.2.0").path))
        #expect(RustToolchain.source(in: Self.manifest(url: "https://example.com/rust-src.tar.gz")) == nil)
    }

    @Test("A lock file cannot name a place outside the folder for downloads")
    func escapingNames() async throws {
        let folder = try TemporaryDirectory()
        let outside = folder.url.appending(path: "Repositories/1.2.0")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let transport = FakeTransport()
        for (name, version) in [("../../Repositories", "1.2.0"), ("web", "../../../Repositories/1.2.0"), ("/tmp/x", "1")] {
            // Even when the address leads to a real archive with the right checksum.
            transport.serve(URL(string: "https://static.crates.io/crates/\(name)/\(name)-\(version).crate")!.absoluteString, Self.web)
            let summary = RustProjectSummary(manifests: [
                "Cargo.toml": "[package]\nname = \"app\"\n[dependencies]\nweb = { version = \"1\", package = \"\(name)\" }\n",
                "Cargo.lock": "[[package]]\nname = \"\(name)\"\nversion = \"\(version)\"\nsource = \"registry+https://github.com/rust-lang/crates.io-index\"\nchecksum = \"\(ContentHash.hex(of: Self.web))\"\n",
            ])
            let store = RustSourceStore(directory: folder.url.appending(path: "RustSources"), transport: transport)
            #expect(try await follow("web::Router", store, summary).contains("does not accept"))
        }
        #expect(transport.requests.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "RustSources").path))
    }

    @Test("What was downloaded is read again without a connection")
    func offline() async throws {
        let folder = try TemporaryDirectory()
        let online = transport()
        let failures = await RustSourceStore(directory: folder.url, transport: online).downloadDependencies(of: summary())
        #expect(failures.keys.sorted() == ["fork"])
        let offline = FakeTransport()
        offline.goOffline()
        let store = RustSourceStore(directory: folder.url, transport: offline)
        #expect(try await follow("web::Handler", store, summary()).hasPrefix("web-core 0.3.1"))
        #expect(try await follow("std::vec::Vec", store, summary()).hasPrefix("Rust standard library"))
        #expect(offline.requests.isEmpty)

        let empty = RustSourceStore(directory: try TemporaryDirectory().url, transport: offline)
        #expect(try await follow("web::Router", empty, summary()).contains("Connect once"))
    }

    @Test("Reads the version out of what a project states", arguments: [
        ("1.75.0", "1.75.0"), ("1.75", "1.75"), ("nightly-2024-01-01", "nightly-2024-01-01"),
        ("1.75.0-aarch64-apple-darwin", "1.75.0"), ("nightly", nil), ("beta", nil), ("my-fork", nil),
    ])
    func channels(channel: String, name: String?) {
        guard case .release(let release, _) = RustToolchain.select(channel: channel, oldest: "1.60") else {
            #expect(name == nil)
            return
        }
        #expect(release.name == name)
    }
}

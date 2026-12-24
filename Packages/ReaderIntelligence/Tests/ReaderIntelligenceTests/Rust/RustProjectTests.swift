import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("RustProject")
struct RustProjectTests {
    private static let manifests = [
        "Cargo.toml": """
        [workspace]
        members = ["crates/*"]
        [workspace.package]
        version = "2.1.0"
        rust-version = "1.75"
        license = "MIT"
        [workspace.dependencies]
        serde = { version = "1.0", features = ["derive"] }
        core-types = { path = "crates/types" }
        [patch.crates-io]
        serde_json = { path = "crates/json" }
        """,
        "crates/api/Cargo.toml": """
        [package]
        name = "shop-api"
        version.workspace = true
        rust-version.workspace = true
        license = { workspace = true }
        edition = "2021"
        [lib]
        name = "shop"
        [[bin]]
        name = "serve"
        path = "src/serve.rs"
        [features]
        default = ["json"]
        json = ["dep:serde_json"]
        [dependencies]
        serde.workspace = true
        core-types = { workspace = true }
        renamed = { package = "real-name", version = "=1.2.3" }
        serde_json = { version = "1", optional = true }
        from-git = { git = "https://example.com/x.git" }
        [dev-dependencies]
        tempfile = "3"
        [build-dependencies]
        cc = "1"
        [target.'cfg(unix)'.dependencies]
        libc = "0.2"
        """,
        "crates/types/Cargo.toml": "[package]\nname = \"core-types\"\nversion = \"0.1.0\"\n",
    ]

    @Test("Reads packages with what they inherit from their workspace")
    func packages() throws {
        let packages = CargoParser.packages(in: Self.manifests)
        #expect(packages.map(\.name) == ["shop-api", "core-types"])
        let api = try #require(packages.first)
        #expect(api.version == "2.1.0" && api.rustVersion == "1.75" && api.license == "MIT" && api.edition == "2021")
        #expect(api.features == ["default": ["json"], "json": ["dep:serde_json"]])
        let described = api.dependencies.map { "\($0.kind.rawValue) \($0.name)=\($0.package) \($0.requirement ?? "-") \($0.directory ?? "-") \($0.target ?? "")" }
        #expect(described == [
            "normal core_types=core-types - crates/types ", "normal from_git=from-git - - ",
            "normal renamed=real-name =1.2.3 - ", "normal serde=serde 1.0 - ", "normal serde_json=serde_json 1 crates/json ",
            "development tempfile=tempfile 3 - ", "build cc=cc 1 - ", "normal libc=libc 0.2 - cfg(unix)",
        ])
        #expect(api.dependencies.first { $0.name == "renamed" }?.exactVersion == "1.2.3")
        #expect(api.dependencies.first { $0.name == "serde" }?.exactVersion == nil)
    }

    @Test("Finds the targets a manifest names and those Cargo finds by itself")
    func targets() throws {
        let api = try #require(CargoParser.packages(in: Self.manifests).first)
        let files: Set<String> = Set([
            "src/lib.rs", "src/main.rs", "src/serve.rs", "src/bin/tool.rs", "src/bin/multi/main.rs", "src/bin/multi/part.rs",
            "examples/demo.rs", "tests/it.rs", "tests/common/mod.rs", "benches/speed.rs", "build.rs",
        ].map { "crates/api/\($0)" })
        #expect(api.targets(in: files).map { "\($0.kind.rawValue) \($0.crateName)" } == [
            "binary serve", "library shop", "binary shop_api", "buildScript build", "binary multi", "binary tool",
            "example demo", "test it", "benchmark speed",
        ])
    }

    @Test("Reads lock files of every version, and toolchain files of both kinds")
    func locksAndToolchains() {
        let lock = CargoParser.lockFile("""
        version = 3
        [[package]]
        name = "app"
        version = "0.1.0"
        dependencies = ["rand 0.8.5", "serde"]
        [[package]]
        name = "rand"
        version = "0.8.5"
        source = "registry+https://github.com/rust-lang/crates.io-index"
        checksum = "abc"
        [[package]]
        name = "fork"
        version = "1.0.0"
        source = "git+https://example.com/fork#123"
        """, at: "Cargo.lock")
        #expect(lock.crates.map(\.source) == [.local, .cratesIO, .other("git+https://example.com/fork#123")])
        #expect(lock.crates[0].dependencies == ["rand 0.8.5", "serde"] && lock.crates[1].checksum == "abc")

        let old = CargoParser.lockFile("""
        [[package]]
        name = "log"
        version = "0.4.0"
        source = "registry+https://github.com/rust-lang/crates.io-index"
        [metadata]
        "checksum log 0.4.0 (registry+https://github.com/rust-lang/crates.io-index)" = "def"
        """, at: "Cargo.lock")
        #expect(old.crates[0].checksum == "def")

        #expect(CargoParser.toolchain("[toolchain]\nchannel = \"1.75.0\"\n") == "1.75.0")
        #expect(CargoParser.toolchain("nightly-2024-01-01\n") == "nightly-2024-01-01")
        #expect(CargoParser.toolchain("[toolchain]\npath = \"/x\"\n") == nil)
    }

    @Test("Malformed manifests give what can be read")
    func malformed() {
        #expect(CargoParser.packages(in: ["Cargo.toml": "[package\nname = "]).isEmpty)
        #expect(CargoParser.packages(in: ["Cargo.toml": "[package]\nname = \"a\"\n[dependencies]\nx = 3\ny = {}\n"]).first?.dependencies.count == 2)
        #expect(CargoParser.lockFile("[[package]]\nname = 1", at: "Cargo.lock").crates.isEmpty)
    }

    @Test("A crate copied into the repository opens there")
    func vendored() async {
        let fixture = await SourceFixture([
            "Cargo.toml": "[package]\nname = \"app\"\n[dependencies]\nlog = \"0.4\"\n",
            "src/lib.rs": "use log::Level;\n", "vendor/log/Cargo.toml": "[package]\nname = \"log\"\nversion = \"0.4.1\"\n",
            "vendor/log/src/lib.rs": "\npub enum Level { Info }\n",
        ])
        #expect(await fixture.follow("Level", in: "log::Level", "src/lib.rs") == "vendor/log/src/lib.rs:2")
    }

    @Test("Finds programs, and skips the folder where Cargo builds")
    func workspace() async throws {
        let folder = try TemporaryDirectory()
        for (path, text) in [
            "Cargo.toml": "[package]\nname = \"app\"\n", "src/main.rs": "mod util;\nfn main() {}\n", "src/util.rs": "fn main() {}\n",
            "src/bin/tool.rs": "fn main() {}\n", "target/CACHEDIR.TAG": "Signature: 8a477f597d28d172789f06886806bc55",
            "target/debug/build/out.rs": "fn generated() {}\n",
        ] {
            let url = folder.url.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let directory = try WorkspaceDirectory(root: folder.url)
        #expect(directory.paths == ["Cargo.toml", "src/bin/tool.rs", "src/main.rs", "src/util.rs"])

        var summary = RustProjectSummary(manifests: ["Cargo.toml": "[package]\nname = \"app\"\n"])
        summary.readTargets(from: try directory.paths.filter { $0.hasSuffix(".rs") }.map {
            RustLanguageProvider().index(source: try directory.text(at: $0), path: $0, contentHash: "")
        })
        #expect(summary.entryPoints.map { "\($0.filePath):\($0.line)" } == ["src/bin/tool.rs:1", "src/main.rs:2"])
    }
}

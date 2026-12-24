import Foundation
import Testing
@testable import ReaderIntelligence

/// Downloads from the real registries. Skipped unless `LIVE_TESTS=1`, so CI stays offline.
@Suite("LiveSources", .enabled(if: ProcessInfo.processInfo.environment["LIVE_TESTS"] == "1"))
struct LiveSourcesTests {
    /// Prints where a name leads, and returns the line.
    static func show(_ lookup: LibraryLookup, _ name: String, _ seconds: Double) -> String? {
        switch lookup {
        case .found(let location):
            let line = try? LibraryLookupLine(fileURL: location.fileURL, offset: location.offset)
            print("LIVE \(name) → \(location.packageName) \(location.version) \(location.license) in \(String(format: "%.2f", seconds)) s: \(line ?? "?")")
            return line
        case .unavailable(let reason):
            print("LIVE \(name) → UNAVAILABLE \(reason)")
            return nil
        }
    }

    @Test("Go's standard library and modules")
    func go() async throws {
        let folder = try TemporaryDirectory()
        let store = GoSourceStore(directory: folder.url, transport: HTTPSSourceTransport())
        // Without a go.sum, the checksums come from Go's public database.
        let summary = GoProjectSummary(manifests: ["go.mod": """
        module app
        go 1.22.3
        require (
        \tgithub.com/gin-gonic/gin v1.10.0
        \tgithub.com/BurntSushi/toml v1.3.2
        \tgopkg.in/yaml.v3 v3.0.1
        \tgorm.io/gorm v1.25.10
        \tgithub.com/labstack/echo/v4 v4.12.0
        )
        """])
        for name in [
            "fmt.Println", "net/http.Server.ListenAndServe", "net/http.ResponseWriter.Header().Set", "net/http.Get()#0.Body.Close",
            "builtin.len", "builtin.error.Error", "context", "os.Open()#0.Read", "strings.Builder.WriteString", "time.Now().Add",
            "encoding/json.NewDecoder().Decode",
            "github.com/gin-gonic/gin.Default", "github.com/gin-gonic/gin.Engine.GET", "github.com/gin-gonic/gin.Context.JSON",
            "github.com/BurntSushi/toml.Decode", "gopkg.in/yaml.v3.Unmarshal", "gorm.io/gorm.DB.Preload", "gorm.io/gorm.DB.Where().Find", "gorm.io/gorm.DB.DB()#0.Close",
            "gorm.io/gorm.DB.Callback().Create().Before",
            "github.com/labstack/echo/v4.New().GET",
        ] {
            let started = Date()
            let lookup = await store.locate(ExternalSymbolReference(language: .go, dotted: name), fromFile: "main.go", summary: summary)
            #expect(Self.show(lookup, name, Date().timeIntervalSince(started)) != nil, "\(name)")
        }
    }

    @Test("Rust's standard library and crates")
    func rust() async throws {
        let folder = try TemporaryDirectory()
        let store = RustSourceStore(directory: folder.url, transport: HTTPSSourceTransport())
        let crates = [
            ("serde", "1.0.228"), ("serde_core", "1.0.228"), ("serde_derive", "1.0.228"), ("axum", "0.8.9"), ("axum-core", "0.5.6"),
            ("tokio", "1.53.3"), ("tokio-macros", "2.6.0"),
        ]
        var manifest = "[package]\nname = \"app\"\nrust-version = \"1.90\"\n[dependencies]\n"
        var lock = ""
        for (name, version) in crates {
            manifest += "\(name) = \"1\"\n"
            lock += "[[package]]\nname = \"\(name)\"\nversion = \"\(version)\"\nsource = \"registry+https://github.com/rust-lang/crates.io-index\"\n"
        }
        let summary = RustProjectSummary(manifests: ["Cargo.toml": manifest, "Cargo.lock": lock])
        for name in [
            "std::collections::HashMap", "std::collections::HashMap::insert", "std::vec::Vec::push", "std::option::Option::map",
            "std::string::String::len", "std::primitive::str::trim", "std::primitive::slice::iter", "std::primitive::u32::pow",
            "std::println", "std::vec", "std::clone::Clone::clone", "std::sync::Arc::new", "std::io::Read", "std::fmt::Display",
            "std::iter::Iterator::map", "std::fs::read_to_string", "std::result::Result::Ok", "std::sync::Mutex::lock",
            "serde::Serialize", "serde::de::Deserialize", "axum::Router::route", "axum::routing::get", "axum::Json", "axum::extract::State",
            "std::env::args().next", "std::fs::read_to_string()?.trim", "tokio::net::TcpListener::bind()^?.accept",
            "tokio::main", "tokio::spawn", "tokio::sync::mpsc::channel", "tokio::net::TcpListener::bind", "tokio::select",
        ] {
            let started = Date()
            let lookup = await store.locate(ExternalSymbolReference(language: .rust, dotted: name), fromFile: "src/main.rs", summary: summary)
            #expect(Self.show(lookup, name, Date().timeIntervalSince(started)) != nil, "\(name)")
        }
    }

    /// `LIVE_LOCK` names a `mix.lock` of a Phoenix project with LiveView and Ecto.
    @Test("Elixir's standard library and packages", .enabled(if: ProcessInfo.processInfo.environment["LIVE_LOCK"] != nil))
    func elixir() async throws {
        let folder = try TemporaryDirectory()
        let store = ElixirSourceStore(directory: folder.url, transport: HTTPSSourceTransport())
        let lock = try String(contentsOfFile: try #require(ProcessInfo.processInfo.environment["LIVE_LOCK"]), encoding: .utf8)
        let summary = ElixirProjectSummary(manifests: ["mix.exs": "[app: :app, elixir: \"~> 1.17\"]", "mix.lock": lock])
        for name in [
            "Enum.map/2", "Kernel.if/2", "Kernel.SpecialForms.case/2", "GenServer.call/2", "t:String.t", "Mix.Task", "ExUnit.Assertions.assert/1",
            "Logger.info/1", "ArgumentError", "Phoenix.Router.get/3", "Phoenix.LiveView.Router.live/3", "Phoenix.Component.assign/3", "Plug.Conn.put_status/2",
            "Phoenix.Controller.render/3", "Ecto.Query.from/2", "Ecto.Repo.get/2", "Ecto.Migration.create/2", "Ecto.Schema.field/2", "t:Ecto.Changeset.t",
            "Phoenix.Component.Declarative.button/1|Phoenix.LiveView.JS.push/1", "Phoenix.PubSub.subscribe/2", "Phoenix.HTML.raw/1", "Jason.encode!/1",
        ] {
            let started = Date()
            let lookup = await store.locate(ExternalSymbolReference(language: .elixir, dotted: name), fromFile: "lib/a.ex", summary: summary)
            #expect(Self.show(lookup, name, Date().timeIntervalSince(started)) != nil, "\(name)")
        }
    }

    /// Reads sources that the app or an earlier run saved. Run it where the system refuses connections, to see what a
    /// reader without a network sees:
    ///
    ///     sandbox-exec -p '(version 1)(allow default)(deny network*)' swift test --disable-sandbox --skip-build ...
    ///
    /// `LIVE_SAVED` names a folder with the app's `RustSources` and `GoSources`, which must hold axum 0.3.4 and gin 1.10.0.
    @Test("Saved sources open without a network, and others say what to do", .enabled(if: saved != nil))
    func withoutNetwork() async throws {
        let folder = URL(fileURLWithPath: try #require(Self.saved))
        await #expect(throws: (any Error).self) {
            _ = try await HTTPSSourceTransport().get(URL(string: "https://static.crates.io/crates/log/log-0.4.20.crate")!, maxBytes: 1 << 20)
        }
        let rust = RustSourceStore(directory: folder.appending(path: "RustSources"), transport: HTTPSSourceTransport())
        let crates = RustProjectSummary(manifests: [
            "Cargo.toml": "[package]\nname = \"app\"\n[dependencies]\naxum = \"0.3\"\nlog = \"0.4\"\n",
            "Cargo.lock": ["axum 0.3.4", "log 0.4.20"].map { $0.split(separator: " ") }.map {
                "[[package]]\nname = \"\($0[0])\"\nversion = \"\($0[1])\"\nsource = \"registry+https://github.com/rust-lang/crates.io-index\"\nchecksum = \"00\"\n"
            }.joined(),
        ])
        let go = GoSourceStore(directory: folder.appending(path: "GoSources"), transport: HTTPSSourceTransport())
        let modules = GoProjectSummary(manifests: [
            "go.mod": "module app\ngo 1.21\nrequire github.com/gin-gonic/gin v1.10.0\nrequire github.com/BurntSushi/toml v1.3.2\n",
        ])
        func rustLine(_ name: String) async -> String? {
            Self.show(await rust.locate(ExternalSymbolReference(language: .rust, dotted: name), fromFile: "src/main.rs", summary: crates), name, 0)
        }
        func goLine(_ name: String) async -> String? {
            Self.show(await go.locate(ExternalSymbolReference(language: .go, dotted: name), fromFile: "main.go", summary: modules), name, 0)
        }
        #expect(await rustLine("axum::Router::route") != nil)
        #expect(await goLine("github.com/gin-gonic/gin.Default") != nil)
        #expect(await goLine("database/sql.DB.Close") != nil)
        // What was never downloaded is refused with a way forward, and is not looked for elsewhere.
        #expect(await rustLine("log::info") == nil)
        #expect(await goLine("github.com/BurntSushi/toml.Decode") == nil)
    }

    /// The same for the app's `ElixirSources`, in the folder that `LIVE_SAVED_ELIXIR` names. `LIVE_LOCK` is the lock file of
    /// the project they were downloaded for, which must use Elixir 1.14.0, Phoenix LiveView and Ecto.
    @Test("Saved Elixir sources open without a network", .enabled(if: ProcessInfo.processInfo.environment["LIVE_SAVED_ELIXIR"] != nil))
    func elixirWithoutNetwork() async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try #require(environment["LIVE_SAVED_ELIXIR"]))
        await #expect(throws: (any Error).self) {
            _ = try await HTTPSSourceTransport().get(URL(string: "https://repo.hex.pm/tarballs/jason-1.4.4.tar")!, maxBytes: 1 << 20)
        }
        let store = ElixirSourceStore(directory: folder, transport: HTTPSSourceTransport())
        let lock = try String(contentsOfFile: try #require(environment["LIVE_LOCK"]), encoding: .utf8)
        let summary = ElixirProjectSummary(manifests: [
            "mix.exs": "[app: :app, elixir: \"~> 1.14\"]", "mix.lock": lock,
        ])
        for name in ["Enum.map/2", "Phoenix.LiveView.put_flash/3", "Ecto.Query.from/2"] {
            let lookup = await store.locate(ExternalSymbolReference(language: .elixir, dotted: name), fromFile: "lib/a.ex", summary: summary)
            #expect(Self.show(lookup, name, 0) != nil, "\(name)")
        }
    }

    private static let saved = ProcessInfo.processInfo.environment["LIVE_SAVED"]
}

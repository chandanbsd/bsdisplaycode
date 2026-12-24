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
}

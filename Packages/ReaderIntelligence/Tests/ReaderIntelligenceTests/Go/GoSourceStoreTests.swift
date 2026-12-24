import CryptoKit
import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("GoSourceStore")
struct GoSourceStoreTests {
    private static let files = [
        "example.com/Web@v1.2.0/go.mod": "module example.com/Web\n",
        "example.com/Web@v1.2.0/LICENSE": "MIT License\n\nPermission is hereby granted, free of charge, to any person\n",
        "example.com/Web@v1.2.0/web.go": """
        package web

        import (
        \t"net/http"

        \t"example.com/Web/internal/tree"
        )

        type Engine struct {
        \t*tree.Node
        \tServer *http.Server
        }

        func New() *Engine { return nil }

        func (e *Engine) Run() error { return nil }
        """,
        "example.com/Web@v1.2.0/web_test.go": "package web\n",
        "example.com/Web@v1.2.0/internal/tree/tree.go": "package tree\n\ntype Node struct{ Depth int }\n",
    ]
    private static let module = ArchiveFixture.zip(files)

    /// Go's `h1`: the checksum of a list of every file with its own.
    private static let checksum: String = {
        let list = files.sorted { $0.key < $1.key }.map { "\(ContentHash.hex(of: $0.value))  \($0.key)\n" }.joined()
        return "h1:" + Data(SHA256.hash(data: Data(list.utf8))).base64EncodedString()
    }()

    private static let standard = ArchiveFixture.tarGz([
        "go/src/net/http/server.go": """
        package http

        import "io"

        type Server struct{ Addr string }

        func (s *Server) Close() error { return nil }

        type Response struct{ Body io.ReadCloser }

        func Get(url string) (resp *Response, err error) { return nil, nil }
        """,
        "go/src/io/io.go": "package io\n\ntype Closer interface {\n\tClose() error\n}\n\ntype ReadCloser interface {\n\tCloser\n}\n",
        "go/src/builtin/builtin.go": "package builtin\n\ntype error interface {\n\tError() string\n}\n\nfunc len(v Type) int\n",
        "go/src/open_linux.go": "package src\n", "go/src/cmd/tool/main.go": "package main\n", "go/README.md": "",
    ])

    private func transport() -> FakeTransport {
        let transport = FakeTransport()
        transport.serve("https://proxy.golang.org/example.com/!web/@v/v1.2.0.zip", Self.module)
        transport.serve("https://dl.google.com/go/go1.22.0.src.tar.gz", Self.standard)
        transport.serve("https://dl.google.com/go/go1.22.0.src.tar.gz.sha256", text: ContentHash.hex(of: Self.standard) + "\n")
        return transport
    }

    private func summary(
        _ extra: String = "", go: String = "go 1.22\n", sum: String? = checksum, files: [String: String] = [:]
    ) -> GoProjectSummary {
        var manifests = ["go.mod": "module app\n\(go)require example.com/Web v1.2.0\n\(extra)"]
        if let sum { manifests["go.sum"] = "example.com/Web v1.2.0 \(sum)\nexample.com/Web v1.2.0/go.mod h1:x=\n" }
        return GoProjectSummary(manifests: manifests.merging(files) { $1 })
    }

    private func follow(
        _ name: String, _ store: GoSourceStore, _ summary: GoProjectSummary, from file: String = "main.go"
    ) async throws -> String {
        switch await store.locate(ExternalSymbolReference(language: .go, dotted: name), fromFile: file, summary: summary) {
        case .found(let location):
            let line = try LibraryLookupLine(fileURL: location.fileURL, offset: location.offset)
            return "\(location.packageName) \(location.version) (\(location.license)): \(line)"
        case .unavailable(let reason):
            return reason
        }
    }

    @Test("Opens a module at the version go.mod fixes, and follows members into other packages")
    func modules() async throws {
        let folder = try TemporaryDirectory()
        let store = GoSourceStore(directory: folder.url, transport: transport())
        let web = "example.com/Web v1.2.0 (MIT): "
        let standard = "Go standard library 1.22.0 (BSD-3-Clause): "
        for (name, expected) in [
            ("example.com/Web", web + "package web"), ("example.com/Web.New", web + "func New() *Engine { return nil }"),
            ("example.com/Web.Engine.Run", web + "func (e *Engine) Run() error { return nil }"),
            ("example.com/Web.New().Run", web + "func (e *Engine) Run() error { return nil }"),
            ("example.com/Web.Engine.Depth", web + "type Node struct{ Depth int }"),
            ("example.com/Web.New().Server.Close", standard + "func (s *Server) Close() error { return nil }"),
            ("example.com/Web/internal/tree.Node", web + "type Node struct{ Depth int }"),
        ] {
            #expect(try await follow(name, store, summary()) == expected)
        }
        #expect(try await follow("example.com/Web.Missing", store, summary()).contains("was not found in 'example.com/Web' v1.2.0"))
        let kept = Set(FileManager.default.subpaths(atPath: folder.url.path)!.map { ($0 as NSString).lastPathComponent })
        #expect(kept.isSuperset(of: ["web.go", "tree.go"]) && kept.isDisjoint(with: ["web_test.go", "go.mod", "LICENSE", "main.go"]))
    }

    @Test("Opens the standard library and builtin names at the version the project states")
    func standardLibrary() async throws {
        let store = GoSourceStore(directory: try TemporaryDirectory().url, transport: transport())
        let prefix = "Go standard library 1.22.0 (BSD-3-Clause): "
        for (name, line) in [
            ("net/http.Server.Close", "func (s *Server) Close() error { return nil }"), ("net/http.Get()#0.Body.Close", "Close() error"),
            ("builtin.len", "func len(v Type) int"), ("builtin.error.Error", "Error() string"), ("net/http", "package http"),
        ] {
            #expect(try await follow(name, store, summary()) == prefix + line)
        }
        #expect(try await follow("net/none.X", store, summary()).contains("has no package 'net/none'"))
        #expect(try await follow("C.malloc", store, summary()).contains("cgo"))
        #expect(try await follow("fmt.Println", store, summary(go: "")).contains("states no Go version"))
    }

    @Test("Never opens a module or version that the project does not name")
    func unavailable() async throws {
        let store = GoSourceStore(directory: try TemporaryDirectory().url, transport: transport())
        #expect(try await follow("example.com/other.X", store, summary()).contains("No module that go.mod requires"))
        #expect(try await follow("example.com/Web.New", store, summary("replace example.com/Web => ../web\n")).contains("the folder '../web'"))
        #expect(try await follow("example.com/Web.New", store, summary("replace example.com/Web => example.com/fork v2.0.0\n"))
            .contains("example.com/fork v2.0.0"))
    }

    @Test("A project cannot name a place outside the folder for downloads")
    func escapingNames() async throws {
        let folder = try TemporaryDirectory()
        let secret = folder.url.appending(path: "Private")
        try FileManager.default.createDirectory(at: secret, withIntermediateDirectories: true)
        try Data("package secret\nfunc Key() {}\n".utf8).write(to: secret.appending(path: "key.go"))
        let store = GoSourceStore(directory: folder.url.appending(path: "GoSources"), transport: transport())
        #expect(try await follow("net/../../../../Private.Key", store, summary()).contains("has no package"))
        #expect(try await follow("example.com/Web/../../../../../Private.Key", store, summary()).contains("has no Go source"))
        let version = GoProjectSummary(manifests: ["go.mod": "module app\nrequire example.com/Web ../../../../Private\n"])
        #expect(try await follow("example.com/Web.New", store, version).contains("does not accept"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: secret.path) == ["key.go"])
    }

    @Test("Refuses a module that is not the one that was published")
    func integrity() async throws {
        let folder = try TemporaryDirectory()
        let transport = transport()
        let store = GoSourceStore(directory: folder.url, transport: transport)
        #expect(try await follow("example.com/Web.New", store, summary(sum: "h1:AAAA=")).contains("does not match its published checksum"))
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "modules/example.com/!web/v1.2.0").path))
        // Without a go.sum, Go's public database says what was published.
        #expect(try await follow("example.com/Web.New", store, summary(sum: nil)).contains("sum.golang.org has no"))
        transport.serve("https://sum.golang.org/lookup/example.com/!web@v1.2.0", text: "123\nexample.com/Web v1.2.0 \(Self.checksum)\n")
        #expect(try await follow("example.com/Web.New", store, summary(sum: nil)).hasPrefix("example.com/Web v1.2.0"))
    }

    @Test("What was downloaded is read again without a connection")
    func offline() async throws {
        let folder = try TemporaryDirectory()
        let failures = await GoSourceStore(directory: folder.url, transport: transport()).downloadDependencies(of: summary())
        #expect(failures.isEmpty)
        let offline = FakeTransport()
        offline.goOffline()
        let store = GoSourceStore(directory: folder.url, transport: offline)
        #expect(try await follow("example.com/Web.New", store, summary()).hasPrefix("example.com/Web"))
        #expect(try await follow("io.Closer", store, summary()).hasPrefix("Go standard library"))
        #expect(offline.requests.isEmpty)
    }

    @Test("A go.work builds with the highest version any module requires, and chooses the Go version")
    func workspaces() {
        let summary = GoProjectSummary(manifests: [
            "go.work": "go 1.23.1\nuse (\n./a\n./b\n)\n", "a/go.mod": "module a\ngo 1.21\nrequire x.com/y v1.9.0\n",
            "b/go.mod": "module b\ngo 1.21\nrequire x.com/y v1.10.0\n", "c/go.mod": "module c\ngo 1.20\nrequire x.com/y v1.2.0\n",
        ])
        #expect(summary.releases(providing: "x.com/y/z", forFile: "a/main.go").map(\.version) == ["v1.10.0"])
        #expect(summary.releases(providing: "x.com/y", forFile: "c/main.go").map(\.version) == ["v1.2.0"])
        #expect(summary.toolchain(forFile: "a/main.go") == .release("1.23.1", note: "The project supports Go 1.23.1 and later, so this is the oldest version it allows."))
        guard case .release("1.20", _) = summary.toolchain(forFile: "c/main.go") else { Issue.record("wrong release"); return }
    }

    @Test("Splits import paths from the names in them", arguments: [
        ("net/http.Server.Close", "net/http", "Server.Close"), ("gopkg.in/yaml.v3.Unmarshal", "gopkg.in/yaml.v3", "Unmarshal"),
        ("fmt", "fmt", nil), ("gopkg.in/yaml.v3", "gopkg.in/yaml.v3", nil), ("builtin.len", "builtin", "len"),
        ("github.com/a/b.Get()#0.Body", "github.com/a/b", "Get()#0.Body"),
    ])
    func splitting(name: String, path: String, member: String?) {
        #expect(GoSourceStore.split(name) == (path, member))
    }

    @Test("Names common licenses by their text")
    func licenses() {
        #expect(LicenseText.identifier(of: "Apache License\n   Version 2.0, January 2004") == "Apache-2.0")
        #expect(LicenseText.identifier(of: "Redistribution and use in source and binary forms … Neither the name of X") == "BSD-3-Clause")
        #expect(LicenseText.identifier(of: "Redistribution and use in source and binary\nforms, with") == "BSD-2-Clause")
        #expect(LicenseText.identifier(of: "Permission is hereby granted, free of charge … Apache License, Version 2.0") == "Apache-2.0 AND MIT")
        #expect(LicenseText.identifier(of: "All rights reserved") == nil)
    }
}

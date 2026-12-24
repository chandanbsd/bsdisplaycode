import Foundation
import Testing
@testable import ReaderIntelligence

/// Languages beside each other in one repository, opened the way the app opens a workspace.
@Suite("MixedLanguages")
struct MixedLanguagesTests {
    private static let files = [
        "Package.swift": #"let package = Package(name: "Tool", targets: [.target(name: "Core")])"#,
        "Sources/App.swift": "struct Order { func total() -> Int { 1 } }\nfunc run() { Order().total() }\n",
        "service/pyproject.toml": "[project]\nname = \"service\"\n",
        "service/app.py": "class Order:\n    def total(self):\n        return 1\n\nOrder().total()\n",
        "native/Cargo.toml": "[package]\nname = \"native\"\nrust-version = \"1.75\"\n",
        "native/src/main.rs": "mod order;\nfn main() { order::Order::new().total(); }\n",
        "native/src/order.rs": "pub struct Order;\nimpl Order { pub fn new() -> Self { Order } pub fn total(&self) {} }\n",
        "api/go.mod": "module api\n\ngo 1.22\n", "api/main.go": "package main\n\nfunc main() { NewOrder().Total() }\n",
        "api/order.go": "package main\n\ntype Order struct{}\n\nfunc NewOrder() *Order { return nil }\n\nfunc (o *Order) Total() {}\n",
        "shop/mix.exs": "defmodule Shop.MixProject do\n  def project, do: [app: :shop]\nend\n",
        "shop/lib/order.ex": "defmodule Order do\n  defstruct [:id]\n  def total(order), do: order\nend\n",
        "shop/lib/run.ex": "defmodule Run do\n  def go(order), do: Order.total(order)\nend\n",
        "plugin/order.lua": "local Order = {}\nfunction Order.total() end\nreturn Order\n",
        "plugin/main.lua": "local Order = require('order')\nOrder.total()\n",
        "compose.yaml": "services:\n  shop:\n    build: shop\n    depends_on: [db]\n  db:\n    image: postgres\n",
        "shop/Dockerfile": "FROM elixir AS build\nFROM alpine\nCOPY --from=build /app /app\n",
        "notes.unknown": "Order total\n",
        "backend/Order.java": "public class Order { int total() { return 1; } void run() { total(); } }\n",
        "README.md": "# Shop\n",
    ]

    @Test("Each language keeps its own navigation in one repository")
    func navigation() async throws {
        let workspace = try await OpenWorkspace(Self.files)
        for (name, path, expected) in [
            ("total() }", "Sources/App.swift", "Sources/App.swift:1"), ("total()\n", "service/app.py", "candidates service/app.py:2"),
            ("total();", "native/src/main.rs", "native/src/order.rs:2"), ("Total()", "api/main.go", "api/order.go:7"),
            ("total(); }", "backend/Order.java", "backend/Order.java:1"), ("total(order)", "shop/lib/run.ex", "shop/lib/order.ex:3"),
            ("total()", "plugin/main.lua", "plugin/order.lua:2"), ("db]", "compose.yaml", "compose.yaml:5"),
            ("shop\n    dep", "compose.yaml", "shop/Dockerfile:1"), ("build /app", "shop/Dockerfile", "shop/Dockerfile:1"),
        ] {
            let destination = try await workspace.follow(name, path)
            #expect(destination == expected, "\(path)")
        }
        // One name in seven languages stays seven symbols, and none leads into another language.
        let orders = await workspace.intelligence.symbols(matching: "Order").filter { $0.name == "Order" && $0.kind != .extension }
        #expect(Set(orders.map(\.language)) == [.swift, .python, .rust, .go, .java, .elixir, .lua])
        for order in orders {
            let references = await workspace.intelligence.references(to: order)
            #expect(references.allSatisfy { LanguageRegistry.builtIn.descriptor(forPath: $0.filePath)?.id == order.language })
        }
        #expect(workspace.overview.rust.packages.map(\.name) == ["native"])
        #expect(workspace.overview.go.modules.map(\.path) == ["api"])
        #expect(workspace.overview.elixir.projects.map(\.name) == ["shop"])
        #expect(workspace.overview.lua.entryPoints.map(\.filePath) == ["plugin/main.lua"])
        #expect(workspace.overview.python.projects.count == 1 && workspace.overview.unindexedFileCount == 0)
    }

    @Test("An edit that moves a declaration moves where its names lead")
    func edits() async throws {
        let workspace = try await OpenWorkspace(Self.files)
        workspace.contents.set("\n\n\npub struct Order;\nimpl Order { pub fn new() -> Self { Order }\n pub fn total(&self) {} }\n", at: "native/src/order.rs")
        workspace.contents.set("package main\n\ntype Order struct{}\n\nfunc NewOrder() *Order { return nil }\n", at: "api/order.go")
        workspace.contents.set("package main\n\nfunc (o *Order) Total() {}\n", at: "api/total.go")
        workspace.contents.set("defmodule Order do\n  @doc \"x\"\n\n  def total(order), do: order\nend\n", at: "shop/lib/order.ex")
        workspace.contents.set("local Order = {}\n\n\nfunction Order.total() end\nreturn Order\n", at: "plugin/order.lua")
        workspace.contents.set("services:\n  db:\n    image: postgres\n  shop:\n    depends_on: [db]\n", at: "compose.yaml")
        _ = await workspace.intelligence.prepare()
        #expect(try await workspace.follow("total();", "native/src/main.rs") == "native/src/order.rs:6")
        #expect(try await workspace.follow("Total()", "api/main.go") == "api/total.go:3")
        #expect(try await workspace.follow("total(order)", "shop/lib/run.ex") == "shop/lib/order.ex:4")
        #expect(try await workspace.follow("total()", "plugin/main.lua") == "plugin/order.lua:4")
        #expect(try await workspace.follow("db]", "compose.yaml") == "compose.yaml:2")
        workspace.contents.set(nil, at: "api/total.go")
        _ = await workspace.intelligence.prepare()
        #expect(try await workspace.follow("Total()", "api/main.go").hasPrefix("none:"))
    }

    @Test("A saved snapshot opens again without reading its sources or the network")
    func reopening() async throws {
        let folder = try TemporaryDirectory()
        let first = FakeWorkspace(Self.files, revision: "abc")
        _ = await WorkspaceIntelligence(contents: first, transport: FakeTransport(), directory: folder.url).prepare()

        let again = FakeWorkspace(Self.files, revision: "abc")
        let offline = FakeTransport()
        offline.goOffline()
        let intelligence = WorkspaceIntelligence(contents: again, transport: offline, directory: folder.url)
        let overview = try #require(await intelligence.prepare())
        #expect(!again.readPaths.contains { $0.hasSuffix(".rs") || $0.hasSuffix(".go") || $0.hasSuffix(".ex") || $0.hasSuffix(".lua") || $0.hasSuffix(".yaml") })
        #expect(overview.rust.entryPoints.map(\.filePath) == ["native/src/main.rs"])
        #expect(overview.go.entryPoints.map(\.filePath) == ["api/main.go"])
        #expect(overview.lua.entryPoints.map(\.filePath) == ["plugin/main.lua"])

        let source = Self.files["native/src/main.rs"]! as NSString
        // Facts about the new languages come back whole from the saved index.
        for (name, path, file) in [("total(order)", "shop/lib/run.ex", "shop/lib/order.ex"), ("total()", "plugin/main.lua", "plugin/order.lua")] {
            let offset = (Self.files[path]! as NSString).range(of: name).location
            guard case .source(let target) = await intelligence.destination(at: offset, in: path) else { Issue.record("\(path)"); continue }
            #expect(target.filePath == file)
        }
        guard case .source(let target) = await intelligence.destination(at: source.range(of: "total").location, in: "native/src/main.rs")
        else { Issue.record("not followed"); return }
        #expect(target.filePath == "native/src/order.rs")
        // A library that was never downloaded says so, and local reading goes on.
        let missing = await intelligence.destination(
            at: (Self.files["api/order.go"]! as NSString).range(of: "nil").location, in: "api/order.go"
        )
        guard case .unavailable(let reason) = missing else { Issue.record("expected a reason"); return }
        #expect(reason.contains("Connect once"))
    }

    @Test("Lists the files of Rust and Go projects, with their icons")
    func registry() {
        let registry = LanguageRegistry.builtIn
        for (path, id) in [
            ("src/lib.rs", LanguageID.rust), ("Cargo.toml", .toml), ("Cargo.lock", .lockfile), ("rust-toolchain", .rustToolchain),
            ("rust-toolchain.toml", .toml), ("cmd/main.go", .go), ("go.mod", .goModule), ("go.work", .goModule), ("go.sum", .goChecksums),
            (".go-version", .goVersion), ("web/index.tmpl", .template), ("templates/index.html.tera", .template),
        ] {
            #expect(registry.descriptor(forPath: path)?.id == id, "\(path)")
            #expect(registry.visibility(ofPath: path) == .shown && registry.exportVisibility(ofPath: path) == .shown, "\(path)")
        }
    }
}

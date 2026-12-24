import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("RustFrameworks")
struct RustFrameworkTests {
    @Test("Axum routes lead to the functions their methods wrap")
    func axum() async throws {
        let workspace = try await OpenWorkspace([
            "Cargo.toml": "[package]\nname = \"api\"\n[dependencies]\naxum = \"0.8\"\n",
            "src/main.rs": """
            mod orders;
            use axum::{routing::get, Router};
            #[tokio::main]
            async fn main() {
                let app = Router::new()
                    .route("/health", get(health))
                    .route("/orders", get(orders::list).post(orders::create))
                    .route("/inline", get(|| async { "hi" }))
                    .nest("/admin", orders::admin());
                let other: Router = app.route("/late", axum::routing::delete(health));
            }
            async fn health() {}
            """,
            "src/orders.rs": """
            use axum::Router;
            pub async fn list() {}
            pub async fn create() {}
            pub fn admin() -> Router { Router::new() }
            """,
        ])
        #expect(try await workspace.follow("\"/health\"", "src/main.rs") == "src/main.rs:12")
        #expect(try await workspace.follow("\"/orders\"", "src/main.rs") == "candidates src/orders.rs:2 src/orders.rs:3")
        #expect(try await workspace.follow("\"/inline\"", "src/main.rs").contains("anonymous function"))
        #expect(try await workspace.follow("\"/admin\"", "src/main.rs") == "src/orders.rs:4")
        #expect(try await workspace.follow("\"/late\"", "src/main.rs") == "src/main.rs:12")
        #expect(await workspace.routes() == [
            "GET /health → health", "GET /orders → orders::list", "POST /orders → orders::create", "ROUTE /admin → orders::admin",
            "DELETE /late → health",
        ])
        #expect(await workspace.intelligence.symbols(matching: "/orders").map(\.listTitle) == [
            "GET /orders → orders::list", "POST /orders → orders::create",
        ])
        #expect(workspace.overview.frameworks.map(\.displayName).contains("Axum"))
        #expect(workspace.overview.rust.entryPoints.map(\.line) == [4])
    }

    @Test("Actix attributes, routes, resources and scopes lead to their handlers")
    func actix() async throws {
        let workspace = try await OpenWorkspace([
            "Cargo.toml": "[package]\nname = \"api\"\n[dependencies]\nactix-web = \"4\"\n",
            "src/main.rs": """
            use actix_web::{get, web, App, HttpServer};

            #[get("/orders/{id}")]
            async fn order(id: web::Path<u64>) {}
            async fn index() {}
            async fn save() {}
            async fn main() {
                HttpServer::new(|| {
                    App::new()
                        .wrap(logger())
                        .route("/", web::get().to(index))
                        .service(web::resource("/items").route(web::get().to(index)).route(web::post().to(save)))
                        .service(web::resource("/one").to(save))
                        .service(web::scope("/api").service(order))
                })
            }
            """,
        ])
        #expect(try await workspace.follow("\"/orders/{id}\"", "src/main.rs") == "src/main.rs:4")
        #expect(try await workspace.follow("\"/\"", "src/main.rs") == "src/main.rs:5")
        #expect(try await workspace.follow("\"/items\"", "src/main.rs") == "candidates src/main.rs:5 src/main.rs:6")
        #expect(try await workspace.follow("\"/one\"", "src/main.rs") == "src/main.rs:6")
        #expect(try await workspace.follow("\"/api\"", "src/main.rs") == "src/main.rs:4")
        #expect(await workspace.routes(matching: "/items") == ["GET /items → index", "POST /items → save"])
        #expect(await workspace.routes(matching: "/orders") == ["GET /orders/{id} → order"])
    }

    @Test("Rocket attributes lead to their functions, with macros from an extern crate, and templates to files")
    func rocket() async throws {
        let workspace = try await OpenWorkspace([
            "Cargo.toml": "[package]\nname = \"api\"\n[dependencies]\nrocket = \"0.5\"\nrocket_dyn_templates = \"0.2\"\n",
            "src/main.rs": """
            #[macro_use] extern crate rocket;
            use rocket_dyn_templates::Template;

            #[get("/hello/<name>")]
            fn hello(name: &str) -> Template { Template::render("index", context! {}) }
            #[launch]
            fn rocket() -> _ { rocket::build().mount("/", routes![hello]) }
            """,
            "templates/index.html.tera": "<h1>{{ name }}</h1>",
        ])
        #expect(try await workspace.follow("\"/hello/<name>\"", "src/main.rs") == "src/main.rs:5")
        #expect(try await workspace.follow("\"index\"", "src/main.rs") == "templates/index.html.tera:1")
        #expect(try await workspace.follow("hello]", "src/main.rs") == "src/main.rs:5")
    }

    @Test("Serde attributes lead to the modules, functions and types that their strings name")
    func serde() async throws {
        let workspace = try await OpenWorkspace([
            "Cargo.toml": "[package]\nname = \"api\"\n[dependencies]\nserde = \"1\"\n",
            "src/lib.rs": """
            mod stamps;
            use serde::Deserialize;
            #[derive(Deserialize)]
            #[serde(from = "Raw", rename_all = "camelCase")]
            struct Order {
                #[serde(with = "stamps")] at: u64,
                #[serde(default = "Order::limit", skip_serializing_if = "stamps::is_zero")] limit: u64,
                #[serde(default = "missing")] other: u64,
            }
            impl Order { fn limit() -> u64 { 1 } }
            struct Raw { at: u64 }
            """,
            "src/stamps.rs": "pub fn is_zero(x: &u64) -> bool { *x == 0 }\n",
        ])
        #expect(try await workspace.follow("\"Raw\"", "src/lib.rs") == "src/lib.rs:11")
        #expect(try await workspace.follow("\"stamps\"", "src/lib.rs") == "src/lib.rs:1")
        #expect(try await workspace.follow("\"Order::limit\"", "src/lib.rs") == "src/lib.rs:10")
        #expect(try await workspace.follow("\"stamps::is_zero\"", "src/lib.rs") == "src/stamps.rs:1")
        #expect(try await workspace.follow("\"missing\"", "src/lib.rs").hasPrefix("none: Nothing named 'missing'"))
        #expect(try await workspace.follow("\"camelCase\"", "src/lib.rs").hasPrefix("none:"))
    }

    @Test("A project's own functions that share a framework's names are left alone")
    func ownNames() async throws {
        let workspace = try await OpenWorkspace([
            "Cargo.toml": "[package]\nname = \"api\"\n[dependencies]\naxum = \"0.8\"\n",
            "src/lib.rs": """
            struct Router;
            impl Router { fn new() -> Self { Router } fn route(self, path: &str, f: fn()) -> Self { self } }
            fn health() {}
            fn app() { Router::new().route("/health", health); }
            """,
        ])
        #expect(try await workspace.follow("\"/health\"", "src/lib.rs").hasPrefix("none:"))
        #expect(await workspace.routes().isEmpty)
    }

    @Test("Imported packs can describe conventions of Rust code")
    func importedPack() async throws {
        let directory = try TemporaryDirectory()
        let rules = FrameworkRuleStore(directory: directory.url.appending(path: "Rules"))
        try await rules.importPack(from: Data("""
        {"schemaVersion": 3, "id": "acme", "displayName": "Acme", "relations": [
          {"id": "acme.page", "description": "Page", "kind": "resource", "language": "rust", "callees": ["acme::Page::open"],
           "argument": {"index": 0}, "targetPatterns": ["pages/{value}.html"]}],
         "results": [{"language": "rust", "callees": ["acme::site"], "type": "acme::Page"}]}
        """.utf8))
        let source = "fn f() { acme::site().open(\"home\"); }"
        let intelligence = WorkspaceIntelligence(
            contents: FakeWorkspace([
                "Cargo.toml": "[package]\nname = \"a\"\n[dependencies]\nacme = \"1\"\n", "src/lib.rs": source, "pages/home.html": "",
            ]), rules: rules, transport: FakeTransport(), directory: directory.url
        )
        _ = await intelligence.prepare()
        guard case .source(let target) = await intelligence.destination(at: (source as NSString).range(of: "home").location, in: "src/lib.rs")
        else { Issue.record("not followed"); return }
        #expect(target.filePath == "pages/home.html")
    }

    @Test("The built-in packs are valid, with unique names")
    func packs() {
        for pack in FrameworkRuleEngine.builtInPacks {
            #expect(FrameworkRuleValidator.issues(in: pack).isEmpty, "\(pack.id)")
        }
        let ids = FrameworkRuleEngine.builtInPacks.flatMap(\.relations).map(\.id)
        #expect(Set(ids).count == ids.count)
    }
}

import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("PythonFrameworks")
struct PythonFrameworkTests {
    private let rules = FrameworkRuleEngine.builtInPacks.flatMap(\.relations)

    private func workspace(_ sources: [String: String]) async -> WorkspaceIndex {
        let index = WorkspaceIndex()
        let provider = PythonLanguageProvider()
        for (path, source) in sources where path.hasSuffix(".py") {
            await index.insert(provider.index(source: source, path: path, contentHash: ContentHash.hex(of: source)))
        }
        return index
    }

    /// Follows the string literal `literal` (with its quotes) found on 1-based `line`.
    private func follow(
        _ literal: String, line: Int, in path: String, sources: [String: String], index: WorkspaceIndex,
        files: [String]? = nil
    ) async -> NavigationOutcome? {
        let text = sources[path]!
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var offset = 0
        for l in 0..<(line - 1) { offset += (String(lines[l]) as NSString).length + 1 }
        let found = (String(lines[line - 1]) as NSString).range(of: literal)
        precondition(found.location != NSNotFound, "\(literal) not on line \(line)")
        return await index.followFrameworkRelation(
            at: offset + found.location + 1, in: path, rules: rules, workspaceFiles: files ?? Array(sources.keys)
        )
    }

    private func resolved(_ outcome: NavigationOutcome?, sourceLocation: SourceLocation = #_sourceLocation) -> NavigationTarget? {
        guard case .resolved(let target)? = outcome else {
            Issue.record("expected resolved, got \(String(describing: outcome))", sourceLocation: sourceLocation)
            return nil
        }
        return target
    }

    private let django: [String: String] = [
        "shop/models.py": """
        from django.db import models

        class Customer(models.Model):
            name = models.CharField(max_length=10)

        class Product(models.Model):
            title = models.CharField(max_length=10)

        class Order(models.Model):
            customer = models.ForeignKey("Customer", on_delete=models.CASCADE)
            items = models.ManyToManyField("shop.Product")
            other = models.ForeignKey(to="Missing")
        """,
        "shop/views.py": """
        from django.shortcuts import render, redirect
        from django.views import View

        def order_list(request):
            return render(request, "shop/orders.html", {})

        class OrderDetail(View):
            def get(self, request, pk):
                return redirect("orders")
        """,
        "shop/urls.py": """
        from django.urls import path, include
        from . import views

        urlpatterns = [
            path("orders/", views.order_list, name="orders"),
            path("orders/<int:pk>/", views.OrderDetail.as_view(), name="order-detail"),
            path("api/", include("shop.api.urls")),
        ]
        """,
        "shop/api/urls.py": "urlpatterns = []\n",
        "shop/templates/shop/orders.html": "<h1>Orders</h1>",
    ]

    @Test("Follows Django routes to views, includes to modules, templates to files and models to classes")
    func djangoRelations() async {
        let index = await workspace(django)
        let files = Array(django.keys)

        let list = await follow("\"orders/\"", line: 5, in: "shop/urls.py", sources: django, index: index, files: files)
        #expect(resolved(list)?.title == "order_list")

        // `OrderDetail.as_view()` leads to the class, not to `as_view`.
        let detail = await follow("\"orders/<int:pk>/\"", line: 6, in: "shop/urls.py", sources: django, index: index, files: files)
        #expect(resolved(detail)?.title == "OrderDetail")

        let include = await follow("\"shop.api.urls\"", line: 7, in: "shop/urls.py", sources: django, index: index, files: files)
        #expect(resolved(include)?.filePath == "shop/api/urls.py")

        let template = await follow("\"shop/orders.html\"", line: 5, in: "shop/views.py", sources: django, index: index, files: files)
        #expect(resolved(template)?.filePath == "shop/templates/shop/orders.html")

        let simple = await follow("\"Customer\"", line: 10, in: "shop/models.py", sources: django, index: index, files: files)
        #expect(resolved(simple)?.title == "Customer")
        let dotted = await follow("\"shop.Product\"", line: 11, in: "shop/models.py", sources: django, index: index, files: files)
        #expect(resolved(dotted)?.title == "Product")

        // `redirect("orders")` leads to the route labelled `name="orders"`.
        let named = await follow("\"orders\"", line: 9, in: "shop/views.py", sources: django, index: index, files: files)
        #expect(resolved(named)?.filePath == "shop/urls.py")
        #expect(resolved(named)?.line == 5)
    }

    @Test("Explains what is missing instead of guessing")
    func djangoUnresolved() async {
        let index = await workspace(django)
        let missing = await follow("\"Missing\"", line: 12, in: "shop/models.py", sources: django, index: index)
        guard case .unresolved(let reason)? = missing else { Issue.record("expected unresolved: \(String(describing: missing))"); return }
        #expect(reason.contains("Missing"))
        let noFile = await follow("\"shop/orders.html\"", line: 5, in: "shop/views.py", sources: django, index: index, files: ["shop/views.py"])
        guard case .unresolved(let fileReason)? = noFile else { Issue.record("expected unresolved"); return }
        #expect(fileReason.contains("templates"))
    }

    @Test("Never applies a rule to a project's own function that shares the framework's name")
    func ownFunctionsAreLeftAlone() async {
        let sources = [
            "helpers.py": "def render(request, name):\n    return name\n",
            "views.py": "from helpers import render\n\ndef home(request):\n    return render(request, \"shop/orders.html\")\n",
        ]
        let index = await workspace(sources)
        let outcome = await follow("\"shop/orders.html\"", line: 4, in: "views.py", sources: sources, index: index, files: ["templates/shop/orders.html"])
        #expect(outcome == nil)
    }

    @Test("Leaves computed values and other strings alone")
    func computedValues() async {
        let sources = [
            "views.py": "from django.shortcuts import render\n\ndef home(request, name):\n    print(\"templates/x.html\")\n    return render(request, name)\n",
        ]
        let index = await workspace(sources)
        #expect(await follow("\"templates/x.html\"", line: 4, in: "views.py", sources: sources, index: index) == nil)
    }

    private let flask: [String: String] = [
        "app.py": """
        from flask import Flask, Blueprint, render_template, url_for

        app = Flask(__name__)
        bp = Blueprint("shop", __name__)

        @app.route("/orders")
        def orders():
            return render_template("orders.html")

        @bp.get("/items/<int:id>")
        def item(id):
            return url_for("orders")

        @app.route("/save", methods=["POST", "PUT"])
        def save():
            return url_for("shop.item", id=1)
        """,
        "templates/orders.html": "<h1>x</h1>",
    ]

    @Test("Follows Flask routes to handlers, templates to files and endpoints to handlers")
    func flaskRelations() async {
        let index = await workspace(flask)
        let files = ["templates/orders.html"]
        let route = await follow("\"/orders\"", line: 6, in: "app.py", sources: flask, index: index, files: files)
        #expect(resolved(route)?.title == "orders")
        let blueprint = await follow("\"/items/<int:id>\"", line: 10, in: "app.py", sources: flask, index: index, files: files)
        #expect(resolved(blueprint)?.title == "item")
        let template = await follow("\"orders.html\"", line: 8, in: "app.py", sources: flask, index: index, files: files)
        #expect(resolved(template)?.filePath == "templates/orders.html")
        let endpoint = await follow("\"orders\"", line: 12, in: "app.py", sources: flask, index: index, files: files)
        #expect(resolved(endpoint)?.title == "orders")
        let blueprintEndpoint = await follow("\"shop.item\"", line: 16, in: "app.py", sources: flask, index: index, files: files)
        #expect(resolved(blueprintEndpoint)?.title == "item")
    }

    @Test("Lists routes as symbols named by method and path")
    func routes() async {
        let index = await workspace(flask)
        let routes = await index.routes(rules: rules)
        #expect(routes.map(\.qualifiedName) == ["ROUTE /orders", "GET /items/<int:id>", "POST|PUT /save"])
        #expect(routes.allSatisfy { $0.kind == .route && $0.language == .python })
        #expect(routes[0].signature == "ROUTE /orders → orders")

        let djangoIndex = await workspace(django)
        let djangoRoutes = await djangoIndex.routes(rules: rules)
        #expect(djangoRoutes.map(\.name) == ["orders/", "orders/<int:pk>/", "api/"])
        #expect(djangoRoutes[1].signature == "ROUTE orders/<int:pk>/ → views.OrderDetail.as_view")
    }

    @Test("Follows FastAPI routers, route calls and template responses")
    func fastapiRelations() async {
        let sources = [
            "main.py": """
            from fastapi import FastAPI, APIRouter
            from fastapi.templating import Jinja2Templates

            app = FastAPI()
            router = APIRouter()
            templates = Jinja2Templates(directory="templates")

            @router.get("/orders")
            def orders(request):
                return templates.TemplateResponse(request, "orders.html")

            def legacy(request):
                return templates.TemplateResponse("legacy.html", {"request": request})

            app.add_api_route("/legacy", legacy)
            app.include_router(router)
            """,
        ]
        let index = await workspace(sources)
        let files = ["templates/orders.html", "templates/legacy.html"]
        let route = await follow("\"/orders\"", line: 8, in: "main.py", sources: sources, index: index, files: files)
        #expect(resolved(route)?.title == "orders")
        let template = await follow("\"orders.html\"", line: 10, in: "main.py", sources: sources, index: index, files: files)
        #expect(resolved(template)?.filePath == "templates/orders.html")
        let legacy = await follow("\"legacy.html\"", line: 13, in: "main.py", sources: sources, index: index, files: files)
        #expect(resolved(legacy)?.filePath == "templates/legacy.html")
        let added = await follow("\"/legacy\"", line: 15, in: "main.py", sources: sources, index: index, files: files)
        #expect(resolved(added)?.title == "legacy")
    }

    @Test("Follows SQLAlchemy relationships to classes and foreign keys to table columns")
    func sqlalchemyRelations() async {
        let sources = [
            "models.py": """
            from sqlalchemy import Column, ForeignKey, Integer
            from sqlalchemy.orm import declarative_base, relationship

            Base = declarative_base()

            class Customer(Base):
                __tablename__ = "customers"
                id = Column(Integer, primary_key=True)
                orders = relationship("Order", back_populates="customer")

            class Order(Base):
                __tablename__ = "orders"
                id = Column(Integer, primary_key=True)
                customer_id = Column(Integer, ForeignKey("customers.id"))
                bad_id = Column(Integer, ForeignKey("customers.nothing"))
                lost_id = Column(Integer, ForeignKey("nowhere.id"))
                customer = relationship("Customer")
            """,
        ]
        let index = await workspace(sources)
        let toClass = await follow("\"Order\"", line: 9, in: "models.py", sources: sources, index: index)
        #expect(resolved(toClass)?.title == "Order")
        let toColumn = await follow("\"customers.id\"", line: 14, in: "models.py", sources: sources, index: index)
        let column = resolved(toColumn)
        #expect(column?.title == "id")
        #expect(column?.subtitle.contains("Customer") == true)
        let noColumn = await follow("\"customers.nothing\"", line: 15, in: "models.py", sources: sources, index: index)
        guard case .unresolved(let reason)? = noColumn else { Issue.record("expected unresolved"); return }
        #expect(reason.contains("nothing"))
        let noTable = await follow("\"nowhere.id\"", line: 16, in: "models.py", sources: sources, index: index)
        guard case .unresolved(let tableReason)? = noTable else { Issue.record("expected unresolved"); return }
        #expect(tableReason.contains("__tablename__"))
    }

    @Test("Shows both classes when a model name matches two, and prefers the one in the same file")
    func ambiguousModel() async {
        let sources = [
            "a/models.py": "from django.db import models\nclass Tag(models.Model): ...\nclass Post(models.Model):\n    tags = models.ManyToManyField(\"Tag\")\n",
            "b/models.py": "from django.db import models\nclass Tag(models.Model): ...\n",
            "c/models.py": "from django.db import models\nclass Post(models.Model):\n    tags = models.ManyToManyField(\"Tag\")\n",
        ]
        let index = await workspace(sources)
        // `a` declares its own Tag.
        let local = await follow("\"Tag\"", line: 4, in: "a/models.py", sources: sources, index: index)
        #expect(resolved(local)?.filePath == "a/models.py")
        // `c` has none, so both candidates are offered.
        let other = await follow("\"Tag\"", line: 3, in: "c/models.py", sources: sources, index: index)
        guard case .ambiguous(let targets, _)? = other else { Issue.record("expected ambiguous: \(String(describing: other))"); return }
        #expect(Set(targets.map(\.filePath)) == ["a/models.py", "b/models.py"])
    }

    @Test("Makes string arguments tappable only when they look like references")
    func tappableStrings() {
        let source = "render(request, \"shop/orders.html\")\nprint(\"hello world\")\nx = (\"a/b\", 1)\n@app.route(\"/orders\")\ndef f(): ...\nname = \"standalone\"\n"
        let spans = PythonLanguageProvider().highlight(source)
        func link(_ text: String) -> Bool? {
            let range = (source as NSString).range(of: text)
            return spans.first { $0.offset == range.location && $0.length == range.length }?.isLink
        }
        #expect(link("\"shop/orders.html\"") == true)
        #expect(link("\"/orders\"") == true)
        #expect(link("\"hello world\"") == false)
        #expect(link("\"a/b\"") == false)
        #expect(link("\"standalone\"") == false)
    }

    @Test("Records call sites with the decorated declaration and string constants")
    func facts() {
        let snapshot = PythonLanguageProvider().index(source: """
        @app.route("/x", methods=["GET", "POST"])
        @other
        def view(): ...

        class Model:
            __tablename__ = "things"

        helper("a", b, c.d, e.f(), 3, key="v", *args)
        """, path: "m.py", contentHash: "h")
        let facts = snapshot.python!
        let route = facts.callSites.first { $0.callee == "app.route" }
        #expect(route?.decorates == "view")
        #expect(route?.arguments.map(\.kind) == [.string, .stringList])
        #expect(route?.arguments[1].value == "GET,POST")
        #expect(route?.arguments[1].label == "methods")
        let helper = facts.callSites.first { $0.callee == "helper" }
        #expect(helper?.arguments.map(\.value) == ["a", "b", "c.d", "e.f", "v"])
        #expect(helper?.arguments.map(\.index) == [0, 1, 2, 3, 5])
        #expect(helper?.arguments.last?.label == "key")
        #expect(facts.stringConstants.contains { $0.scope == "Model" && $0.name == "__tablename__" && $0.value == "things" })
    }

    @Test("Reads and validates version 2 packs, and keeps version 1 packs as they were")
    func schema() throws {
        let v2 = """
        {
          "schemaVersion": 2, "id": "acme.web", "displayName": "Acme Web",
          "relations": [{
            "id": "acme.page", "description": "Acme page", "kind": "resource",
            "callees": ["acme.web.page"], "argument": {"index": 0},
            "targetPatterns": ["pages/{value}.html"]
          }]
        }
        """
        var engine = FrameworkRuleEngine(packs: [])
        let pack = try engine.importPack(from: Data(v2.utf8))
        #expect(pack.schemaVersion == 2 && pack.relations.count == 1 && pack.rules.isEmpty)

        // A version 1 pack has no relations and loads as it always did.
        let v1 = """
        { "schemaVersion": 1, "id": "old", "displayName": "Old",
          "rules": [{ "id": "r", "description": "d", "languages": ["swift"], "callName": "Image",
                      "targetPatterns": ["**/{value}.png"], "transforms": ["identity"], "destinationKind": "resource" }] }
        """
        let old = try engine.importPack(from: Data(v1.utf8))
        #expect(old.schemaVersion == 1 && old.relations.isEmpty)
        #expect(engine.follow("Image", literal: "x", files: ["a/x.png"])?.isResolved == true)

        func rejects(_ json: String, containing text: String, sourceLocation: SourceLocation = #_sourceLocation) {
            var scratch = FrameworkRuleEngine(packs: [])
            do {
                _ = try scratch.importPack(from: Data(json.utf8))
                Issue.record("expected rejection", sourceLocation: sourceLocation)
            } catch {
                #expect("\(error.localizedDescription)".contains(text), "\(error.localizedDescription)", sourceLocation: sourceLocation)
            }
        }
        let base = { (relation: String, version: Int) in
            "{\"schemaVersion\": \(version), \"id\": \"p\", \"displayName\": \"P\", \"relations\": [\(relation)]}"
        }
        rejects(base(#"{"id":"a","description":"d","kind":"route","callees":["x.y"],"argument":{"index":0}}"#, 1), containing: "schema version 2")
        rejects(base(#"{"id":"a","description":"d","kind":"route","callees":["x y"],"argument":{"index":0}}"#, 2), containing: "callee")
        rejects(base(#"{"id":"a","description":"d","kind":"route","callees":[],"argument":{"index":0}}"#, 2), containing: "callee")
        rejects(base(#"{"id":"a","description":"d","kind":"route","callees":["x.y"],"argument":{}}"#, 2), containing: "argument")
        rejects(base(#"{"id":"a","description":"d","kind":"resource","callees":["x.y"],"argument":{"index":0}}"#, 2), containing: "target pattern")
        rejects(base(#"{"id":"a","description":"d","kind":"resource","callees":["x.y"],"argument":{"index":0},"targetPatterns":["../{value}"]}"#, 2), containing: "traversal")
        rejects(base(#"{"id":"a","description":"d","kind":"symbol","callees":["x.y"],"argument":{"index":0}}"#, 2), containing: "symbol kind")
        rejects(base(#"{"id":"a","description":"d","kind":"route","callees":["x.y"],"argument":{"index":99}}"#, 2), containing: "argument")
        rejects(base(#"{"id":"a","description":"d","kind":"route","callees":["x.y"],"argument":{"index":0},"stripSuffixes":["as_view"]}"#, 2), containing: "stripSuffixes")
        rejects(#"{"schemaVersion": 5, "id": "p", "displayName": "P", "relations": []}"#, containing: "Unsupported")
    }

    @Test("Keeps the built-in packs valid, serialisable and free of executable content")
    func builtInPacks() throws {
        for pack in PythonFrameworkPacks.all {
            #expect(FrameworkRuleValidator.issues(in: pack).isEmpty, "\(pack.id)")
            #expect(pack.schemaVersion == 2)
            let data = try JSONEncoder().encode(pack)
            let decoded = try JSONDecoder().decode(FrameworkRulePack.self, from: data)
            #expect(decoded == pack)
            // Data only: the JSON contains no script, URL or absolute path.
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("://") && !text.contains("\"/"))
        }
        let ids = PythonFrameworkPacks.all.flatMap(\.relations).map(\.id)
        #expect(Set(ids).count == ids.count)
        // The Apple packs are untouched and stay version 1.
        #expect(FrameworkRuleEngine.builtInPacks.filter { $0.id.hasPrefix("apple.") }.allSatisfy { $0.schemaVersion == 1 })
    }

    @Test("Applies an imported pack's relations to the workspace")
    func importedRelations() async throws {
        let json = """
        { "schemaVersion": 2, "id": "acme", "displayName": "Acme",
          "relations": [{ "id": "acme.page", "description": "Acme page", "kind": "resource",
                          "callees": ["acme.render_page"], "argument": {"index": 0},
                          "targetPatterns": ["pages/{value}.html"], "transforms": ["dotsToSlashes"] }] }
        """
        var engine = FrameworkRuleEngine()
        _ = try engine.importPack(from: Data(json.utf8))
        let sources = ["app.py": "from acme import render_page\nrender_page(\"blog.index\")\n"]
        let index = await workspace(sources)
        let text = sources["app.py"]!
        let offset = (text as NSString).range(of: "blog.index").location
        let outcome = await index.followFrameworkRelation(
            at: offset, in: "app.py", rules: engine.packs.flatMap(\.relations), workspaceFiles: ["pages/blog/index.html"]
        )
        #expect(resolved(outcome)?.filePath == "pages/blog/index.html")

        // The reason says where this rule looks, since each has places of its own.
        let missing = await index.followFrameworkRelation(
            at: offset, in: "app.py", rules: engine.packs.flatMap(\.relations), workspaceFiles: []
        )
        guard case .unresolved(let reason)? = missing else { Issue.record("expected unresolved"); return }
        #expect(reason == "The app shows no file for 'blog.index' in this workspace. It would be 'pages/blog/index.html'.")
    }
}

private extension NavigationOutcome {
    var isResolved: Bool {
        if case .resolved = self { return true }
        return false
    }
}

import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("PythonResolver")
struct PythonResolverTests {
    private func workspace(_ sources: [String: String], roots: [String]? = nil) async -> WorkspaceIndex {
        let index = WorkspaceIndex()
        if let roots { await index.setPythonImportRoots(roots) }
        let provider = PythonLanguageProvider()
        for (path, source) in sources.sorted(by: { $0.key < $1.key }) {
            await index.upsert(provider.index(source: source, path: path, contentHash: WorkspaceIndex.contentHash(of: source)))
        }
        return index
    }

    /// Resolves the `occurrence`th whole-word `name` on 1-based `line` of `path`.
    private func resolve(
        _ name: String, line: Int, occurrence: Int = 0, in path: String, of index: WorkspaceIndex,
        sources: [String: String]
    ) async -> ReferenceResolution {
        let source = sources[path]!
        let text = source as NSString
        var lineStart = 0
        var current = 1
        while current < line, lineStart < text.length {
            lineStart = text.range(of: "\n", range: NSRange(location: lineStart, length: text.length - lineStart)).upperBound
            current += 1
        }
        let lineRange = text.lineRange(for: NSRange(location: min(lineStart, text.length - 1), length: 0))
        let regex = try! NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: name))\\b")
        let hits = regex.matches(in: source, range: lineRange)
        precondition(occurrence < hits.count, "\(name) #\(occurrence) not on line \(line) of \(path)")
        return await index.resolveReference(at: hits[occurrence].range.location, in: path)
            ?? ReferenceResolution(outcome: .unresolved(reason: "no reference"))
    }

    private func expectResolved(_ resolution: ReferenceResolution, file: String, containing name: String? = nil,
                                sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .resolved(let target) = resolution.outcome else {
            Issue.record("expected resolved, got \(resolution.outcome)", sourceLocation: sourceLocation)
            return
        }
        #expect(target.filePath == file, sourceLocation: sourceLocation)
        if let name { #expect(target.title == name, sourceLocation: sourceLocation) }
    }

    private let shop: [String: String] = [
        "shop/__init__.py": "from .models import Order\n__all__ = ['Order']\n",
        "shop/models.py": """
        from .base import Model, Timestamped

        class Customer(Model):
            def greet(self):
                return self.name

        class Order(Timestamped, Customer):
            total = 0

            def pay(self, amount):
                local = amount
                return local + self.total
        """,
        "shop/base.py": """
        class Model:
            name = ""
            def save(self): ...

        class Timestamped(Model):
            def touch(self): ...
        """,
        "shop/service.py": """
        import shop
        import shop.models as models
        from shop import Order as O
        from shop.models import Customer
        from .base import *
        from . import models as sibling

        def checkout(order: O, other):
            o = O()
            o.pay(1)
            order.pay(2)
            Customer().greet()
            models.Order
            shop.models.Customer
            sibling.Customer
            other.pay(3)
            order.touch()
            order.save()
            Model
            checkout
            len([order])
        """,
    ]

    @Test("Resolves a local variable and a parameter to their binding sites")
    func locals() async {
        let index = await workspace(shop)
        let amount = await resolve("amount", line: 11, in: "shop/models.py", of: index, sources: shop)
        guard case .resolved(let target) = amount.outcome else { Issue.record("not resolved: \(amount.outcome)"); return }
        #expect(target.symbolKind == .variable)
        #expect(target.line == 10)
        let local = await resolve("local", line: 12, in: "shop/models.py", of: index, sources: shop)
        guard case .resolved(let localTarget) = local.outcome else { Issue.record("not resolved"); return }
        #expect(localTarget.line == 11)
    }

    @Test("Follows absolute, relative, aliased and star imports to their declarations")
    func imports() async {
        let index = await workspace(shop)
        expectResolved(await resolve("Customer", line: 12, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "Customer")
        // `from shop import Order as O`: re-exported by shop/__init__.py from .models.
        expectResolved(await resolve("O", line: 9, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "Order")
        // `from .base import *` provides Model.
        expectResolved(await resolve("Model", line: 19, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/base.py", containing: "Model")
        expectResolved(await resolve("checkout", line: 20, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/service.py", containing: "checkout")
    }

    @Test("Follows import statement parts to module files and imported members to declarations")
    func importStatements() async {
        let index = await workspace(shop)
        expectResolved(await resolve("models", line: 2, in: "shop/service.py", of: index, sources: shop), file: "shop/models.py")
        expectResolved(await resolve("Customer", line: 4, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "Customer")
        expectResolved(await resolve("base", line: 5, in: "shop/service.py", of: index, sources: shop), file: "shop/base.py")
        expectResolved(await resolve("shop", line: 1, in: "shop/service.py", of: index, sources: shop), file: "shop/__init__.py")
        // `from . import models as sibling`: a submodule, not a declaration.
        expectResolved(await resolve("models", line: 6, in: "shop/service.py", of: index, sources: shop), file: "shop/models.py")
    }

    @Test("Resolves module attribute chains through packages and aliases")
    func moduleChains() async {
        let index = await workspace(shop)
        expectResolved(await resolve("Order", line: 13, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "Order")
        expectResolved(await resolve("Customer", line: 14, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "Customer")
        expectResolved(await resolve("Customer", line: 15, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "Customer")
    }

    @Test("Finds inherited members through the C3 order, and self members in the class")
    func inheritance() async {
        let index = await workspace(shop)
        expectResolved(await resolve("name", line: 5, in: "shop/models.py", of: index, sources: shop),
                       file: "shop/base.py", containing: "name")
        expectResolved(await resolve("total", line: 12, in: "shop/models.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "total")
        // `order: O` hints the parameter to Order, so touch is Timestamped.touch and save is Model.save.
        expectResolved(await resolve("touch", line: 17, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/base.py", containing: "touch")
        expectResolved(await resolve("save", line: 18, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/base.py", containing: "save")
        // `o = O()` hints the variable.
        expectResolved(await resolve("pay", line: 10, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "pay")
        expectResolved(await resolve("pay", line: 11, in: "shop/service.py", of: index, sources: shop),
                       file: "shop/models.py", containing: "pay")
    }

    @Test("Offers possible matches, not a guess, when the receiver's type is unknown")
    func unknownReceiver() async {
        let index = await workspace(shop)
        let resolution = await resolve("pay", line: 16, in: "shop/service.py", of: index, sources: shop)
        guard case .ambiguous(let targets, let reason) = resolution.outcome else {
            Issue.record("expected ambiguous, got \(resolution.outcome)")
            return
        }
        #expect(targets.map(\.title) == ["pay"])
        #expect(reason.contains("not known") || reason.contains("not fully known"))
    }

    @Test("Reports builtins as external and unknown names as unresolved with a reason")
    func externalAndMissing() async {
        let index = await workspace(shop)
        let builtin = await resolve("len", line: 21, in: "shop/service.py", of: index, sources: shop)
        #expect(builtin.external == ExternalSymbolReference(language: .python, dotted: "builtins.len"))
        guard case .unresolved = builtin.outcome else { Issue.record("builtin should be unresolved in workspace"); return }

        let missing = ["app.py": "def f():\n    return nothing_here\n"]
        let other = await workspace(missing)
        let result = await resolve("nothing_here", line: 2, in: "app.py", of: other, sources: missing)
        guard case .unresolved(let reason) = result.outcome else { Issue.record("expected unresolved"); return }
        #expect(reason.contains("nothing_here"))
        #expect(result.external == nil)
    }

    @Test("Marks names imported from outside the workspace as external")
    func externalImports() async {
        let sources = [
            "app.py": "import os.path\nfrom flask import Flask\napp = Flask(__name__)\nos.path.join('a')\napp.route('/')\n",
        ]
        let index = await workspace(sources)
        let flask = await resolve("Flask", line: 2, in: "app.py", of: index, sources: sources)
        #expect(flask.external?.dotted == "flask.Flask")
        let join = await resolve("join", line: 4, in: "app.py", of: index, sources: sources)
        #expect(join.external?.dotted == "os.path.join")
        // `app = Flask(...)` hints the receiver to an external class, so `route` is external too.
        let route = await resolve("route", line: 5, in: "app.py", of: index, sources: sources)
        #expect(route.external?.dotted == "flask.Flask.route")
    }

    @Test("Does not let a class body leak into nested functions, and honours shadowing")
    func scoping() async {
        let sources = [
            "m.py": """
            value = "module"

            class C:
                value = "class"
                def method(self):
                    return value
                other = value
            """,
        ]
        let index = await workspace(sources)
        let inner = await resolve("value", line: 6, in: "m.py", of: index, sources: sources)
        guard case .resolved(let innerTarget) = inner.outcome else { Issue.record("not resolved"); return }
        #expect(innerTarget.line == 1)
        let body = await resolve("value", line: 7, occurrence: 0, in: "m.py", of: index, sources: sources)
        guard case .resolved(let bodyTarget) = body.outcome else { Issue.record("not resolved"); return }
        #expect(bodyTarget.line == 4)
    }

    @Test("Lists every conditional definition as a candidate")
    func conditional() async {
        let sources = [
            "m.py": "if flag:\n    def helper(): return 1\nelse:\n    def helper(): return 2\nhelper()\n",
        ]
        let index = await workspace(sources)
        let result = await resolve("helper", line: 5, in: "m.py", of: index, sources: sources)
        guard case .ambiguous(let targets, _) = result.outcome else { Issue.record("expected ambiguous"); return }
        #expect(targets.count == 2)
    }

    @Test("Prefers configured source roots and falls back to a unique path suffix")
    func importRoots() async {
        let sources = [
            "src/pkg/__init__.py": "",
            "src/pkg/core.py": "def run(): ...",
            "main.py": "from pkg.core import run\nrun()\n",
            "tools/helpers/util.py": "def tool(): ...",
            "tools/main.py": "from helpers.util import tool\ntool()\n",
        ]
        let index = await workspace(sources)
        expectResolved(await resolve("run", line: 2, in: "main.py", of: index, sources: sources),
                       file: "src/pkg/core.py", containing: "run")
        expectResolved(await resolve("tool", line: 2, in: "tools/main.py", of: index, sources: sources),
                       file: "tools/helpers/util.py", containing: "tool")
    }

    @Test("Shows both modules when two roots provide the same dotted name")
    func ambiguousModules() async {
        let sources = [
            "a/shared/__init__.py": "def f(): ...",
            "b/shared/__init__.py": "def f(): ...",
            "main.py": "import shared\n",
        ]
        let index = await workspace(sources)
        let result = await resolve("shared", line: 1, in: "main.py", of: index, sources: sources)
        guard case .ambiguous(let targets, _) = result.outcome else { Issue.record("expected ambiguous"); return }
        #expect(Set(targets.map(\.filePath)) == ["a/shared/__init__.py", "b/shared/__init__.py"])
    }

    @Test("Survives circular imports and circular inheritance")
    func cycles() async {
        let sources = [
            "a.py": "from b import B\nclass A(B): ...\n",
            "b.py": "from a import A\nclass B(A): ...\ninst = B()\ninst.missing\n",
            "x.py": "from y import *\n",
            "y.py": "from x import *\nthing = 1\n",
            "z.py": "from x import thing\nthing\n",
        ]
        let index = await workspace(sources)
        let missing = await resolve("missing", line: 4, in: "b.py", of: index, sources: sources)
        guard case .unresolved = missing.outcome else { Issue.record("expected unresolved, got \(missing.outcome)"); return }
        expectResolved(await resolve("thing", line: 2, in: "z.py", of: index, sources: sources), file: "y.py")
    }

    @Test("Builds type and call hierarchies and exact references")
    func hierarchies() async {
        let index = await workspace(shop)
        guard let base = await index.searchSymbols(query: "Timestamped").first,
              let order = await index.searchSymbols(query: "Order").first(where: { $0.kind == .class }),
              let pay = await index.searchSymbols(query: "pay").first,
              let model = await index.searchSymbols(query: "Model").first(where: { $0.name == "Model" }) else {
            Issue.record("fixture symbols missing")
            return
        }
        let hierarchy = await index.typeHierarchy(for: order)
        #expect(hierarchy.supertypes.map(\.title) == ["Timestamped", "Customer", "Model"])
        let down = await index.typeHierarchy(for: base)
        #expect(down.subtypes.map(\.title) == ["Order"])

        // Only the typed `order.pay` and `o.pay` are established calls. `other.pay` is only a candidate.
        let callers = await index.callHierarchy(for: pay).callers
        #expect(callers.count == 2)
        #expect(callers.allSatisfy { $0.filePath == "shop/service.py" })

        let refs = await index.findReferences(to: model)
        #expect(refs.contains { $0.filePath == "shop/service.py" })
        #expect(refs.contains { $0.filePath == "shop/base.py" })
    }

    @Test("Callees include a class's initializer, not the class")
    func callees() async {
        let sources = [
            "m.py": "class K:\n    def __init__(self): ...\n\ndef make():\n    return K()\n",
        ]
        let index = await workspace(sources)
        guard let make = await index.searchSymbols(query: "make").first else { Issue.record("missing"); return }
        let callees = await index.callHierarchy(for: make).callees
        #expect(callees.map(\.title) == ["__init__"])
    }

    @Test("Prefers the implementation over its @overload signatures")
    func overloads() async {
        let sources = [
            "lib.py": """
            from typing import overload

            @overload
            def load(x: int) -> int: ...
            @overload
            def load(x: str) -> str: ...
            def load(x):
                return x
            """,
            "use.py": "from lib import load\nload(1)\n",
            "stub.pyi": "from typing import overload\n@overload\ndef f(x: int) -> int: ...\n@overload\ndef f(x: str) -> str: ...\n",
            "use2.py": "from stub import f\nf(1)\n",
        ]
        let index = await workspace(sources)
        let implementation = await resolve("load", line: 2, in: "use.py", of: index, sources: sources)
        guard case .resolved(let target) = implementation.outcome else { Issue.record("expected resolved: \(implementation.outcome)"); return }
        #expect(target.line == 7)
        // When every definition is an overload, they stay candidates.
        let stubOnly = await resolve("f", line: 2, in: "use2.py", of: index, sources: sources)
        guard case .ambiguous(let targets, _) = stubOnly.outcome else { Issue.record("expected ambiguous"); return }
        #expect(targets.count == 2)
    }

    @Test("Resolves through namespace packages that have no __init__.py")
    func namespacePackages() async {
        let sources = [
            "pkg/a.py": "def f(): ...\n",
            "pkg/sub/b.py": "def g(): ...\n",
            "main.py": "import pkg.sub.b\nfrom pkg import a\nfrom pkg.sub import b as bb\n\na.f()\npkg.sub.b.g()\nbb.g()\n",
            "pkg/use.py": "from . import a\nfrom .sub import b\na.f()\nb.g()\n",
        ]
        let index = await workspace(sources)
        expectResolved(await resolve("f", line: 5, in: "main.py", of: index, sources: sources), file: "pkg/a.py", containing: "f")
        expectResolved(await resolve("g", line: 6, in: "main.py", of: index, sources: sources), file: "pkg/sub/b.py", containing: "g")
        expectResolved(await resolve("g", line: 7, in: "main.py", of: index, sources: sources), file: "pkg/sub/b.py", containing: "g")
        // The module file in the middle of a dotted import is a real file, the packages above it are not.
        expectResolved(await resolve("b", line: 1, in: "main.py", of: index, sources: sources), file: "pkg/sub/b.py")
        let package = await resolve("pkg", line: 1, in: "main.py", of: index, sources: sources)
        guard case .unresolved = package.outcome else { Issue.record("a namespace package has no file: \(package.outcome)"); return }
        #expect(package.external == nil)
        // Relative imports inside a namespace package.
        expectResolved(await resolve("f", line: 3, in: "pkg/use.py", of: index, sources: sources), file: "pkg/a.py", containing: "f")
        expectResolved(await resolve("g", line: 4, in: "pkg/use.py", of: index, sources: sources), file: "pkg/sub/b.py", containing: "g")
    }

    @Test("Survives type hints that refer to themselves or to each other")
    func selfReferentialHints() async {
        // `x = x.replace(...)` hints `x` as the class named `x.replace`, which needs the hint for `x` again.
        let sources = [
            "m.py": """
            def normalize(x):
                for c in x:
                    x = x.replace(c, c.upper())
                return x.strip()

            a = b.make()
            b = a.make()
            a.run()
            b.run()

            class Node(Node.Base):
                child = Node()
                child.visit()
            """,
        ]
        let index = await workspace(sources)
        for (name, line) in [("replace", 3), ("strip", 4), ("run", 8), ("run", 9), ("visit", 13), ("make", 6), ("Base", 11)] {
            let result = await resolve(name, line: line, in: "m.py", of: index, sources: sources)
            switch result.outcome {
            case .resolved, .ambiguous, .unresolved: break
            }
        }
    }
}

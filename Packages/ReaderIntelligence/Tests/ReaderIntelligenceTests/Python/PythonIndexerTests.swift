import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("PythonIndexer")
struct PythonIndexerTests {
    private func index(_ source: String, path: String = "app/models.py") -> FileIndexSnapshot {
        PythonLanguageProvider().index(source: source, path: path, contentHash: "h")
    }

    private func decl(_ snapshot: FileIndexSnapshot, _ qualified: String) -> SymbolDeclaration? {
        snapshot.declarations.first { $0.qualifiedName == qualified }
    }

    @Test("Declares classes, functions, methods, initializers, properties and variables with their scopes")
    func declarations() {
        let snapshot = index("""
        MAX = 3

        class Account(Base):
            kind = "basic"

            def __init__(self, owner):
                self.owner = owner
                self.balance = 0

            @property
            def label(self):
                return self.owner

            @label.setter
            def label(self, value):
                self.owner = value

            async def deposit(self, amount: int) -> None:
                def audit():
                    pass

        def top():
            local = 1
            return local
        """)
        #expect(decl(snapshot, "MAX")?.kind == .variable)
        #expect(decl(snapshot, "Account")?.kind == .class)
        #expect(decl(snapshot, "Account")?.conformances == ["Base"])
        #expect(decl(snapshot, "Account.kind")?.kind == .property)
        #expect(decl(snapshot, "Account.__init__")?.kind == .initializer)
        #expect(decl(snapshot, "Account.owner")?.kind == .property)
        #expect(decl(snapshot, "Account.owner")?.modifiers == ["instance"])
        #expect(decl(snapshot, "Account.balance") != nil)
        #expect(decl(snapshot, "Account.label")?.kind == .property)
        #expect(snapshot.declarations.filter { $0.name == "label" }.count == 1)
        #expect(decl(snapshot, "Account.deposit")?.kind == .method)
        #expect(decl(snapshot, "Account.deposit")?.modifiers.contains("async") == true)
        #expect(decl(snapshot, "Account.deposit.audit")?.kind == .function)
        #expect(decl(snapshot, "Account.deposit.audit")?.enclosingSymbol == "Account.deposit")
        #expect(decl(snapshot, "top")?.kind == .function)
        // Locals are bindings, not declarations.
        #expect(snapshot.declarations.contains { $0.name == "local" } == false)
        #expect(snapshot.python?.bindings.contains { $0.name == "local" && $0.scope == "top" } == true)
    }

    @Test("Builds an outline of nested definitions for the file")
    func outline() async {
        let snapshot = index("class A:\n    def m(self):\n        pass\n\n    class Inner:\n        pass\n\ndef f(): pass\n")
        let workspace = WorkspaceIndex()
        await workspace.insert(snapshot)
        let outline = await workspace.outline(of: "app/models.py")
        #expect(outline.map(\.declaration.name) == ["A", "f"])
        #expect(outline[0].children.map(\.declaration.name) == ["m", "Inner"])
        let found = await workspace.symbols(matching: "inner")
        #expect(found.map(\.qualifiedName) == ["A.Inner"])
    }

    @Test("Reads docstrings for modules, classes, functions and inline bodies, and ignores f-strings")
    func docstrings() {
        let snapshot = index("""
        \"\"\"Module docs.\"\"\"

        class A:
            \"\"\"
            Class docs.

                indented
            \"\"\"
            def m(self):
                'Method docs.'
            def n(self):
                f"not {a} a docstring"
            def inline(self): "Inline docs."
        """)
        #expect(snapshot.python?.moduleDocumentation == "Module docs.")
        #expect(decl(snapshot, "A")?.documentation == "Class docs.\n\n    indented")
        #expect(decl(snapshot, "A.m")?.documentation == "Method docs.")
        #expect(decl(snapshot, "A.n")?.documentation == nil)
        #expect(decl(snapshot, "A.inline")?.documentation == "Inline docs.")
    }

    @Test("Classifies enums, protocols, dataclasses and enum members")
    func classKinds() {
        let snapshot = index("""
        from enum import Enum
        from typing import Protocol
        from dataclasses import dataclass

        class Color(Enum):
            RED = 1

        class Reader(Protocol):
            def read(self): ...

        @dataclass(frozen=True)
        class Point:
            x: int
            y: int = 0
        """)
        #expect(decl(snapshot, "Color")?.kind == .enum)
        #expect(decl(snapshot, "Color.RED")?.kind == .enumCase)
        #expect(decl(snapshot, "Reader")?.kind == .protocol)
        #expect(decl(snapshot, "Point")?.kind == .struct)
        #expect(decl(snapshot, "Point")?.modifiers == ["@dataclass(frozen=True)"])
        #expect(decl(snapshot, "Point.x")?.kind == .property)
    }

    @Test("Declares type aliases and keeps only the first binding of a repeated name")
    func aliasesAndRebinding() {
        let snapshot = index("""
        from typing import TypeAlias
        Json: TypeAlias = dict
        type Pair[T] = tuple[T, T]
        value = 1
        value = 2
        """)
        #expect(decl(snapshot, "Json")?.kind == .typeAlias)
        #expect(decl(snapshot, "Pair")?.kind == .typeAlias)
        #expect(snapshot.declarations.filter { $0.name == "value" }.count == 1)
    }

    @Test("Keeps every conditional definition of a name reachable")
    func conditionalDefinitions() {
        let snapshot = index("""
        if sys.version_info >= (3, 11):
            def helper(): return 1
        else:
            def helper(): return 2
        """)
        #expect(snapshot.declarations.filter { $0.name == "helper" }.count == 2)
    }

    @Test("Records imports with relative levels, aliases and star imports")
    func imports() {
        let snapshot = index("""
        import os, sys as system
        import a.b.c
        from collections import OrderedDict as OD, deque
        from . import sibling
        from ..pkg.mod import (alpha,
            beta)
        from .util import *
        """)
        let imports = snapshot.python!.imports
        #expect(imports.contains { $0.localName == "os" && $0.module == "os" && $0.member == nil })
        #expect(imports.contains { $0.localName == "system" && $0.module == "sys" })
        #expect(imports.contains { $0.localName == "a" && $0.module == "a.b.c" && $0.bindsTopLevelOnly })
        #expect(imports.contains { $0.localName == "OD" && $0.module == "collections" && $0.member == "OrderedDict" })
        #expect(imports.contains { $0.localName == "sibling" && $0.module == "" && $0.level == 1 })
        #expect(imports.contains { $0.localName == "beta" && $0.module == "pkg.mod" && $0.level == 2 })
        #expect(imports.contains { $0.isStar && $0.module == "util" && $0.level == 1 })
        #expect(snapshot.imports == ["os", "sys", "a", "collections"])
    }

    @Test("Records module path references for import names")
    func importReferences() {
        let snapshot = index("import a.b.c\nfrom x.y import z\n")
        func ref(_ name: String) -> SymbolReference? { snapshot.references.first { $0.name == name } }
        #expect(ref("a")?.qualifier == nil && ref("a")?.kind == .importModule)
        #expect(ref("b")?.qualifier == "a")
        #expect(ref("c")?.qualifier == "a.b")
        #expect(ref("y")?.qualifier == "x")
        #expect(ref("z")?.qualifier == "x.y")
    }

    @Test("Distinguishes names, calls, member accesses and unknown receivers")
    func references() {
        let snapshot = index("""
        def run(client):
            result = client.fetch(1)
            make().value
            self.cache.size
            plain(result)
        """)
        func refs(_ name: String) -> [SymbolReference] { snapshot.references.filter { $0.name == name } }
        #expect(refs("fetch").first?.kind == .call)
        #expect(refs("fetch").first?.qualifier == "client")
        #expect(refs("value").first?.kind == .memberAccess)
        #expect(refs("value").first?.qualifier == PythonIndexer.unknownReceiver)
        #expect(refs("size").first?.qualifier == "self.cache")
        #expect(refs("plain").first?.kind == .call)
        #expect(refs("plain").first?.qualifier == nil)
        #expect(refs("make").first?.kind == .call)
        #expect(refs("result").first?.enclosingSymbol == "run")
    }

    @Test("Binds parameters, loop targets, with targets, exception names, comprehension and lambda variables")
    func bindings() {
        let snapshot = index("""
        def f(a, b=1, *args, **kw):
            for i, (j, k) in pairs:
                pass
            with open(p) as fh, ctx() as other:
                pass
            try:
                pass
            except ValueError as err:
                pass
            squares = [n * n for n in range(a) if n]
            key = lambda item, flag=False: item
            if (found := search()):
                pass
        """)
        let names = Set(snapshot.python!.bindings.filter { $0.scope == "f" }.map(\.name))
        for expected in ["a", "b", "args", "kw", "i", "j", "k", "fh", "other", "err", "squares", "n", "item", "flag", "key", "found"] {
            #expect(names.contains(expected), "missing binding \(expected)")
        }
        // Binding sites are not references.
        #expect(snapshot.references.contains { $0.name == "fh" } == false)
        #expect(snapshot.references.contains { $0.name == "found" } == false)
        // Comprehension variables are visible only inside their brackets.
        let n = snapshot.python!.bindings.first { $0.name == "n" }!
        let use = snapshot.references.first { $0.name == "n" }!
        #expect(n.isVisible(atOffset: use.range.offset))
        #expect(n.isVisible(atOffset: n.validTo! + 1) == false)
    }

    @Test("Treats keyword-argument names as parameter names, not reads")
    func keywordArguments() {
        let snapshot = index("call(name=value, other=2)\n")
        #expect(snapshot.references.map(\.name).contains("value"))
        #expect(snapshot.references.map(\.name).contains("name") == false)
        #expect(snapshot.references.map(\.name).contains("other") == false)
    }

    @Test("Records __all__ and honours global declarations")
    func allAndGlobals() {
        let snapshot = index("""
        __all__ = ["a", 'b']
        __all__ += ["c"]
        counter = 0
        def bump():
            global counter
            counter = counter + 1
        """)
        #expect(snapshot.python?.allNames == ["a", "b"])
        #expect(snapshot.python?.bindings.contains { $0.name == "counter" && $0.scope == "bump" } == false)
    }

    @Test("Reads match statements: captures bind, class and dotted patterns are references")
    func matchStatements() {
        let snapshot = index("""
        def handle(cmd):
            match cmd:
                case Point(x=px, y=0):
                    pass
                case Color.RED:
                    pass
                case [first, *rest] if first:
                    pass
                case other:
                    pass
        """)
        let bound = Set(snapshot.python!.bindings.filter { $0.kind == .capture }.map(\.name))
        #expect(bound == ["px", "first", "rest", "other"])
        #expect(snapshot.references.contains { $0.name == "Point" })
        #expect(snapshot.references.contains { $0.name == "RED" && $0.qualifier == "Color" })
    }

    @Test("Opens scopes on one-line and semicolon-separated statements without leaking them")
    func scopesEnd() {
        let snapshot = index("""
        class A: x = 1
        def f(): return 1
        y = 2; z = 3
        """)
        #expect(decl(snapshot, "A.x") != nil)
        #expect(decl(snapshot, "y")?.enclosingSymbol == nil)
        #expect(decl(snapshot, "z")?.enclosingSymbol == nil)
        #expect(decl(snapshot, "f")?.enclosingSymbol == nil)
    }

    @Test("Indexes malformed and truncated files without crashing")
    func truncationSweep() {
        let source = """
        from __future__ import annotations
        import os, sys as system
        @decorator(arg="x")
        class A[T](B, metaclass=M):
            \"\"\"Doc\"\"\"
            x: int = 3
            async def run[U](self, *args: int, key=lambda a: a, **kw) -> "A":
                async with ctx() as c, other() as d:
                    print(f"{self.x!r:>{10}} {kw['a']}", end='')
                    match args:
                        case [1, *rest] if rest: return rest
                [q for q in range(3)]
        type Pair[T] = tuple[T, T]
        """
        let utf16 = Array(source.utf16)
        for cut in 0...utf16.count {
            let piece = String(decoding: utf16[0..<cut], as: UTF16.self)
            let snapshot = index(piece)
            for declaration in snapshot.declarations {
                #expect(declaration.range.offset + declaration.range.length <= cut)
            }
        }
    }

    @Test("Round-trips through the persisted index and loads older snapshots without Python facts")
    func persistence() throws {
        let snapshot = index("import os\nclass A:\n    pass\n")
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(FileIndexSnapshot.self, from: data)
        #expect(decoded == snapshot)

        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "python")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(FileIndexSnapshot.self, from: legacy).python == nil)
    }

    @Test("Methods after an async method belong to the class")
    func methodsAfterAsync() {
        let source = "class A:\n    async def first(self):\n        x = 1\n\n    def second(self):\n        pass\n\ndef third(): pass\n"
        let snapshot = PythonIndexer.index(source: source, path: "a.py", contentHash: "h")
        #expect(snapshot.declarations.map(\.qualifiedName) == ["A", "A.first", "A.second", "third"])
    }
}

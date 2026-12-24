import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("GoResolver")
struct GoResolverTests {
    private static let shop: [String: String] = [
        "go.mod": """
        module example.com/shop

        go 1.22

        require (
        \tgithub.com/gin-gonic/gin v1.10.0
        \texample.com/shared v0.0.0
        )

        replace example.com/shared => ./shared
        """,
        "shared/go.mod": "module example.com/shared\n",
        "shared/money/money.go": "package money\n\ntype Money struct{ Cents int }\n\nfunc Zero() Money { return Money{} }\n",
        "model/order.go": """
        package model

        import "example.com/shared/money"

        type Base struct{ ID int }

        func (b *Base) Key() int { return b.ID }

        type Order struct {
        \tBase
        \tTotal money.Money
        \tLines []*Line
        \tMeta  struct{ Note string }
        }
        type Line struct{ Name string }

        type Orders []Order

        func New(id int) (*Order, error) { return &Order{Base: Base{ID: id}}, nil }

        func (o *Order) First() *Line { return o.Lines[0] }

        var Default = &Order{}
        """,
        "store/store.go": """
        package store

        import (
        \t"errors"
        \t"sync"

        \tm "example.com/shop/model"
        )

        type Store interface {
        \tLoad(id int) (*m.Order, error)
        }

        type Memory struct {
        \tmu     sync.Mutex
        \torders map[int]*m.Order
        }

        func (s *Memory) Load(id int) (*m.Order, error) {
        \ts.mu.Lock()
        \tif order, ok := s.orders[id]; ok {
        \t\treturn order, nil
        \t}
        \treturn nil, errors.New("missing")
        }

        type Broken struct{}

        func (Broken) Load(id string) error { return nil }

        type Cached struct{ *Memory }
        """,
        "store/util.go": "package store\n\nfunc helper() {}\n",
        "store/util_test.go": "package store\n\nfunc testOnly() { helper() }\n",
        "main.go": """
        package main

        import (
        \t"fmt"

        \t"example.com/shop/model"
        \t"example.com/shop/store"
        \t"github.com/gin-gonic/gin"
        )

        func main() {
        \torder, err := model.New(1)
        \tif err != nil {
        \t\tfmt.Println(err.Error())
        \t}
        \torder.Total.Cents++
        \torder.Key()
        \t_ = order.ID
        \torder.Meta.Note = "x"
        \tfor _, line := range order.Lines {
        \t\tline.Name = order.First().Name
        \t}
        \tvar s store.Store = &store.Memory{}
        \tfound, _ := s.Load(1)
        \tfound.Lines[0].Name = ""
        \tmodel.Default.Key()
        \tall := model.Orders{{Total: found.Total}}
        \tall[0].First()
        \tkeys := map[string]*model.Order{"a": order}
        \tfor key, value := range keys {
        \t\t_ = key
        \t\tvalue.First()
        \t}
        \tswitch v := any(order).(type) {
        \tcase *model.Line:
        \t\t_ = v.Name
        \tcase *model.Order:
        \t\tv.First()
        \t}
        \tif line, ok := any(order).(*model.Line); ok {
        \t\t_ = line.Name
        \t}
        \tch := make(chan *model.Line)
        \t(<-ch).Name = ""
        \tapply(func(o *model.Order) { o.First() })
        \tmystery().First()
        \tr := gin.Default()
        \tr.GET("/", nil)
        \tlen(all)
        }

        func apply(f func(*model.Order)) {}
        """,
    ]

    @Test("Follows names through packages, imports, embedding and the types the code writes down", arguments: [
        ("model", "\"example.com/shop/model\"", "model/order.go:1"), ("model", "model.New(1)", "model/order.go:1"),
        ("New", "model.New(1)", "model/order.go:19"), ("Cents", "order.Total.Cents", "shared/money/money.go:3"),
        ("Total", "order.Total.Cents", "model/order.go:11"), ("Key", "order.Key()", "model/order.go:7"),
        ("ID", "order.ID", "model/order.go:5"), ("Note", "order.Meta.Note", "model/order.go:13"),
        ("Name", "line.Name = order", "model/order.go:15"), ("Name", "First().Name", "model/order.go:15"),
        ("order", "order.Key()", "main.go:12"), ("Memory", "store.Memory{}", "store/store.go:14"),
        ("Load", "s.Load(1)", "store/store.go:11"), ("Lines", "found.Lines", "model/order.go:12"),
        ("Name", "found.Lines[0].Name", "model/order.go:15"), ("Key", "model.Default.Key()", "model/order.go:7"),
        ("Total", "{{Total:", "model/order.go:11"), ("First", "all[0].First()", "model/order.go:21"),
        ("First", "value.First()", "model/order.go:21"), ("Name", "v.Name", "model/order.go:15"),
        ("First", "v.First()", "model/order.go:21"), ("Name", "= line.Name", "model/order.go:15"),
        ("Name", "(<-ch).Name", "model/order.go:15"), ("First", "o.First()", "model/order.go:21"),
        ("apply", "apply(func(o", "main.go:52"),
    ])
    func names(name: String, snippet: String, expected: String) async {
        let shop = await SourceFixture(Self.shop)
        let destination = await shop.follow(name, in: snippet, "main.go")
        #expect(destination == expected)
    }

    @Test("Names the package and path of what is outside the workspace", arguments: [
        ("fmt", "fmt.Println", "main.go", "external fmt"), ("Println", "fmt.Println", "main.go", "external fmt.Println"),
        ("Error", "err.Error()", "main.go", "external builtin.error.Error"), ("len", "len(all)", "main.go", "external builtin.len"),
        ("gin", "gin.Default()", "main.go", "external github.com/gin-gonic/gin"),
        ("GET", "r.GET", "main.go", "external github.com/gin-gonic/gin.Engine.GET"),
        ("Lock", "mu.Lock()", "store/store.go", "external sync.Mutex.Lock"),
        ("Mutex", "sync.Mutex", "store/store.go", "external sync.Mutex"), ("int", "id int", "store/store.go", "external builtin.int"),
    ])
    func external(name: String, snippet: String, path: String, expected: String) async {
        let results = [FrameworkResultRule(
            language: .go, callees: ["github.com/gin-gonic/gin.Default"], type: "github.com/gin-gonic/gin.Engine"
        )]
        let shop = await SourceFixture(Self.shop, results: results)
        #expect(await shop.follow(name, in: snippet, path) == expected)
    }

    @Test("Offers candidates when a type is unknown, and never picks one")
    func candidates() async {
        let shop = await SourceFixture(Self.shop)
        #expect(await shop.follow("First", in: "mystery().First()", "main.go") == "candidates model/order.go:21")
        #expect(await shop.follow("mystery", in: "mystery()", "main.go") == "unresolved")
    }

    @Test("Finds the types that implement an interface by their methods and signatures")
    func implementations() async throws {
        let shop = await SourceFixture(Self.shop)
        let store = try #require(await shop.declaration("Store", "store/store.go"))
        #expect(await shop.index.typeHierarchy(for: store).subtypes.map(\.title) == ["Memory", "Cached"])
        let memory = try #require(await shop.declaration("Memory", "store/store.go"))
        #expect(await shop.index.typeHierarchy(for: memory).supertypes.map(\.title) == ["Store"])
        let broken = try #require(await shop.declaration("Broken", "store/store.go"))
        #expect(await shop.index.typeHierarchy(for: broken).supertypes.isEmpty)

        let first = try #require(await shop.declaration("Order.First", "model/order.go"))
        #expect(await shop.index.callHierarchy(for: first).callers.map(\.title) == Array(repeating: "main", count: 5))
        // A call on a value of unknown type counts as a possible reference.
        #expect(await shop.index.references(to: first).count == 6)
    }

    @Test("Keeps files for every platform, and tests out of the way of other code")
    func buildConstraints() async {
        let fixture = await SourceFixture([
            "go.mod": "module a\n", "open_linux.go": "package a\nfunc open() {}\n", "open_windows.go": "package a\nfunc open() {}\n",
            "a.go": "package a\nfunc run() { open(); fake() }\n", "a_test.go": "package a\nfunc fake() {}\nfunc open2() { fake() }\n",
            "b_test.go": "package a_test\nimport \"a\"\nfunc x() { a.Run(); a.run() }\nfunc run() {}\n", "c.go": "package a\nfunc Run() {}\n",
        ])
        #expect(await fixture.follow("open", in: "open();", "a.go") == "candidates open_linux.go:2 open_windows.go:2")
        #expect(await fixture.follow("fake", in: "fake()", "a.go") == "unresolved")
        #expect(await fixture.follow("fake", in: "{ fake() }", "a_test.go") == "a_test.go:2")
        #expect(await fixture.follow("Run", in: "a.Run", "b_test.go") == "c.go:2")
        #expect(await fixture.follow("run", in: "a.run()", "b_test.go") == "unresolved")
    }

    @Test("A generator in a package's folder does not stand for the package")
    func generators() async {
        let fixture = await SourceFixture([
            "go.mod": "module a\n", "main.go": "package main\nimport \"a/lib\"\nfunc f() { lib.Go() }\n",
            "lib/a_gen.go": "package main\nfunc Go() {}\n", "lib/b_gen.go": "package main\nfunc main() {}\n",
            "lib/lib.go": "package lib\nfunc Go() {}\n",
        ])
        #expect(await fixture.follow("Go", in: "lib.Go", "main.go") == "lib/lib.go:2")
    }

    @Test("Uses a module's own copy only when the build does")
    func modules() async {
        let files = [
            "app/go.mod": "module example.com/app\n", "app/main.go": "package main\nimport \"example.com/lib/deep\"\nfunc f() { deep.Go() }\n",
            "lib/go.mod": "module example.com/lib\n", "lib/deep/deep.go": "package deep\nfunc Go() {}\n",
        ]
        #expect(await SourceFixture(files).follow("Go", in: "deep.Go", "app/main.go") == "external example.com/lib/deep.Go")
        let work = files.merging(["go.work": "go 1.22\nuse (\n\t./app\n\t./lib\n)\n"]) { $1 }
        #expect(await SourceFixture(work).follow("Go", in: "deep.Go", "app/main.go") == "lib/deep/deep.go:2")
        let vendored = [
            "go.mod": "module a\n", "main.go": "package main\nimport \"example.com/yaml.v3\"\nfunc f() { yaml.Do() }\n",
            "vendor/example.com/yaml.v3/yaml.go": "package yaml\nfunc Do() {}\n",
        ]
        #expect(await SourceFixture(vendored).follow("Do", in: "yaml.Do", "main.go") == "vendor/example.com/yaml.v3/yaml.go:2")
    }

    @Test("Substitutes type arguments, and follows generic methods, dot imports and shadowing")
    func generics() async {
        let fixture = await SourceFixture([
            "go.mod": "module a\n",
            "page/page.go": """
            package page

            type Page[T any] struct{ Items []T }

            func (p *Page[R]) Head() R { return p.Items[0] }

            func Map[T, U any](in []T, f func(T) U) []U { return nil }
            """,
            "main.go": """
            package main

            import . "a/page"

            type Item struct{ Size int }

            type Sizer interface{ Head() Item }

            func use[S Sizer](s S, p Page[Item]) {
            \tp.Head().Size++
            \tp.Items[1].Size++
            \ts.Head().Size++
            \titem := p.Head()
            \tif true {
            \t\titem := item.Size
            \t\t_ = item
            \t}
            \titem.Size = 2
            \titem, err := pair()
            \t_ = err
            \titem.Size = 3
            }

            func pair() (Item, error) { return Item{}, nil }
            """,
        ])
        for (name, snippet, expected) in [
            ("Size", "p.Head().Size", "main.go:5"), ("Size", "p.Items[1].Size", "main.go:5"), ("Size", "s.Head().Size", "main.go:5"),
            ("Head", "s.Head()", "main.go:7"), ("Page", "Page[Item]", "page/page.go:3"), ("Head", "p.Head()", "page/page.go:5"),
            ("item", "_ = item", "main.go:15"), ("item", "item.Size = 2", "main.go:13"), ("Size", "item.Size = 3", "main.go:5"),
            ("item", "item.Size = 3", "main.go:13"),
        ] {
            let destination = await fixture.follow(name, in: snippet, "main.go")
            #expect(destination == expected, "\(snippet)")
        }
    }

    @Test("Follows the fields of structs without a name, and keeps them out of symbol search")
    func unnamedStructs() async {
        let fixture = await SourceFixture(["a_test.go": """
        package a
        type Item struct{ Size int }
        func TestTable(t *testing.T) {
        \ttests := []struct {
        \t\tname string
        \t\titem Item
        \t}{
        \t\t{name: "a", item: Item{Size: 1}},
        \t}
        \tfor _, tt := range tests {
        \t\tt.Run(tt.name, func(t *testing.T) { _ = tt.item.Size })
        \t}
        }
        """])
        #expect(await fixture.follow("name", in: "tt.name", "a_test.go") == "a_test.go:5")
        #expect(await fixture.follow("name", in: "{name: \"a\"", "a_test.go") == "a_test.go:5")
        #expect(await fixture.follow("Size", in: "tt.item.Size", "a_test.go") == "a_test.go:2")
        #expect(await fixture.follow("Size", in: "Item{Size: 1", "a_test.go") == "a_test.go:2")
        #expect(await fixture.index.symbols(matching: "name").isEmpty)
    }

    @Test("Types that embed each other end")
    func cycles() async {
        let fixture = await SourceFixture(["a.go": """
        package a
        type A struct{ *B }
        type B struct{ *A }
        type G[T any] struct{ *G[[]T] }
        type I interface{ J }
        type J interface{ I }
        type L L
        func f(a A, g G[int], i I, l L) { a.X(); g.Y(); i.Z(); l.W; x := x.Q() }
        """])
        for name in ["X", "Y", "Z", "W", "Q"] {
            #expect(await fixture.follow(name, in: ".\(name)", "a.go") == "unresolved")
        }
    }

    @Test("Reads go.mod and go.work")
    func manifests() throws {
        let module = try #require(GoModuleParser.module("""
        module example.com/shop // the shop

        go 1.22.3
        toolchain go1.23.1
        require github.com/a/b v1.2.3
        require (
        \tgithub.com/c/d/v2 v2.0.0-20240101000000-abcdefabcdef // indirect
        \t"gopkg.in/yaml.v3" v3.0.1
        )
        replace github.com/a/b => ../b
        replace (
        \tgithub.com/c/d/v2 v2.0.0 => github.com/fork/d/v2 v2.1.0
        )
        """, at: "svc/go.mod"))
        #expect(module.path == "example.com/shop" && module.goVersion == "1.22.3" && module.toolchain == "go1.23.1")
        #expect(module.directRequirements.map(\.path) == ["github.com/a/b", "gopkg.in/yaml.v3"])
        #expect(module.requirements.count == 3)
        #expect(module.replacements.map(\.isFolder) == [true, false])
        #expect(module.replacements[1].version == "v2.0.0" && module.replacements[1].targetVersion == "v2.1.0")

        let work = GoModuleParser.workspaceFile("go 1.22\nuse ./svc\nuse (\n\t.\n\t./lib/x\n)\n", at: "go.work")
        #expect(work.folders == ["svc", "", "lib/x"])
        #expect(GoModuleParser.checksums("a v1 h1:x=\na v1/go.mod h1:y=\nbad\n") == ["a v1": "h1:x="])
        #expect(GoVersion.isLower("v1.9.0", "v1.10.0") && GoVersion.isLower("v1.2.0-rc.1", "v1.2.0") && !GoVersion.isLower("v2.0.0", "v2.0.0"))
    }
}

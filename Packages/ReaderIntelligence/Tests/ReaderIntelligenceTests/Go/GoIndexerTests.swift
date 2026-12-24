import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("GoIndexer")
struct GoIndexerTests {
    private func index(_ source: String) -> FileIndexSnapshot {
        GoLanguageProvider().index(source: source, path: "a.go", contentHash: "h")
    }

    private func outline(_ source: String) -> [String] {
        index(source).declarations.map { "\($0.kind.rawValue) \($0.qualifiedName)" }
    }

    @Test("Declares every kind of item, with members under their type")
    func declarations() {
        #expect(outline("""
        package shop

        const Limit = 3
        const (
            Open Status = iota
            Closed
            _
        )
        var a, b int
        var (
            store = NewStore()
        )
        type Status int
        type Order struct {
            ID, Count int `json:"id"`
            *Base
            pkg.Other
            Server struct { Host string }
            Page[int]
            Rows []int
        }
        type Store interface { Load(id int) (*Order, error); fmt.Stringer }
        type Alias = Order
        type Number interface { ~int | ~string }
        func (o *Order) Total() int { type local struct { x int }; return 0 }
        func New[T any, U comparable](id T) *Order { return nil }
        func main() {}
        """) == [
            "variable Limit", "variable Open", "variable Closed", "variable a", "variable b", "variable store", "struct Status",
            "struct Order", "property Order.ID", "property Order.Count", "property Order.Base", "property Order.Other",
            "property Order.Server.Host", "property Order.Server", "property Order.Page", "property Order.Rows", "protocol Store",
            "method Store.Load", "typeAlias Alias", "protocol Number", "method Order.Total", "struct Order.Total.local",
            "property Order.Total.local.x", "function New", "function main",
        ])
    }

    @Test("Keeps the comment right above a declaration as its documentation")
    func documentation() {
        let file = index("""
        // Copyright

        // Package shop sells.
        package shop

        // Order is one.
        //
        // It has lines.
        //go:generate stringer
        type Order struct {
            // ID is unique.
            ID int // not documentation
            Name string
        }

        // Detached.

        func New() {}
        /* Old makes one. */
        func Old(
            id int,
        ) *Order { return nil }
        """)
        let documentation = Dictionary(uniqueKeysWithValues: file.declarations.map { ($0.name, $0.documentation) })
        #expect(documentation["Order"] == "Order is one.\n\nIt has lines.")
        #expect(documentation["ID"] == "ID is unique.")
        #expect(documentation["Name"] == .some(nil))
        #expect(documentation["New"] == .some(nil))
        #expect(documentation["Old"] == "Old makes one.")
        #expect(file.declarations.last?.signature == "func Old( id int, ) *Order")
    }

    @Test("Writes types and signatures without names", arguments: [
        ("func f(a, b int, c ...string) (r *x.Y, err error)", "func(int,int,[]string)(*x.Y,error)"),
        ("func f(int, List[string]) map[string][]*T", "func(int,List[string])(map[string][]*T)"),
        ("func f(grid [3]int, g func(a int) error) <-chan T", "func([]int,func(int)(error))(chan T)"),
        ("func f()", "func()()"), ("func f(m map[K]V, x interface{ M() })", "func(map[K]V,_)()"),
    ])
    func signatures(source: String, expected: String) {
        let file = index("package a\n" + source + "\n")
        #expect(file.go?.types.values.first == expected)
    }

    @Test("Reads calls and field tags for framework rules")
    func callSites() {
        let sites = index("""
        package a
        type User struct { Company Company `gorm:"foreignKey:CompanyID;references:Code" json:"company"` }
        func (User) TableName() string { return "people" }
        func routes(r *gin.Engine) {
            r.GET("/orders", auth, h.List)
            r.POST("/orders", handlers.Create(db))
            http.Handle("/x", http.HandlerFunc(serve))
            http.Handle("/y", &Server{db: db})
            r.GET("/inline", func(c *gin.Context) {})
            db.Preload("Orders").Find(&users)
        }
        """)
        func describe(_ site: CallSite) -> String {
            let arguments = site.arguments.map { "\($0.index)\($0.label.map { ":\($0)" } ?? "")=\($0.value)\($0.wrappers.isEmpty ? "" : "@\($0.wrappers.joined(separator: "."))")" }
            return "\(site.callee)/\(site.argumentCount)(\(arguments.joined(separator: " ")))\(site.decorates.map { " on \($0)" } ?? "")\(site.chainedOn == nil ? "" : " chained")"
        }
        #expect(sites.go!.callSites.map(describe) == [
            "tag:gorm/2(0:foreignKey=CompanyID 1:references=Code) on User.Company", "GET/3(0=/orders 1=auth 2=h.List)",
            "POST/2(0=/orders 1=handlers.Create 1=db@Create)", "Handle/2(0=/x 1=http.HandlerFunc 1=serve@HandlerFunc)",
            "Handle/2(0=/y 1=Server)", "GET/2(0=/inline)", "Preload/1(0=Orders)", "Find/1(0=users) chained",
        ])
        #expect(sites.go!.stringConstants.map { "\($0.scope).\($0.name)=\($0.value)" } == ["User.TableName=people"])
    }

    @Test("Malformed source still gives what can be read")
    func malformed() {
        #expect(outline("package a\nfunc (x { \nfunc b() {}\ntype C struct { D }\n").contains("function b"))
        #expect(outline("package a\ntype A struct { B int\nfunc c() {}").contains("struct A"))
    }

    @Test("Facts survive being saved")
    func coding() throws {
        let file = index("package a\nimport x \"y\"\ntype A[T any] struct { B T }\nfunc (a *A[T]) C(d x.E) (T, error) { e := d.F(); return e, nil }\n")
        let restored = try JSONDecoder().decode(FileIndexSnapshot.self, from: JSONEncoder().encode(file))
        #expect(restored == file)
    }

    /// Far deeper than the stack is, so a reader that calls itself for each level has to stop by itself.
    @Test("What is nested without end is left out, and the rest of the file is read", arguments: [
        ("type T ", "[]", "int", "", ""), ("type T ", "*", "int", "", ""), ("type T ", "map[", "int", "]int", ""),
        ("type T ", "func(", "int", ")", ""), ("type T ", "func() ", "int", "", ""), ("type T ", "A[", "int", "]", ""),
        ("type T ", "struct { a ", "int", " }", ""), ("type T ", "interface { a() ", "int", " }", ""),
        ("var a = ", "(", "1", ")", ""), ("var a = ", "f(", "1", ")", ""), ("var a = ", "x[", "1", "]", ""),
        ("var a = ", "[]T{", "1", "}", ""), ("var a = []T", "{", "1", "}", ""), ("var a = ", "func() { ", "1", " }", ""),
        ("func f() { ", "{ ", "1", " }", " }"), ("func f() { ", "if a { ", "1", " }", " }"),
        ("func f() { ", "if a { } else ", "{ }", "", " }"), ("func f() { ", "switch a { case 1: ", "b", " }", " }"),
        ("func f() { r(\"/\", ", "wrap(", "a", ")", ") }"),
    ])
    func endlessNesting(start: String, open: String, core: String, close: String, end: String) {
        let depth = 2_000
        let nested = String(repeating: open, count: depth) + core + String(repeating: close, count: depth)
        #expect(outline("package p\n\(start)\(nested)\(end)\nfunc after() {}").last == "function after")
    }
}

import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("GoFrameworks")
struct GoFrameworkTests {
    @Test("Gin routes lead to their last handler, and templates to files")
    func gin() async throws {
        let workspace = try await OpenWorkspace([
            "go.mod": "module shop\nrequire github.com/gin-gonic/gin v1.10.0\n",
            "main.go": """
            package main

            import (
            \t"github.com/gin-gonic/gin"
            \t"shop/orders"
            )

            func main() {
            \tr := gin.Default()
            \tr.GET("/health", health)
            \tapi := r.Group("/api")
            \tapi.POST("/orders", auth(), orders.Create)
            \tapi.Handle("DELETE", "/orders/:id", orders.Remove(nil))
            \tr.GET("/inline", func(c *gin.Context) { c.HTML(200, "index.tmpl", nil) })
            \tregister(api)
            }

            func register(g *gin.RouterGroup) { g.PUT("/late", health) }
            func health(c *gin.Context) {}
            func auth() gin.HandlerFunc { return nil }
            """,
            "orders/orders.go": """
            package orders

            import "github.com/gin-gonic/gin"

            func Create(c *gin.Context) {}
            func Remove(db any) gin.HandlerFunc { return nil }
            """,
            "templates/index.tmpl": "<h1></h1>",
        ])
        #expect(try await workspace.follow("\"/health\"", "main.go") == "main.go:19")
        #expect(try await workspace.follow("\"/orders\"", "main.go") == "orders/orders.go:5")
        #expect(try await workspace.follow("\"/orders/:id\"", "main.go") == "orders/orders.go:6")
        #expect(try await workspace.follow("\"/late\"", "main.go") == "main.go:19")
        #expect(try await workspace.follow("\"/inline\"", "main.go").contains("anonymous function"))
        #expect(try await workspace.follow("\"index.tmpl\"", "main.go") == "templates/index.tmpl:1")
        #expect(await workspace.routes() == [
            "GET /health → health", "POST /orders → orders.Create", "DELETE /orders/:id → orders.Remove", "PUT /late → health",
        ])
        #expect(workspace.overview.frameworks.map(\.displayName) == ["Gin"])
        #expect(workspace.overview.go.entryPoints.map(\.line) == [8])
    }

    @Test("Programs of copied dependencies are not the project's own, in any module")
    func vendoredPrograms() async throws {
        let program = "package main\n\nfunc main() {}\n"
        let workspace = try await OpenWorkspace([
            "go.mod": "module example.com/app\n", "main.go": program, "vendor/example.com/a/main.go": program,
            "tools/go.mod": "module example.com/tools\n", "tools/main.go": program, "tools/vendor/example.com/b/main.go": program,
        ])
        #expect(workspace.overview.go.entryPoints.map(\.filePath) == ["main.go", "tools/main.go"])
    }

    @Test("Echo and net/http routes lead to their handlers")
    func echoAndStandardLibrary() async throws {
        let workspace = try await OpenWorkspace([
            "go.mod": "module shop\nrequire github.com/labstack/echo/v4 v4.12.0\n",
            "main.go": """
            package main

            import (
            \t"html/template"
            \t"net/http"

            \t"github.com/labstack/echo/v4"
            )

            type server struct{ mux *http.ServeMux }

            func (s *server) list(w http.ResponseWriter, r *http.Request) {}

            func main() {
            \te := echo.New()
            \te.GET("/users/:id", show, middleware)
            \tg := e.Group("/admin")
            \tg.Add("POST", "/users", show)
            \ts := &server{mux: http.NewServeMux()}
            \ts.mux.HandleFunc("GET /orders", s.list)
            \thttp.Handle("/raw", http.HandlerFunc(raw))
            \ttemplate.Must(template.ParseFiles("web/page.gohtml"))
            }

            func show(c echo.Context) error { return c.Render(200, "hello", nil) }
            func raw(w http.ResponseWriter, r *http.Request) {}
            func middleware() {}
            """,
            "web/page.gohtml": "", "templates/hello.html": "",
        ])
        #expect(try await workspace.follow("\"/users/:id\"", "main.go") == "main.go:25")
        #expect(try await workspace.follow("\"/users\"", "main.go") == "main.go:25")
        #expect(try await workspace.follow("\"GET /orders\"", "main.go") == "main.go:12")
        #expect(try await workspace.follow("\"/raw\"", "main.go") == "main.go:26")
        #expect(try await workspace.follow("\"web/page.gohtml\"", "main.go") == "web/page.gohtml:1")
        #expect(try await workspace.follow("\"hello\"", "main.go") == "templates/hello.html:1")
        #expect(await workspace.routes() == [
            "GET /users/:id → show", "POST /users → show", "GET /orders → s.list", "ROUTE /raw → raw",
        ])
    }

    @Test("GORM tags, preloads and table names lead to fields and models")
    func gorm() async throws {
        let workspace = try await OpenWorkspace([
            "go.mod": "module shop\ngo 1.22\nrequire gorm.io/gorm v1.25.0\n",
            "models.go": """
            package shop

            type Company struct {
            \tCode int
            \tStaff []User `gorm:"foreignKey:EmployerID"`
            }

            type User struct {
            \tEmployerID int
            \tEmployer *Company `gorm:"foreignKey:EmployerID;references:Code"`
            \tLanguages []Language `gorm:"many2many:user_languages"`
            }

            type UserLanguage struct{}

            type Language struct{ Name string }

            func (Language) TableName() string { return "spoken" }
            """,
            "store.go": """
            package shop

            import "gorm.io/gorm"

            func load(db *gorm.DB) {
            \tvar users []User
            \tdb.Where("id > ?", 1).Preload("Employer").Preload("Employer.Staff").Find(&users)
            \tdb.Table("spoken").Count(nil)
            \tdb.Table("companies").Count(nil)
            \tdb.Preload("Missing")
            \tsql, _ := db.Session(nil).DB()
            \tsql.Close()
            }
            """,
        ])
        #expect(try await workspace.follow("EmployerID\"`", "models.go") == "models.go:9")
        #expect(try await workspace.follow("EmployerID;", "models.go") == "models.go:9")
        #expect(try await workspace.follow("Code\"", "models.go") == "models.go:4")
        #expect(try await workspace.follow("user_languages", "models.go") == "models.go:14")
        #expect(try await workspace.follow("\"Employer\"", "store.go") == "models.go:10")
        #expect(try await workspace.follow("\"Employer.Staff\"", "store.go") == "models.go:5")
        #expect(try await workspace.follow("\"spoken\"", "store.go") == "models.go:16")
        #expect(try await workspace.follow("\"companies\"", "store.go") == "models.go:3")
        // Not every method of a query returns the query.
        #expect(try await workspace.follow("Close()", "store.go").contains("gorm.io/gorm v1.25.0"))
        #expect(try await workspace.follow("\"Missing\"", "store.go").hasPrefix("none: No field named"))
    }

    @Test("Recognises a framework that is copied into the repository")
    func vendored() async throws {
        let workspace = try await OpenWorkspace([
            "go.mod": "module shop\nrequire github.com/gin-gonic/gin v1.10.0\n",
            "vendor/github.com/gin-gonic/gin/gin.go": """
            package gin
            type Engine struct{ RouterGroup }
            type RouterGroup struct{}
            func Default() *Engine { return nil }
            func (g *RouterGroup) GET(path string, handlers ...any) {}
            """,
            "main.go": """
            package main
            import "github.com/gin-gonic/gin"
            func main() { r := gin.Default(); r.GET("/x", show) }
            func show() {}
            """,
        ])
        #expect(try await workspace.follow("\"/x\"", "main.go") == "main.go:4")
        #expect(try await workspace.follow("GET(\"", "main.go") == "vendor/github.com/gin-gonic/gin/gin.go:5")
        #expect(await workspace.routes() == ["GET /x → show"])
    }

    @Test("A project's own methods that share a framework's names are left alone")
    func ownNames() async throws {
        let workspace = try await OpenWorkspace([
            "go.mod": "module shop\n",
            "main.go": "package main\ntype R struct{}\nfunc (R) GET(p string, f func()) {}\nfunc h() {}\nfunc main() { R{}.GET(\"/x\", h) }\n",
        ])
        #expect(try await workspace.follow("\"/x\"", "main.go").hasPrefix("none:"))
        #expect(await workspace.routes().isEmpty)
    }
}

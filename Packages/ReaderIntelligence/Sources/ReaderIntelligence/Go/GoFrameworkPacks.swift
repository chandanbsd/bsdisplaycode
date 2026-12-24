import Foundation

/// Conventions of Go's standard library and common frameworks, as data. A callee is a full name with its import
/// path, so a project's own `GET` or `Handle` never matches.
enum GoFrameworkPacks {
    static let all = [standardLibrary, gin, echo, gorm]

    private static func names(_ owners: [String], _ members: [String]) -> [String] {
        owners.flatMap { owner in members.map { "\(owner).\($0)" } }
    }

    // MARK: Standard library

    static let standardLibrary = FrameworkRulePack(
        id: "go.net-http", displayName: "Go net/http and templates", license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["net/http", "html/template", "text/template"]),
        relations: [
            FrameworkRelationRule(
                id: "go.http.route", description: "HTTP route", kind: .route, language: .go,
                callees: names(["net/http", "net/http.ServeMux", "net/http.DefaultServeMux"], ["Handle", "HandleFunc"]),
                argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: 1),
                handlerWrappers: ["HandlerFunc", "StripPrefix"]
            ),
        ] + (0...2).map { (index: Int) in
            FrameworkRelationRule(
                id: "go.template.files-\(index)", description: "Template file", kind: .resource, language: .go,
                callees: names(
                    ["html/template", "text/template", "html/template.Template", "text/template.Template"], ["ParseFiles", "ParseFS"]
                ),
                argument: FrameworkArgumentSelector(index: index), targetPatterns: ["{value}", "**/{value}"]
            )
        },
        results: [
            FrameworkResultRule(language: .go, callees: ["net/http.NewServeMux"], type: "net/http.ServeMux"),
            FrameworkResultRule(
                language: .go, callees: ["html/template.New", "html/template.Must", "html/template.Template.Funcs", "html/template.Template.Delims"],
                type: "html/template.Template"
            ),
            FrameworkResultRule(
                language: .go, callees: ["text/template.New", "text/template.Must", "text/template.Template.Funcs", "text/template.Template.Delims"],
                type: "text/template.Template"
            ),
        ]
    )

    // MARK: Gin

    private static let ginRouters = ["Engine", "RouterGroup", "IRouter", "IRoutes"].map { "github.com/gin-gonic/gin.\($0)" }

    /// A route's last handler is the one that answers. Those before it are middleware.
    static let gin = FrameworkRulePack(
        id: "go.gin", displayName: "Gin", license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["github.com/gin-gonic/gin"]),
        relations: [
            FrameworkRelationRule(
                id: "gin.route", description: "Gin route", kind: .route, language: .go,
                callees: names(ginRouters, ["Any", "DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]),
                argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: -1)
            ),
            FrameworkRelationRule(
                id: "gin.handle", description: "Gin route", kind: .route, language: .go, callees: names(ginRouters, ["Handle", "Match"]),
                argument: FrameworkArgumentSelector(index: 1), handlerArgument: FrameworkArgumentSelector(index: -1)
            ),
            FrameworkRelationRule(
                id: "gin.html", description: "Gin template", kind: .resource, language: .go,
                callees: ["github.com/gin-gonic/gin.Context.HTML"], argument: FrameworkArgumentSelector(index: 1),
                targetPatterns: ["**/{value}"]
            ),
        ],
        results: [
            FrameworkResultRule(
                language: .go, callees: ["github.com/gin-gonic/gin.Default", "github.com/gin-gonic/gin.New"], type: ginRouters[0]
            ),
            FrameworkResultRule(language: .go, callees: names(ginRouters, ["Group"]), type: ginRouters[1]),
        ]
    )

    // MARK: Echo

    private static let echoPaths = ["", "/v4", "/v5"].map { "github.com/labstack/echo\($0)" }
    private static let echoRouters = echoPaths.flatMap { ["\($0).Echo", "\($0).Group"] }

    static let echo = FrameworkRulePack(
        id: "go.echo", displayName: "Echo", license: "Apache-2.0", detection: FrameworkDetection(importNames: echoPaths),
        relations: [
            FrameworkRelationRule(
                id: "echo.route", description: "Echo route", kind: .route, language: .go,
                callees: names(echoRouters, ["Any", "CONNECT", "DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT", "TRACE"]),
                argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: 1)
            ),
            FrameworkRelationRule(
                id: "echo.add", description: "Echo route", kind: .route, language: .go, callees: names(echoRouters, ["Add", "Match"]),
                argument: FrameworkArgumentSelector(index: 1), handlerArgument: FrameworkArgumentSelector(index: 2)
            ),
            FrameworkRelationRule(
                id: "echo.render", description: "Echo template", kind: .resource, language: .go,
                callees: names(echoPaths, ["Context.Render"]), argument: FrameworkArgumentSelector(index: 1),
                targetPatterns: ["**/{value}", "**/templates/{value}.*", "**/views/{value}.*"]
            ),
        ],
        results: echoPaths.flatMap { path in
            [
                FrameworkResultRule(language: .go, callees: ["\(path).New"], type: "\(path).Echo"),
                FrameworkResultRule(language: .go, callees: ["\(path).Echo.Group", "\(path).Group.Group"], type: "\(path).Group"),
            ]
        }
    )

    // MARK: GORM

    private static let gormPaths = ["gorm.io/gorm", "github.com/jinzhu/gorm"]
    private static let gormTag = ["tag:gorm"]
    /// The methods of a query that return the query.
    private static let gormQueries = [
        "Assign", "Attrs", "Begin", "Clauses", "Commit", "Count", "Create", "CreateInBatches", "Debug", "Delete", "Distinct",
        "Exec", "Find", "FindInBatches", "First", "FirstOrCreate", "FirstOrInit", "Group", "Having", "InnerJoins", "InstanceSet",
        "Joins", "Last", "Limit", "MapColumns", "Model", "Not", "Offset", "Omit", "Or", "Order", "Pluck", "Preload", "Raw",
        "Rollback", "RollbackTo", "Save", "SavePoint", "Scan", "Scopes", "Select", "Session", "Set", "Table", "Take", "Unscoped",
        "Update", "UpdateColumn", "UpdateColumns", "Updates", "Where", "WithContext",
    ]

    static let gorm = FrameworkRulePack(
        id: "go.gorm", displayName: "GORM", license: "Apache-2.0", detection: FrameworkDetection(importNames: gormPaths),
        relations: [
            FrameworkRelationRule(
                id: "gorm.association", description: "GORM association", kind: .field, language: .go,
                callees: names(gormPaths, ["DB.Association", "DB.InnerJoins", "DB.Joins", "DB.Preload"]),
                argument: FrameworkArgumentSelector(index: 0)
            ),
            FrameworkRelationRule(
                id: "gorm.table", description: "GORM table", kind: .table, language: .go, callees: names(gormPaths, ["DB.Table"]),
                argument: FrameworkArgumentSelector(index: 0), transforms: [.snakeCase, .plural], tableNameMember: "TableName"
            ),
            FrameworkRelationRule(
                id: "gorm.many2many", description: "GORM join table", kind: .table, language: .go, callees: gormTag,
                argument: FrameworkArgumentSelector(label: "many2many"), transforms: [.snakeCase, .plural], tableNameMember: "TableName"
            ),
        ] + ["foreignKey", "references", "joinForeignKey", "joinReferences"].map { (label: String) in
            FrameworkRelationRule(
                id: "gorm.\(label)", description: "GORM key", kind: .field, language: .go, callees: gormTag,
                argument: FrameworkArgumentSelector(label: label)
            )
        },
        results: gormPaths.map { path in
            FrameworkResultRule(language: .go, callees: ["\(path).Open"] + gormQueries.map { "\(path).DB.\($0)" }, type: "\(path).DB")
        }
    )
}

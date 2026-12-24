# Navigate a Go project
covers: reading Go module files, following Go names through packages, embedding and written types, finding what implements an interface, following routes, templates and GORM strings, and opening required modules and standard-library source

## The flow

```mermaid
flowchart TD
    Manifests[go.mod, go.work, go.sum, .go-version] --> Summary[GoProjectSummary]
    Files[.go files] --> Indexer[GoIndexer]
    Indexer --> Index[WorkspaceIndex]
    Summary --> Graph[GoPackageGraph: packages by import path]
    Index --> Graph
    Tap[Tap a name, import path, string or field tag] --> Rule{Framework relation?}
    Rule -->|Yes| Target[Handler, template, field or type]
    Rule -->|No| Resolver[GoResolver]
    Graph --> Resolver
    Resolver -->|One| Open[Open it]
    Resolver -->|Several, or only possible| Choose[Choose Destination]
    Resolver -->|Outside the workspace| Path{Import path starts with a domain?}
    Path -->|Yes| Module[Module at the version of go.mod]
    Path -->|No| Std[Standard library at the stated Go version]
    Module & Std --> Sum{Matches its checksum?}
    Sum -->|Yes| Library[Read its source]
    Sum -->|No| Reason[Reason in an alert]
```

Go names a package by its folder, so the module files are what connects an import to a place. Nothing is built or generated. [Following a name](../architecture/README.md#follow-a-name), [outside the workspace](../architecture/README.md#look-outside-the-workspace-for-rust-and-go)

## Walkthrough

1. A *module* is a folder with a `go.mod`, which names the module and requires others at exact versions. `GoModuleParser` reads it line by line, and `go.work`, which builds several modules together, in the same way. With a `go.work`, the highest version that any of its modules requires counts. [Module files](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoModule.swift), [summary](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoProjectSummary.swift)
2. Go code has almost no semicolons, but its grammar does: the end of a line ends a statement after certain tokens. `GoLexer` adds a `;` that takes no space there, so the indexer can look for one:

   ```swift
   private static let statementEnds: Set<String> = [")", "]", "}", "break", "continue", "fallthrough", "return", "++", "--"]
   ```

   Names, numbers and strings end a statement too. [Lexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoLexer.swift)
3. `GoIndexer` declares types, fields, functions, methods, constants and variables. Local names, imports and written types become `GoFileFacts`. A method belongs to the type of its *receiver*, the parameter before its name, as in `func (o *Order) Total()`. [Declarations](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoIndexer+Declarations.swift), [facts](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoFileFacts.swift)
4. All files of a folder with the same package name are one *package*. `GoPackageGraph` groups them and finds the package behind an import path. A `vendor` folder comes first:

   ```swift
   for folder in WorkspacePath.ancestors(of: file) {
       if let package = packageByDirectory[WorkspacePath.joining(folder, "vendor/\(path)")] { return package }
   }
   ```

   Then come the file's own module, the modules that a `go.work` lists with it, and folders that `replace` names. Another module of the repository does not count, because the build may use a different version of it. [Package graph](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoPackageGraph.swift)
5. `GoResolver.lookup` follows Go's order: the blocks around the name, its package, the file's imports, and the names that are always there, such as `len`. From another package, only names with a capital first letter are visible. [Resolver](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoResolver.swift)
6. For `order.Total`, the type of `order` comes from what the code writes. `order, err := model.New(1)` is kept as `model.New()#0`, the first result of a call, and `GoExpression` reads that text. A struct can *embed* another type and has its members as its own. The members at the least depth win, so the search goes level by level:

   ```swift
   if !found.isEmpty { return found.unique }
   let next = level.flatMap { embeddedTypes(of: $0, depth: depth + 1) }
   ```

   [Types](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoResolver+Types.swift), [expression](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoExpression.swift)
7. A Go type implements an *interface* by having its methods. No line of code says so. **Symbol Details** therefore compares names and signatures, and starts from the method that the fewest types have:

   ```swift
   guard let methods = required, let rarest = methods.map({ implementers(of: $0.name) }).min(by: { $0.count < $1.count })
   ```

   [Hierarchies](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoResolver+Hierarchies.swift)
8. Packs of relations exist for `net/http` and templates, Gin, Echo and GORM. In Gin the handler is the last argument, which an index of `-1` says. GORM adds two things that Python's packs do not need. A field *tag*, the string after a field, counts as a call named `tag:gorm`, and a type without a `TableName` method gets its table name from its own name:

   ```swift
   argument: FrameworkArgumentSelector(index: 0), transforms: [.snakeCase, .plural], tableNameMember: "TableName"
   ```

   So `db.Table("companies")` leads to `Company`. [Go packs](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoFrameworkPacks.swift)
9. A name outside the workspace is an import path with a member, such as `net/http.Server.Close`. Only the paths of the standard library start without a domain. Its version comes from the nearest `.go-version`, then a `toolchain` line, then the `go` line, which is the oldest version the project supports. The `go.work` comes before the `go.mod`. [Toolchain](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoToolchain.swift)
10. A module comes from Go's proxy as a ZIP file. Its `h1` checksum in `go.sum` is not that of the ZIP, but of a list of every file with its own checksum, so the app makes the same list:

    ```swift
    let list = lines.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }.map(\.line).joined()
    let sum = "h1:" + Data(SHA256.hash(data: Data(list.utf8))).base64EncodedString()
    ```

    Without a `go.sum`, the checksum comes from Go's public database. The license in the header is recognized by the text of the license file. [Source store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoSourceStore.swift), [license text](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/LicenseText.swift)
11. The library is indexed one package at a time, when a name first leads into it. A member that comes from another package, such as `Body.Close` of an HTTP response, is followed there. One lookup reads at most twelve packages.
12. The **Go** section of the sidebar lists `main` functions, modules with the versions they require, and `go.work` files. **Download Dependency Sources** fetches the standard library and every direct requirement. [Sidebar section](../../../App/Views/Sidebar/GoProjectSection.swift)

## Alternatives and why this one

- Go's own tools would know every type and find every implementation. **Inferred** reason for reading tokens: they are programs that iPadOS cannot run beside the app, and the project need not build.
- Files for other platforms could be left out. Files for every platform are read alike, as the comment on `GoIndexer` says, so a function written twice gives two candidates.
- Large files of a module could be skipped while unpacking. Every file counts toward the module's checksum, as the comment on `GoSourceStore.limits` says, so all of them are read and only the Go files are kept.

## Pitfalls and failure modes

- Without a `go` line, a `toolchain` line or a `.go-version` file, standard-library names give a reason.
- A module that `replace` points to a folder opens only when that folder is in the workspace.
- A private module is asked for at Go's public servers, which do not have it. An alert says so, but the module's path has been sent.
- Two modules in one repository without a `go.work` or `replace` do not see each other's source. The import counts as outside.
- An interface that embeds one from outside the workspace has unknown methods, so no type is listed as implementing it.
- Names that come from C through `cgo` have no Go source.
- Test files are visible only from test files.
- A repository that an earlier build saved has no `.go` files until its snapshot is made again. [Why](02-read-a-saved-repository.md#pitfalls-and-failure-modes)
- Names in downloaded files cannot be tapped.

## Practice

- Trace `order.Key()` when `Order` embeds `Base` and only `Base` declares `Key`. Expected answer: nothing at the first level, then `Base` at the second, and its method opens.
- Trace `r.POST("/orders", auth(), orders.Create)` in a Gin app. Expected answer: tapping the string opens `orders.Create`, because the last handler answers and `auth()` is middleware.
- Trace an import of `example.com/lib` from `app/` when `lib/` is in the same repository, first without a `go.work` and then with one that lists both. Expected answer: first it is outside the workspace, then `lib/` opens.
- Trace **Symbol Details** of an interface with `Load(id int) error` and a type with `Load(id string) error`. Expected answer: the type is not listed, because the signatures differ.

# Read and navigate Go projects
covers: reading Go projects, jumping to definitions, seeing what implements an interface, following routes, templates and GORM strings, and reading the source of required modules and the standard library

## What it is and why

Open a Go project and follow its names through packages, embedded types and interfaces. The app never builds the project and runs none of its code. It reads the module files to find the version of each library, so the source it opens is the source the project uses.

## Who can use it

Anyone who opens a folder or repository with `.go` files. A connection is needed the first time a module or the standard library is opened.

## What a person can do

```mermaid
flowchart LR
    Open[Open a Go project] --> Section[Go section in the sidebar]
    Section --> Program[Open a main function]
    Section --> Download[Download Dependency Sources]
    Open --> Tap[Tap a name, import or string]
    Tap -->|In the project| Definition[Read the declaration]
    Tap -->|Several fit| Choose[Choose Destination]
    Tap -->|Required module or standard library| Library[Read its source]
    Open --> Symbols[Find a route by its URL in Symbols]
```

1. Open the project. The **Go** section lists its `main` functions, its modules and its `go.work` files. Tap a program to open it.
2. Expand a module to see its `go.mod` and what it requires, with the version in use. A module that only other modules need is marked **indirect**.
3. Tap a name to go to its declaration, or an import path to open the package. Embedded types, generic types and written types are followed. Code in a `vendor` folder opens there.
4. Tap a route such as `"GET /orders"` in `net/http`, Gin or Echo to open its handler, or a template's file name to open the template. With GORM, tap a field name in a tag or in `Preload("Orders")` to open the field, and a table name to open its type.
5. Open **Symbols** and type part of a URL to find a route, listed with its method and handler, such as `POST /orders → orders.Create`.
6. Use **Outline** and **Symbol Details** as in [Swift projects](swift-and-apple-reader.md). The details of an interface list the types that implement it, although Go code does not say so.
7. Tap a name from a module or the standard library to read its source. The header shows the module, license and version. For the standard library it also says when the oldest supported version was chosen.
8. Tap **Download Dependency Sources** to fetch the standard library and every directly required module for reading offline.

## When things go wrong

| What you see | What it means and what to do |
| --- | --- |
| **No module that go.mod requires provides …** | Add the module to `go.mod`. |
| **The project states no Go version** | Add a `go` line to `go.mod`. |
| **go.mod replaces … with the folder …** | The folder is not in the opened project. Open the folder that holds both. |
| **proxy.golang.org has no …** or **sum.golang.org has no …** | The module is private, or the version does not exist. Private modules cannot be opened. |
| **The type of the value before … is not known here** | The names listed are possibilities. Pick the one that fits. |
| **This name comes from C code through cgo** | There is no Go source to open. |
| **… is not downloaded yet and could not be fetched** | Connect once. The source stays readable afterwards. |
| **… does not match its checksum in go.sum** | The download was changed, or `go.sum` is wrong. It was thrown away. |
| No Go files in a repository you saved earlier | It was saved by an older version of the app. Tap **Pull**. If that finds nothing new, remove the repository and clone it again. |

## Limits today

Files for every platform are offered. Two modules in one repository see each other's source only through a `go.work` or a `replace` line. Opening a required module sends its path to Go's public servers, also when it is private. **Symbols** lists at most 20 routes for a search. Names in downloaded files cannot be tapped, and downloads cannot be removed in the app. [Navigate a Go project](../course/14-navigate-a-go-project.md)

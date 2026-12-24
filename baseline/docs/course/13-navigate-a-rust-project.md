# Navigate a Rust project
covers: reading Cargo files, following Rust names through crates, modules, imports, traits and written types, following routes, templates and Serde strings, and opening pinned crates and standard-library source

## The flow

```mermaid
flowchart TD
    Manifests[Cargo.toml, Cargo.lock, rust-toolchain] --> Summary[RustProjectSummary]
    Files[.rs files] --> Indexer[RustIndexer]
    Indexer --> Index[WorkspaceIndex]
    Summary --> Graph[RustModuleGraph: crates and their modules]
    Index --> Graph
    Tap[Tap a name or string] --> Rule{Framework relation?}
    Rule -->|Yes| Target[Handler, template, function or type]
    Rule -->|No| Resolver[RustResolver]
    Graph --> Resolver
    Resolver -->|One| Open[Open it]
    Resolver -->|Several, or only possible| Choose[Choose Destination]
    Resolver -->|Outside the workspace| Version{Does the project fix a version?}
    Summary --> Version
    Version -->|Yes, for a crate| Crate[Source from crates.io]
    Version -->|Yes, for the standard library| Std[rust-src from static.rust-lang.org]
    Version -->|No| Reason[Reason in an alert]
```

Nothing is compiled, and no build script runs. The resolver uses only the types that the source writes down. Where they end, it offers candidates or a reason. [Following a name](../architecture/README.md#follow-a-name), [outside the workspace](../architecture/README.md#look-outside-the-workspace-for-rust-and-go)

## Walkthrough

1. A Rust *package* has a `Cargo.toml`, and each library, program, test or example it builds is a *crate*. `CargoParser` reads packages, dependencies, features and targets, and fills in what a package takes from its workspace with `version.workspace = true`. `CargoPackage.targets` adds the crates that Cargo finds by where a file is, such as `src/main.rs` or `examples/demo.rs`. [Parser](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/CargoParser.swift), [package](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/CargoPackage.swift)
2. `RustLexer` makes `CodeToken` values, and `TokenList` pairs every bracket once, so finding the end of a block takes one step. Go uses the same two types. `RustIndexer` declares modules, types, traits, `impl` blocks, functions, fields and macros. Parameters, local names, imports and types become `RustFileFacts`. [Token list](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Support/CodeToken.swift), [indexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustIndexer.swift), [facts](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustFileFacts.swift)
3. Source can be nested without end, and a reader that calls itself for each level would use up the stack and end the app. Every such reader checks first:

   ```swift
   guard !stack.isLow else { return }
   ```

   `StackSpace` compares the address of a local variable with the end of the thread's stack. [Stack space](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Support/StackSpace.swift)
4. A Rust file is part of a program only when a `mod` item names it. `RustModuleGraph` starts at the first file of each crate and follows them:

   ```swift
   // `orders.rs` keeps its modules in `orders/`. A crate's first file and `mod.rs` keep them beside them.
   let base = parent == nil || stem == "mod" ? folder : WorkspacePath.joining(folder, stem)
   ```

   Files that nothing names start a crate of their own, so a folder without a manifest works too. [Module graph](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustModuleGraph.swift)
5. `RustResolver` turns a path such as `crate::orders::Order` into an `Entity`, an enum of what a name can stand for. It looks at local names, items of the enclosing function, the module with its imports, crates, and last the *prelude*, the names Rust makes available everywhere. An item without `pub` is found only from its own module and the modules inside it. [Paths](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustResolver+Paths.swift)
6. For `order.total()` the resolver needs the type of `order`. The indexer keeps where a value comes from as short text that `RustExpression` reads. For `let line = order.first()?;` it is `order.first()?`. Each step after the start is a case of an enum:

   ```swift
   case .unwrap:
       return isOptional(value) ? value.arguments.first ?? nil : type
   ```

   Here `?` takes the value out of an `Option` or `Result`. What the containers of the standard library give back is listed in `RustStandardNames`, because their source is not in the workspace. [Types](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustResolver+Types.swift), [expression](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustExpression.swift), [standard names](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustStandardNames.swift)
7. The members of a type are in its `impl` blocks, which can be in any file of the crate. A *trait* is a set of methods that a type can implement. The resolver looks at the type's own members first, then at what its traits provide, then at the type it dereferences to. When a trait may apply only within bounds, the method is a candidate and not a destination.
8. Strings are followed with *relations*, as in [Python](12-navigate-a-python-project.md). A pack for Axum says that the second argument of `route` holds the handlers, wrapped in calls named after HTTP methods:

   ```swift
   id: "axum.route", description: "Axum route", kind: .route, language: .rust, callees: ["axum::Router::route"],
   argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: 1),
   handlerWrappers: methods + ["any"]
   ```

   Packs exist for Axum, Actix Web, Rocket, Tokio and Serde. Their `results` say what type a function such as `Router::new` returns, so a call on the result is recognized before the framework's source is on the iPad. [Rust packs](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustFrameworkPacks.swift), [navigator](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRelationNavigator.swift)
9. A name outside the workspace has a full path, such as `serde::Serialize`. `RustSourceStore` first asks where `Cargo.toml` takes the crate from, in the dependency or in `[patch]`, the table that puts another source in place of a crate. A Git repository, another registry or a folder outside the workspace ends the lookup with a reason, whatever the lock file says. Otherwise the version comes from the nearest `Cargo.lock`, or from an `=` requirement when there is none. The standard library uses the nearest `rust-toolchain` file, or else the `rust-version` of the package. The last is the oldest version the project supports, and the header says so. [Source store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustSourceStore.swift), [toolchain](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustToolchain.swift)
10. `SourceArchiveStore` downloads and unpacks. It is an actor, but an actor can start other work while one call waits. A dictionary of running tasks therefore makes two requests for a crate share one download:

    ```swift
    if let running = downloads[path] { return try await running.value }
    ```

    The archive must match its SHA-256. The files are written to a staging folder with a marker, and the folder is moved into place whole. [Archive store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/SourceArchiveStore.swift)
11. The library is indexed without function bodies. A crate can offer what another one declares, as `serde` does with `serde_core`. Such a name is followed into the other crate, up to six times.
12. The **Rust** section of the sidebar lists programs, packages with their targets, features and dependencies, toolchain files and lock files. **Download Dependency Sources** fetches the standard library, every main dependency with a fixed version, and the crates whose names those offer. [Summary](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustProjectSummary.swift), [sidebar section](../../../App/Views/Sidebar/RustProjectSection.swift)

## Alternatives and why this one

- The Rust compiler or rust-analyzer would know every type. The engineer **confirmed on 2026-12-24** the reason for reading tokens: they expand macros and run build scripts, which are code of the opened project, and the app stays self-contained on a folder that was never built.
- A dependency with a range could open its newest release. A range alone fixes nothing, as the comment on `release(of:from:)` says, so the alert asks for a `Cargo.lock`.
- The types that framework functions return could come from the framework's source. The app has that source only after a download, as the comment on `FrameworkResultRule` says, so a pack states them.
- A library could be indexed with its function bodies. It is asked only for what others can name, and leaving bodies out is much faster, as the comment on `RustIndexer.index` says.

## Pitfalls and failure modes

- `stable`, `beta` and `nightly` name no fixed release, so standard-library names give a reason. `1.75.0` or `nightly-2024-01-01` work.
- A crate that `Cargo.toml` or `Cargo.lock` takes from Git or another registry is not downloaded, and crates.io is not asked for it.
- Without a `Cargo.lock`, `[patch]` counts only for the crates that the project's own `Cargo.toml` files depend on. A crate that a downloaded crate requires with `=` opens from crates.io, also when the project patches it. The same goes for a crate that only `[replace]` or `.cargo/config.toml` takes from elsewhere, because neither is read.
- A `[patch]` counts for every package in the folders below it, also when Cargo does not use it because the version does not fit or the package has a workspace of its own. Such a crate gives a reason, although the project uses the one from crates.io.
- When `Cargo.lock` has the same version of a crate from two sources, such as two registries, neither opens.
- A crate in a folder outside the opened workspace gives a reason. crates.io is not asked, because only the project knows that crate, as the comment in `release(of:from:)` says. Open the folder that holds both.
- Macros with arguments are not expanded. A name that a macro was given is offered as a candidate at the macro call.
- Every `#[cfg]` branch counts, so a function written for two platforms gives two candidates.
- Crates that `cargo vendor` copied into a `vendor` folder open there, and the sidebar lists each one as a package.
- Names in downloaded files cannot be tapped.

## Practice

- Trace `total` in `orders.first().unwrap().total()`, where `orders` is `&[Order]` and only the trait `Priced`, which `Order` implements, declares `total`. Expected answer: a slice gives an `Option<Order>`, `unwrap` gives `Order`, its own `impl` blocks have no `total`, and the method in `Priced` opens.
- Trace `.route("/orders", get(list).post(create))` in an Axum app. Expected answer: tapping the string offers `list` and `create`, and **Symbols** has `GET /orders → list` and `POST /orders → create`.
- Trace `web::Handler`, where the crate `web` has only `pub use web_core::Handler;`. Expected answer: `web` declares nothing with that name, so the lookup goes on in `web-core` at the version of the lock file, and the header names that crate.

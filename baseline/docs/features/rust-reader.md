# Read and navigate Rust projects
covers: reading Rust projects, jumping to definitions, following routes, templates and Serde strings, and reading the source of locked crates and the standard library

## What it is and why

Open a Rust project and follow its names through modules, imports, traits and crates. The app never builds the project and runs none of its code. It reads the Cargo files to find the version of each crate, so the source it opens is the source the project uses.

## Who can use it

Anyone who opens a folder or repository with `.rs` files. A connection is needed the first time a crate or the standard library is opened.

## What a person can do

```mermaid
flowchart LR
    Open[Open a Rust project] --> Section[Rust section in the sidebar]
    Section --> Program[Open a program's main function]
    Section --> Download[Download Dependency Sources]
    Open --> Tap[Tap a name or a string]
    Tap -->|In the project| Definition[Read the declaration]
    Tap -->|Several fit| Choose[Choose Destination]
    Tap -->|Locked crate or standard library| Library[Read its source]
    Open --> Symbols[Find a route by its URL in Symbols]
```

1. Open the project. The **Rust** section lists its programs, its packages, and its toolchain and lock files. Tap a program to open its `main` function.
2. Expand a package to see its manifest, what Cargo builds from it, its features, and its dependencies with the version in use. Tap a manifest, lock file or target to read it.
3. Tap a name to go to its declaration. Modules, imports, traits, `impl` blocks and written types are followed.
4. In Axum, Actix Web and Rocket projects, tap a route such as `"/orders"` to open the function that answers it. In Rocket, tap a template's name to open the file. With Serde, tap a string such as `"stamps"` in `#[serde(with = "stamps")]` to open what it names.
5. Open **Symbols** and type part of a URL to find a route, listed with its method and handler, such as `GET /orders → list`.
6. Use **Outline** and **Symbol Details** as in [Swift projects](swift-and-apple-reader.md). Every `impl` block is listed with what it implements. The details of a trait list the blocks that implement it.
7. Tap a name from a crate or the standard library to read its source. The header shows the crate, license and version. For the standard library it also says when the oldest supported version was chosen.
8. Tap **Download Dependency Sources** to fetch the standard library and the main dependencies for reading offline.

## When things go wrong

| What you see | What it means and what to do |
| --- | --- |
| **… is declared but not fixed to one version** | Add a `Cargo.lock` to the project. |
| **The project states no Rust version** | Add a `rust-toolchain.toml`, or `rust-version` in `Cargo.toml`. |
| **The project uses Rust's 'stable' channel, which names no fixed release** | The same goes for `beta` and `nightly`. Name a release, such as `1.75.0`. |
| **This reader downloads crates from crates.io only** | The crate comes from Git or another registry, and its source cannot be opened. |
| **The type of the value before … is not known here** | The names listed are possibilities. Pick the one that fits. |
| **A macro in that module may generate it** | The name is not written in the source, so there is no place to open. |
| **… is not downloaded yet and could not be fetched** | Connect once. The source stays readable afterwards. |
| **… does not match its published SHA-256** | The download was damaged or changed, and was thrown away. Try again. |
| No Rust files in a repository you saved earlier | It was saved by an older version of the app. Tap **Pull**. If that finds nothing new, remove the repository and clone it again. |

## Limits today

Macros that take arguments are not expanded. Code for every platform and feature is offered. A crate that lies in a folder outside the opened project can be mistaken for a crate of the same name on crates.io, so open the folder that holds both. **Symbols** lists at most 20 routes for a search. Names in downloaded files cannot be tapped, and downloads cannot be removed in the app. [Navigate a Rust project](../course/13-navigate-a-rust-project.md)

# 00005 Multilanguage project support
date: 2026-12-20

## End state

```mermaid
flowchart LR
    Folder["Folder from Files"] --> Project["Project on iPad"]
    Git["Saved Git revision"] --> Project
    Project --> Language["Declarations and references"]
    Project --> Packages["Targets, modules and dependencies"]
    Project --> Framework["Framework conventions and resources"]
    Language --> Reader["Browse and follow links offline"]
    Packages --> Reader
    Framework --> Reader
    Index["Optional matching compiler index"] -.->|Later enhancement| Reader
```

*A reader can explore a project on an iPad without building it or connecting to a development machine.*

```mermaid
flowchart LR
    Tap["Tap a reference"] --> Resolve{"What does the project establish?"}
    Resolve -->|One known destination| Open["Open the declaration or resource"]
    Resolve -->|Several candidates| Choose["Show candidates with context"]
    Choose -->|Reader selects one| Open
    Resolve -->|Insufficient evidence| Stay["Stay in place and explain why"]
    Open -->|Back| Tap
```

*The reader can tell a resolved reference from a possible match.*

### Every language milestone

- [ ] The app targets iPad only. Opening a folder or cloning the same revision exposes the same supported source, project files, documentation and resources. A mixed repository keeps each language's navigation and rendering available together.
- [ ] Readers can browse highlighted source with line numbers in every existing theme, scan a file outline, search symbols across the workspace and read documentation at a declaration.
- [ ] Readers can go to definitions, find references, explore types, conformances and implementations, and follow callers and callees wherever the available project information establishes those relationships. Results identify the file and enclosing context. Back restores the original reading position.
- [ ] Project browsing exposes entry points, targets, modules, configurations, dependencies and their relationships. Navigation respects scope, imports, the selected project context and dependency versions. Missing settings, ambiguous overloads, generated code and runtime choices follow the outcomes above.
- [ ] Readers can follow references into available standard library, SDK and dependency declarations or source. The reader distinguishes source from interfaces and documentation. It identifies unavailable or unverified versions and never silently substitutes another version.
- [ ] Supported dependency sources can be downloaded for offline use. Previously saved projects and downloaded dependencies remain readable across launches without a network connection. Missing downloads leave local reading available.
- [ ] Analysis runs on the iPad. No Mac, build, companion app, hosted analysis or upload of source is required. Opening a project never executes its code, manifests, install hooks, build scripts, macros or plugins.
- [ ] Reading remains responsive while indexing large projects. Indexing uses bounded memory, persists across launches and updates incrementally. Edits in Files, branch changes and pulls keep results aligned with the displayed files. Failed updates leave the last readable revision intact.
- [ ] Existing C# project navigation, package downloads, decompilation safeguards, Markdown views and links, split view, history, accessibility and Git workflows continue to work.

### Frameworks and custom conventions

- [ ] The reader recognizes frameworks in each project, including multiple frameworks in one workspace. Readers can follow relationships expressed through conventions, configuration, routes, templates and resources as well as ordinary language references.
- [ ] Built-in framework support can evolve independently for each framework. Contributors can extend it through the open-source project. Readers can import and remove community or private declarative rules without rebuilding the app.
- [ ] A reader can define a convention that maps a literal such as `render("dashboard")` to a template in a custom directory. A computed name with no known value stays unresolved. Conflicting rules expose the possible destinations.
- [ ] Rules describe relationships only. They cannot execute scripts, load executable plugins, initiate network access or read arbitrary files outside the authorized project. Invalid rules explain the problem and leave normal navigation available.

### Milestones in delivery order

Complete the shared checklist and the ecosystem coverage for each row before starting the next. Shared capabilities arrive with Swift.

| Order | Language and project support | Frameworks and representative navigation |
| --- | --- | --- |
| 1 | Swift, Xcode, Swift Package Manager and CocoaPods | Apple frameworks, mixed-language targets and resources as detailed below |
| 2 | Python with pyproject.toml, pip, Poetry and uv | Django, Flask, FastAPI and SQLAlchemy. Connect routes to views, models and templates. |
| 3 | Rust with Cargo workspaces, crates, targets, features and locked dependencies | Axum, Actix, Rocket, Tokio and Serde. Follow modules, traits, implementations, handlers and statically visible attributes. |
| 4 | Go with modules and workspaces | Standard library, Gin, Echo and GORM. Follow package imports, interface implementations, handlers and model mappings. |
| 5 | Elixir with Mix, umbrella projects and Hex | Phoenix, LiveView, Ecto and OTP. Follow scoped resource routes through pipelines to controller actions, LiveViews, HEEx components, schemas, associations, migrations and supervision trees. |
| 6 | Lua with LuaRocks | Lapis and LÖVE. Follow `require` paths, modules built as tables, metatables, inheritance and the types written in annotations. |
| 7 | JavaScript, TypeScript, JSX and TSX with npm, Yarn, pnpm and Bun | React, Next.js, Vue, Angular, Express and Svelte. Follow component uses, imports, routes and templates across packages. |
| 8 | Java with Maven and Gradle | Spring Boot, Jakarta EE and Hibernate. Follow annotated endpoints, injection candidates and entity mappings. |
| 9 | PHP with Composer | Laravel, Symfony and WordPress. Follow routes, controller actions, service bindings, middleware, hooks, models and migrations. Resolve Laravel's `view('users.show')` to the corresponding Blade template and follow its layouts and components. |

### Review and merge order

- [ ] Each milestone has its own stack of pull requests, except Rust and Go, and Elixir and Lua, which share one per pair (see D7). The first PR targets `main`. Each subsequent PR targets the branch immediately below it. Descriptions link neighboring PRs as they open. When a lower PR changes, update the dependent branches so reviewers see only the changes for each step.
- [ ] Open each implementation PR when its changes and tests are ready for independent review. The Swift stack starts with this specification, then Apache 2.0 licensing, language providers, shared indexing and navigation, and framework extensions.
- [ ] Continue the Swift stack with parsing and highlighting, symbol navigation, Xcode projects, SwiftPM and dependencies, Apple framework support, resources, then integration and performance verification. Documentation PRs follow acceptance of the code.
- [ ] Merge approved PRs from the bottom of the stack up. Start the next language from the updated `main` only after the entire preceding stack has merged.

### Swift and Apple projects

- [ ] Readers can explore Xcode workspaces and projects, shared schemes, targets, membership, configurations, build settings and references between targets. They can locate app, extension and test entry points. The platform of the project being read does not limit what can be opened on iPad.
- [ ] Readers can browse Swift package products, targets, local and pinned dependencies, and CocoaPods relationships. They can follow definitions across Swift and exposed Objective-C, Objective-C++, C and C++ declarations in mixed projects.
- [ ] Swift navigation covers extensions, protocols, generic constraints, property wrappers, attributes, actors, concurrency, conditional branches, macro uses and documentation comments. A macro use can lead to its declaration even when the expansion is unavailable.
- [ ] Readers can explore SwiftUI, UIKit, AppKit, Foundation, SwiftData and Core Data relationships. Where lawful source or interfaces are unavailable, the reader offers available documentation or explains the gap.
- [ ] Tapping a literal SwiftUI image or color name opens the relevant asset preview. Localization references lead to translations. Readers can inspect string catalogs, property lists, entitlements, capabilities, privacy manifests, build configuration files, storyboards, XIBs, Core Data models and Metal source.

### Configuration files and plain text

- [ ] Readers can open every text file of a project. A file in a format the reader does not know is shown as plain, read-only text. Binary files, and such text files over 2 MB, are left out.
- [ ] Dockerfiles and Containerfiles, Compose files, Podman's Quadlet units, YAML, TOML, INI, `.env` and other common configuration formats are highlighted in every theme, also in hidden files and in hidden folders that hold configuration, such as `.github`.
- [ ] Readers can scan an outline of Docker, YAML, TOML and unit files, and follow the names in them: a build stage, a build argument, a service, volume or network, a YAML alias, a job that another needs, and a path to a file of the project.

### Licensing and verification

- [ ] The project's own code carries the Apache License 2.0. Third-party components retain their licenses and required notices. Every bundled dependency, transitive dependency, grammar and distributed framework definition has a recorded version, verified integrity and a license review for source and App Store distribution. Prefer permissive licenses and review exceptions individually.
- [ ] Redistribution rights for SDK material, interfaces, source and generated data are checked separately. Access to an installed SDK or a public repository alone never qualifies its contents for bundling.
- [ ] Each milestone has automated coverage and an end-to-end check in the running iPad app using real projects. Verify correct, ambiguous and unresolved jumps, a framework relationship, a dependency jump, an imported rule, an offline reopen and an update that moves a declaration. Record the projects and revisions, indexing time, peak memory and reading responsiveness on a large workspace.
- [ ] Report each milestone against this checklist, including regression results for earlier languages. Identify any unsupported cases, why they cannot be resolved and what the reader sees. Any reduction in agreed coverage requires explicit review before moving on.

### Later enhancement

- [ ] Readers can optionally import compiler-generated symbol and reference data for a matching revision and build context. Stale or incompatible data is identified and ignored. Removing the index leaves on-device navigation intact. This enhancement is outside the milestone completion criteria.

## Arrival decisions

### D1. Make projects and frameworks part of the reading experience

Readers need to trace behavior across source, dependencies and resources. Xcode target membership, a Laravel view name and a Phoenix route can all determine where to look next.

**Not taken.** Stopping at C# feature parity would leave project structure and convention-based links unexplored.

### D2. License the project under Apache 2.0

The project needs explicit reuse terms and a patent grant while remaining open to permissively licensed components.

**Not taken.** MIT lacks the explicit patent grant we want. GPLv3 would impose reciprocal terms beyond the intended distribution model.

### D3. Focus this release on iPad

The reading experience and performance work can focus on iPad windows, input and resources.

**Not taken.** iPhone support belongs to a future release. Other host platforms are outside the product scope.

### D4. Provide independent on-device analysis with optional enrichment later

Someone opening a repository from Files or Git should be able to start reading immediately. A matching compiler index can later improve precision for types and generated symbols.

**Not taken.** Requiring external tooling would exclude iPad-only readers. Ruling out imported indexes entirely would discard useful information from existing builds.

### D5. Support built-in, community and private framework conventions

Teams can describe conventions specific to their projects and share rules independently of app releases.

**Not taken.** Built-in support alone would tie every change to the app. Separately maintained modules alone would still require a new build for private conventions. Executable plugins would violate the reader's data-only model.

### D6. Complete one ecosystem at a time, starting with Swift

Swift establishes the shared capabilities against real Apple projects. Each subsequent language reaches the same reading goals in the agreed order.

**Not taken.** Introducing all eight languages at a basic level would leave project navigation unfinished across the board. Doing that for the remaining seven after Swift would postpone the same problem.

**Amended 2026-12-22 (see `00006-python-language-support`).** Python is now delivered second, ahead of JavaScript/TypeScript and Rust. The earlier order was Swift, JavaScript/TypeScript, Rust, Python, then the rest.

**Amended 2026-12-24.** Rust and Go are now delivered third and fourth, ahead of JavaScript/TypeScript, because the engineer asked for them next. The earlier order was Swift, Python, JavaScript/TypeScript, Rust, Go, then the rest.

**Amended 2026-12-24, again.** Elixir is now delivered fifth, ahead of JavaScript/TypeScript, because the engineer asked for it next. Lua was not one of the eight languages and joins as the sixth. Configuration files and plain text were asked for with them. The earlier order was Swift, Python, Rust, Go, JavaScript/TypeScript, Java, PHP, then Elixir.

### D7. Keep each language in its own PR stack

Reviewers can assess a change and its tests against the work it depends on. Finishing the stack gives the next language a stable starting point.

**Not taken.** One stack across eight languages would make changes to early work ripple through every later milestone. A single PR per language would combine too many independent review decisions.

**Amended 2026-12-24.** Rust and Go share one stack, with Go on top of Rust. They were requested together, and Go uses parts that arrived with Rust, such as the store for downloaded source archives. The other languages keep a stack each. The earlier rule would have made Go wait until the whole Rust stack had merged.

**Amended 2026-12-24, again.** Elixir and Lua share a stack with configuration files and plain text, which were requested together.

## Settles

none

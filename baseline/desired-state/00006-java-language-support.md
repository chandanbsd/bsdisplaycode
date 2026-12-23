# 00006 Java language support
date: 2026-12-22

## End state

```mermaid
flowchart LR
    Files["Files folder"] --> Project["Java workspace on iPad"]
    Git["Saved Git revision"] --> Project
    Project --> Code["Source and Javadoc"]
    Project --> Build["Maven and Gradle modules"]
    Project --> Frameworks["Spring Boot, Jakarta EE and Hibernate"]
    Build --> Sources["Matching dependency and JDK sources"]
    Code --> Reader["Offline navigation"]
    Sources --> Reader
    Frameworks --> Reader
```

*The same revision offers the same reading experience from Files and Git.*

```mermaid
flowchart TD
    Tap["Select a reference, endpoint, injection point or mapping"] --> Evidence{"What does the selected project context establish?"}
    Evidence -->|One proven target| Open["Open the destination"]
    Evidence -->|Possible targets| Candidates["Show candidates with context"]
    Candidates -->|Reader chooses| Open
    Evidence -->|Insufficient information| Stay["Keep the reading position and explain the gap"]
    Open -->|Back| Restore["Restore the original position"]
```

*Readers can distinguish a known declaration from a possible runtime binding.*

### Reading and navigation

- [ ] On iPad, readers can open Java source, build files, documentation and resources alongside other supported languages. Java has line numbers, highlighting in every theme, file outlines, workspace symbol search and Javadoc at declarations.
- [ ] Readers can follow definitions, references, callers, callees, supertypes, subtypes and interface implementations. Results show the file and enclosing declaration. Back restores the reading position.
- [ ] Navigation respects packages, imports, visibility, lexical scope, nested types, inheritance, generics, overloads and the selected module and source set. Classes, interfaces, enums, records and annotation types participate. Missing generated code, unresolved overloads and runtime dispatch follow the outcomes above.

### Projects and dependencies

- [ ] Readers can locate entry points and explore Maven modules, parent POMs, profiles and dependency management, plus Gradle projects, Groovy and Kotlin build scripts, source sets, configurations and version catalogs. Project views show relationships between modules, sources, resources and dependencies.
- [ ] Readers can trace direct and transitive dependencies using available declarations, version constraints and lock information. Dynamic build logic, missing settings and conflicting versions visibly limit resolution.
- [ ] Readers can follow references into matching local modules, JDK and library sources, declarations or documentation. Each destination identifies its kind and version status. Unavailable or unverified versions are explained and another version is never silently substituted.
- [ ] Readers can download matching dependency sources for offline use. Saved projects and downloaded sources reopen without a network connection. Missing or failed downloads leave local navigation available.

### Frameworks and conventions

- [ ] A workspace can contain multiple frameworks. Readers can follow Spring Boot controller mappings and Jakarta REST paths to handler methods, including combined class and method paths and HTTP verbs.
- [ ] Spring and Jakarta injection points expose candidate beans using available types, qualifiers and configuration. Where a profile, condition or runtime choice matters, readers can see why a binding remains uncertain.
- [ ] Readers can follow Jakarta Persistence and Hibernate entity, table, column and association mappings between available declarations and resources, including the target entity and inverse side of a relationship.
- [ ] Built-in conventions can evolve independently. Readers can import and remove declarative rules without rebuilding, including a rule linking a literal view name to a template. Conflicts show candidates, computed names without known values stay unresolved and invalid rules explain the error. Rules cannot run code, access the network or read outside the authorized project.

### Safety, performance and verification

- [ ] Analysis runs on the iPad without a build, companion machine, hosted service or source upload. Opening a project never runs project code, Maven or Gradle, wrappers, plugins, annotation processors or install hooks.
- [ ] Indexing uses bounded memory and keeps reading responsive. The index persists across launches and updates incrementally after Files edits, branch changes and pulls. Results match the displayed revision and a failed update preserves the last readable revision.
- [ ] Existing Swift and Apple project navigation, C# navigation and decompilation safeguards, package downloads, Markdown links, themes, split view, history, accessibility and Git workflows pass regression checks.
- [ ] Every new bundled dependency, grammar and framework definition has a recorded version, verified integrity and license review covering source and App Store distribution. Redistribution rights for JDK material, sources, interfaces and generated data are checked separately.
- [ ] Automated tests and running iPad app checks cover real Maven and Gradle projects, correct, ambiguous and unresolved jumps, each framework, a dependency jump, an imported rule, offline reopening and an update that moves a declaration. Record project revisions, indexing time, peak memory and reading responsiveness on a large workspace.
- [ ] Report results against this checklist, including regressions, unsupported cases, their causes and what readers see. Any reduction in coverage needs explicit review.

## Arrival decisions

### D1. Bring the full Java milestone forward

Java follows Swift in the delivery order from [00005](00005-multilanguage-project-support.md). This changes Java's position only. The other languages retain their relative order. Java keeps its own stack of independently reviewable pull requests starting from main.

Readers need to trace a request from an annotated endpoint through injected services and persistence mappings into the matching library sources. That journey depends on project and framework context.

**Not taken.** A source-only release would leave those relationships unexplained. Waiting for JavaScript and TypeScript, Rust, Python and Go would defer the requested Java work.

## Settles

none

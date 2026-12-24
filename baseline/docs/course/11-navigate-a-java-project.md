# Navigate a Java project
covers: reading Maven and Gradle builds, following Java names within the modules a file can see, connecting annotations to what they may lead to, and downloading library sources

## The flow

```mermaid
flowchart TD
    Manifests[pom.xml, build.gradle, lock files, catalogs] --> Projects[JavaProject list]
    Projects --> Visibility[JavaVisibility: what each module can see]
    Sources[.java files] --> Indexer[JavaIndexer]
    Indexer --> Index[WorkspaceIndex]
    Indexer --> Facts[Scopes, types, parameter counts, annotations]
    Facts --> Relations[JavaRelationships]
    Projects --> Sidebar[Java section of the sidebar]
    Relations --> Sidebar
    Tap[Tap a name] --> Resolver[JavaResolver]
    Index --> Resolver
    Visibility --> Resolver
    Resolver -->|One| Open[Open it]
    Resolver -->|Several| Choose[Choose Destination]
    Resolver -->|None| JDK[Oracle documentation or a reason]
    Sidebar -->|Download sources| Maven[Maven Central]
    Maven -->|Index again| Index
```

Nothing is built. The manifests say which modules and libraries a file can see, and that decides which of two equal names is meant. [Indexing](../architecture/README.md#index-a-workspace), [following a name](../architecture/README.md#follow-a-name), [library sources](../architecture/README.md#download-java-library-source)

## Walkthrough

1. `MavenPomParser` reads a `pom.xml` with Foundation's `XMLParser`, which calls a *delegate* for each element. It fills in `${properties}` of the file and versions from `dependencyManagement`. A parent counts only when it is in the workspace and its complete coordinates match one project. [POM parser](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/MavenPomParser.swift), [projects](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaProject.swift)
2. A Gradle script is a program. `GradleParser` finds only its common literal forms, such as `implementation 'org.example:lib:1.0'`, `libs.` aliases and `project(":shared")`. A version in `gradle.lockfile` wins. [Gradle parser](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/GradleParser.swift)
3. `JavaIndexer` walks the tokens and matches brackets. A name is a declaration after `class` and similar words, or when a type stands right before it. Facts that other languages do not have go into `JavaFileFacts`, keyed by the offset of the name:

   ```swift
   /// How many parameters a method declares, or how many arguments a call passes.
   var arity: [Int: Int] = [:]
   ```

   [Indexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaIndexer.swift), [facts](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaFileFacts.swift)
4. `JavaVisibility` holds what the main and test code of each module can reach: other modules, and the folders of downloaded libraries. Following them from module to module answers whether a file may see another. [Visibility](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaVisibility.swift)
5. `JavaResolver` follows Java's own order. For a type, an explicit import outranks the file's package, which outranks `java.lang`, wildcard imports and nested types. For a member, it finds the type of the receiver and climbs level by level to its supertypes:

   ```swift
   let members = candidates.filter { $0.enclosingSymbol.map(names.contains) == true }
   if !members.isEmpty { return members }
   level = level.filter { names.contains($0.qualifiedName) }.flatMap(\.conformances).flatMap(types)
   ```

   A private declaration of another file, and test code seen from main code, are never offered. [Resolver](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaResolver.swift)
6. `JavaRelationships` reads the annotations of Spring, Jakarta EE and Hibernate. `@GetMapping("/users")` in a class with `@RequestMapping("/api")` becomes `GET /api/users`. `@Autowired` lists the components that fit the type, and `@Table` and `@Column` lead to the same word in the workspace's SQL files. [Relationships](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaRelationships.swift)
7. Each dependency with an exact release has **Download sources from Maven Central**. `JavaRelease` can be made only from plain coordinates, so its initializer returns `nil` for a range or snapshot, which Swift writes `init?`. The archive's `.java` files are unpacked and the workspace is indexed again with them. [Sidebar section](../../../App/Views/Sidebar/JavaProjectSection.swift), [source store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaSourceStore.swift)
8. A library file has an absolute path in the index and a workspace file a relative one. That is enough to keep them apart, and a file of a library sees only the same library. The header shows the module and version.
9. For a JDK type, the sheet links to Oracle's documentation of the Java version that the build declares. [Documentation](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaDocumentation.swift)

## Alternatives and why this one

- Gradle could evaluate its scripts. The parser reports what it could not follow instead, because evaluating a script would mean running it, as its comment says.
- An injection could open the one component that fits. The container decides when the program runs, so possible destinations are listed as candidates, as the comment on `JavaRelationship` says.
- A version range could take the newest release. It has no release at all, so a source archive is never guessed, as the comment on `JavaRelease` says.
- Sources could download by themselves, as C# packages do. The engineer **confirmed on 2026-12-24** the reason for a button: an archive is needed only for the libraries someone wants to read, and each download indexes the workspace again.

## Pitfalls and failure modes

- Overloads are told apart by the number of parameters. Two with the same number are both offered.
- A declaration without a usable package or import path is not visible, even when its name matches. The alert suggests checking imports and dependency sources.
- Dependencies of a library are not added. Only releases that a manifest in the workspace names can be downloaded.
- Dependencies in a Maven profile are listed as **Conditional profile** and do not count for lookups.
- With no declared Java version, with several, or with one before 11, the sheet explains that the version is unverified and has no link.
- The downloaded archive is not compared with a published checksum.

## Practice

- Trace `store.get(1)` when `Store` declares `get()` and `get(int id)`. Expected answer: the second one, because the call passes one argument.
- Trace a name in `app/src/main` that is declared in a module listed with `<scope>test</scope>`. Expected answer: unresolved there, and resolved from `app/src/test`.
- Trace `version = "1.+"` in a Gradle dependency. Expected answer: `JavaRelease` is `nil`, and the sidebar shows **Exact release unavailable**.

# Read and navigate Java projects
covers: reading Java with its Maven or Gradle builds, jumping to definitions, exploring endpoints, injections and mappings, and downloading library sources

## What it is and why

Open a Java project and move through it as in an editor, without building it. The app reads the Maven and Gradle files to learn which modules and libraries belong together, and lists what Spring, Jakarta EE and Hibernate annotations connect.

## Who can use it

Anyone who opens a folder or repository with `.java` files. A connection is needed only to download library sources.

## What a person can do

```mermaid
flowchart LR
    Open[Open a Java project] --> Section[Java section in the sidebar]
    Section --> Entry[Open a main method]
    Section --> Links[Browse endpoints, injection and mappings]
    Section --> Library[Download a library's sources]
    Open --> Tap[Tap a name]
    Tap -->|One match| Definition[Read the declaration]
    Tap -->|Several| Choose[Choose Destination]
    Tap -->|JDK type| Docs[Link to Oracle's documentation]
    Library --> Tap
```

1. Open the project. The **Java** section of the sidebar lists `main` methods, the frameworks in use and each build file.
2. Expand a build to see its modules and dependencies with their versions. Tap the file's name to read it.
3. Tap a name in the code to go to its declaration. The app respects imports, packages and module dependencies, so a class of the same name in an unrelated module is not offered.
4. Expand **Endpoints, injection and mappings** to see entries such as `GET /api/users`, an injected type with its **Possible destinations**, or a table and its columns in the project's SQL files. Tap an entry to open it.
5. Tap **Download sources from Maven Central** under a dependency. When it shows **Sources saved**, names from that library open its original source, also offline. The header shows the library and version.
6. Use **Outline** and **Symbols** as in [Swift projects](swift-and-apple-reader.md). Symbol search includes downloaded libraries.

## When things go wrong

| What you see | What it means and what to do |
| --- | --- |
| **No visible Java declaration for …** | Nothing fits in this scope. Check the import, or download the library's sources. |
| **Exact release unavailable** | The version is a range, a snapshot or missing, so there is no one archive to download. |
| **Maven Central has no readable source archive …** | The library publishes no sources there. |
| **The JDK version is unverified.** | The build names no Java version, several, or one before 11, so there is no documentation link. |
| **Unsupported or invalid POM** | The `pom.xml` could not be read. The rest of the project still works. |

## Limits today

Methods with the same name and number of parameters are offered together. Gradle scripts are read for common literal forms, and plugins and computed values are not evaluated. Which component is injected is decided when the program runs, so the app lists possibilities. Sources come from Maven Central only and cannot be removed in the app. [Navigate a Java project](../course/11-navigate-a-java-project.md)

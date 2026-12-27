<img src="assets/app-store/banners/header.png" width="100%" alt="Follow the code: a line runs from a method call, through the nose ring of a bull, to the method's definition">

# BS Display Code

**A source code reader for iPad.** Open a folder from Files or clone a public Git repository, tap a name, and land on its definition, even when it lives in a library.

Eleven languages · Reads offline · No account, no tracking · Open source

[Features](#features) · [Languages](#languages) · [Build it](#build-it) · [How it works](#how-it-works) · [Documentation](baseline/docs/README.md) · [Privacy](assets/app-store/privacy-policy.md)

## Features

<table>
  <tr>
    <td width="50%"><img src="assets/app-store/ipad-13/02-definition.png" alt="Tap a name. Land on its definition. A Rust call in the left pane leads to the method in the right pane."></td>
    <td width="50%"><img src="assets/app-store/ipad-13/03-library-source.png" alt="Keep tapping. Libraries open too. The source of Rust's standard library, with its version and license."></td>
  </tr>
  <tr>
    <td><img src="assets/app-store/ipad-13/05-routes.png" alt="Type a URL. Find the code behind it. A search for a route in a Python web project."></td>
    <td><img src="assets/app-store/ipad-13/06-offline.png" alt="Clone once. Read offline. The list of saved repositories."></td>
  </tr>
  <tr>
    <td><img src="assets/app-store/ipad-13/07-markdown.png" alt="READMEs that look like documents. A formatted Markdown page."></td>
    <td><img src="assets/app-store/ipad-13/08-themes.png" alt="Light, dark or Monokai. The same file in three themes."></td>
  </tr>
</table>

- **Follow names** within a project, across projects and into libraries. When several places fit, you choose from a list.
- **Search every symbol**, or open the outline of a file and jump to any part of it.
- **Read two files side by side.** Definitions open in the second pane, so you keep your place.
- **See what a project is made of:** its programs, packages, versions and frameworks.
- **Follow strings** that frameworks give a meaning, such as a route, a template name or `Image("Logo")`. Add [rule packs](baseline/docs/features/framework-rules.md) for frameworks of your own.
- **Preview Apple resources** such as asset catalogs, string catalogs and property lists.

The app only reads. It never builds or runs the code you open.

## Languages

| Language | Source of packages | Standard library | Knows about |
| --- | --- | --- | --- |
| Swift | – | Source, and links to Apple's documentation | SwiftUI, UIKit, AppKit, Core Data, SwiftData |
| C# | NuGet | Source of .NET and ASP.NET Core | Projects that reference each other |
| Java | Maven Central | Links to the JDK's documentation | Spring, Jakarta EE, Hibernate |
| Python | PyPI | Source | Django, Flask, FastAPI, SQLAlchemy |
| Rust | crates.io | Source | Axum, Actix Web, Rocket, Tokio, Serde |
| Go | Go modules | Source | `net/http`, Gin, Echo, GORM |
| Elixir | Hex | Source | Phoenix, LiveView, Ecto |
| Lua | – | Links to the manual | Lapis, LÖVE |
| C, C++, Objective-C | – | – | Xcode projects, and UIKit and AppKit in Objective-C |

Names in YAML, TOML and Dockerfiles can be followed too. Markdown opens as a formatted page, and JSON, XML, shell scripts and many other formats open with syntax colors.

## Get the app

Version 1.0, for iPadOS 18 and later, is on its way to the App Store. Until it is there, you can build it yourself.

## Build it

You need a Mac with Apple silicon, Xcode 26 or later with an iPad simulator, the [.NET 10 SDK](https://dotnet.microsoft.com/download) and CMake.

```sh
brew install cmake
git clone https://github.com/chandanbsd/bsdisplaycode.git
cd bsdisplaycode
open BSDisplayCode.xcodeproj
```

Choose an iPad simulator and run. The first build downloads and compiles the native libraries, so it takes a few minutes. To run on your own iPad, set your team and a bundle identifier of your own under **Signing & Capabilities**.

The tests need no simulator:

```sh
swift test --package-path Packages/ReaderIntelligence
dotnet test Native/Semantics.Tests
```

## How it works

| Part | What it does | Built with |
| --- | --- | --- |
| [`App/`](App) | The iPad app | SwiftUI and UIKit |
| [`Packages/ReaderIntelligence/`](Packages/ReaderIntelligence) | Reads, indexes and resolves every language except C# | Swift, with no dependencies |
| [`Native/Semantics/`](Native/Semantics) | Resolves C# and fetches its packages | Roslyn, compiled ahead of time with .NET Native AOT |
| [`Native/Git/`](Native/Git) | Clones repositories and renders Markdown | libgit2 and cmark-gfm |

Everything runs on the iPad. The app connects only to fetch what you want to read: a repository, or the source of a library. The [architecture](baseline/docs/architecture/README.md) has the details, and the [course](baseline/docs/course/README.md) walks through the code one feature at a time.

## Limits

- Repositories have to be public and use HTTPS. For a private one, open a folder from Files.
- The app reads projects without building them, so code that only exists after a build is missing, and a name can have more than one possible definition.

## Questions and contributions

Found a wrong definition, or missing a language or framework? [Open an issue](https://github.com/chandanbsd/bsdisplaycode/issues) with a link to the code, if it is public. Before a pull request, follow the [developer guide](baseline/docs/README.md).

## License

[Apache License 2.0](LICENSE). The libraries it uses keep [their own licenses](THIRD_PARTY_NOTICES.md).

Created in [T3 Code](https://t3.codes).

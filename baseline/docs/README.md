# BSDisplayCode
covers: what Code Reader does on iPad, how to build and run it, and where to learn the reading workflows

## What this is

Code Reader, installed under the name **BS Display Code** (Apache 2.0), is a read-only iPad app for browsing C#, Swift, Objective-C, Objective-C++, C, C++, Metal, Apple project/config/resource files, JSON, XML, and Markdown. Open a folder from Files or clone a public Git repository into an offline library. Read Markdown in Rendered or Source, inspect Apple assets/strings/plists in Preview or Source, and use Split View to keep two documents visible. Follow C# names across projects and into .NET and NuGet packages (downloaded automatically when a project opens, shown as original source, decompiled code or signatures), or navigate Swift and C-family code with outlines, symbol search, symbol details, and literal framework rules. The Theme menu sets code syntax colors and the app's light or dark appearance.

```mermaid
flowchart LR
    Files[Files folder or JSON rule pack] --> CodeReader[Code Reader on iPad]
    Git[Public Git remote] -->|HTTPS| Library[On-device repository library]
    Library --> CodeReader
    NuGet[nuget.org] -->|HTTPS| Packages[On-device package cache]
    Sources[Symbol servers and source hosts] -->|HTTPS| Packages
    Packages --> CodeReader
    CodeReader --> Code[C#, Swift, C-family, Metal, config, outlines and navigation]
    CodeReader --> Resources[Apple resource and plist previews]
    CodeReader --> Rules[Declarative framework rules]
    CodeReader --> Markdown[Rendered Markdown and source]
    CodeReader --> Split[Two reading panes in one workspace]
    Choices[Saved theme, decompiling, rules and index caches] --> CodeReader
```

## Prerequisites

| Tool | Setup | Checked in this run |
| --- | --- | --- |
| Xcode on macOS | Install Xcode and the iOS SDK. Add an iPad simulator with an iOS 18 or newer runtime in Xcode. | Not run on `dd66c58`. |
| Swift 6 toolchain | Included with Xcode; used to build and test `Packages/ReaderIntelligence`. | `swift test --package-path Packages/ReaderIntelligence` passed on `dd66c58`. |
| .NET 10 SDK | Install the macOS .NET 10 SDK for the host architecture, with the .NET and ASP.NET Core targeting packs. Put `dotnet` on PATH or provide `DOTNET_BIN`. | Not run on `dd66c58`. |
| CMake | Install CMake for macOS and expose `cmake` on PATH or set `CMAKE_BIN` to its executable. | Not run on `dd66c58`. |
| Python 3 | Standard library only; runs `Scripts/check-licenses.py` and `baseline/check.py`. | Ran on `dd66c58`. |
| Git | Install Git or use the Git supplied by Xcode Command Line Tools. Configure SSH access to the repository for the clone command below. | Read from the local checkout at `dd66c58`. |

A fresh build can fetch the pinned C library archives and NuGet inputs. The app's minimum deployment target is iPadOS 18.0. [Native build script](../../Scripts/build-native.sh), [Xcode build settings](../../BuildSettings.xcconfig)

## Get it running

1. Clone the repository and enter the checkout.

   ```sh
   git clone git@github.com:chandanbsd/bsdisplaycode.git
   cd bsdisplaycode
   ```

   Not run. The documented origin was read from the existing checkout.
2. Run the `ReaderIntelligence` Swift package tests and the license inventory check.

   ```sh
   swift test --package-path Packages/ReaderIntelligence
   python3 Scripts/check-licenses.py
   python3 -m unittest Scripts/test_check_licenses.py
   ```

   Ran on `dd66c58`: 29 Swift tests in 8 suites passed in 0.053s (`BENCHMARK: indexed 500 Swift files in 0.049s`); `license check: 0 errors`; 5 license-check unit tests passed in 0.010s.
3. Check that Xcode sees the app.

   ```sh
   xcodebuild -list -project BSDisplayCode.xcodeproj
   ```

   Not run on `dd66c58`.
4. Build the app for an iPad simulator.

   ```sh
   xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode \
     -configuration Debug -destination 'generic/platform=iOS Simulator' \
     -derivedDataPath .build/xcode-simulator ARCHS="$(uname -m)" build
   ```

   Not run on `dd66c58`.
5. Start an iPad simulator in Xcode, then install and launch the app. When more than one simulator is booted, use the chosen simulator's identifier in place of `booted`.

   ```sh
   xcrun simctl list devices booted
   xcrun simctl install booted .build/xcode-simulator/Build/Products/Debug-iphonesimulator/BSDisplayCode.app
   xcrun simctl launch booted com.chandanbsd.bsdisplaycode
   ```

   Not run on `dd66c58`.
6. Choose **Open Folder** for a Files directory or **Clone Repository** for an anonymous HTTPS Git URL. Use **Outline** and **Symbols** on Swift/C-family projects, **Preview**/**Source** on supported Apple resources, **Rules** to inspect or import declarative JSON framework rule packs, **Split View** for two panes, **Theme** for colors, and **Decompiling** for C# library code. [Feature guide](features/README.md), [Swift & Apple guide](features/swift-and-apple-reader.md), [resource previews](features/resource-previews.md), [framework rules](features/framework-rules.md), [library code](features/library-code.md), [Split View guide](features/split-view.md)

## Repo map

| Folder | What it holds |
| --- | --- |
| `App/` | SwiftUI screen, native reading views, resource previews, framework rules UI, symbol details, `WorkspaceIntelligence`, pane state, reader themes, source discovery, repository storage, package download calls, decompiling choice, app icon and privacy manifest. |
| `BSDisplayCode.xcodeproj/` | App target, local `ReaderIntelligence` package reference, and shared Xcode scheme. |
| `Native/Git/` | C bridge for libgit2, registry-aligned Git export, and Markdown rendering. |
| `Native/Semantics/` | C# Native AOT framework for C# highlighting, definition lookup, package downloads and library code. |
| `Packages/` | Local Swift 6 package `ReaderIntelligence` (language registry, Swift/C-family/config providers, Apple project/resource parsers, workspace index, framework rule engine, tests, and benchmark). |
| `Scripts/` | Native build phase script, resource/license bundling, and `check-licenses.py` (with unit tests). |
| `baseline/` | Baseline instructions, design system, validation and these docs. |
| `.github/workflows/` | Baseline checks in GitHub Actions. |
| `assets/` | Image used by the root README, and the app icon sources in `assets/logo/`. |

Read the [architecture](architecture/README.md) for component boundaries, the [course](course/README.md) for walkthroughs, the [deployment guide](deploy/README.md) for build details, and the [file map](reference/file-map.md) or [glossary](reference/glossary.md) for quick lookup.

## Configuration

| Name | Purpose | Default | Where set | Secret |
| --- | --- | --- | --- | --- |
| `CMAKE_BIN` | CMake executable | `cmake` | Build environment | No |
| `DOTNET_BIN` | .NET CLI executable | `dotnet` | Build environment | No |
| `IPHONEOS_DEPLOYMENT_TARGET` | Minimum iPadOS version | `18.0` | `BuildSettings.xcconfig` | No |
| `PRODUCT_BUNDLE_IDENTIFIER` | Identifier for build and launch | `com.chandanbsd.bsdisplaycode` | `BuildSettings.xcconfig` | No |
| `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` | Bundle version | `0.0.1`, `10` | `BuildSettings.xcconfig` | No |
| `readerTheme` | Theme choice | `system` | **Theme** menu, kept in user defaults | No |
| `decompileExternalCode` | App-wide decompiling switch | On | **Decompiling** menu, kept in user defaults | No |
| `decompilingAnswers` | Waiver answer for each repository or folder | None | Waiver alert or **Decompiling** menu | No |

See the [build settings](../../BuildSettings.xcconfig) and [deployment configuration](deploy/README.md#configuration-and-secrets) for the full packaging inputs.

## Troubleshooting

| Symptom | Check | Fix |
| --- | --- | --- |
| Xcode cannot locate CMake or .NET | Inspect PATH and the executable overrides. | Install the required tool or set the appropriate override before running Xcode. |
| The simulator launch cannot find the app | Check the booted device and the install command's product path. | Boot an iPad simulator and install the Debug simulator build before launching. |
| No Source Files | Check the folder for visible supported source, project, config, resource, or Markdown files. | Open a folder that contains supported project files. |
| The clone URL is rejected | Check anonymous HTTPS access and URL components. | Use the repository's public HTTPS clone URL without credentials, query or fragment. |
| The build says reference assemblies are needed | Check for the .NET 10 and ASP.NET Core 10 targeting packs. | Install the .NET 10 SDK and rebuild. |
| **N downloads failed** appears | Tap it and read the reasons. | Connect to the network and tap **Try Again**. Private packages are not supported. |
| **Rule Pack Error** appears on import | Check schema version (`1`), unique IDs, `callName`, and relative patterns. | Remove `..`, backslashes, leading `/`, or `://` URLs and re-import. |
| `check-licenses.py` reports a mismatch | Compare `THIRD_PARTY_INVENTORY.json` with `Scripts/build-native.sh` and `ReaderSemantics.csproj`. | Update the reviewed version and integrity checksum in `THIRD_PARTY_INVENTORY.json`. |

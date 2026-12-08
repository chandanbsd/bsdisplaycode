# BSDisplayCode
covers: what Code Reader does on iPad, how to build and run it, and where to learn the reading workflows

## What this is

Code Reader, installed under the name **BS Display Code**, is a read-only iPad app for browsing C# and Markdown. Open a folder from Files or clone a public Git repository into an offline library. Read Markdown in Rendered or Source, follow C# names to available declarations, and use Split View to keep two documents visible. The Theme menu sets the C# colors and the app's light or dark appearance.

```mermaid
flowchart LR
    Files[Files folder] --> CodeReader[Code Reader on iPad]
    Git[Public Git remote] -->|HTTPS| Library[On-device repository library]
    Library --> CodeReader
    CodeReader --> Csharp[C# source and definition navigation]
    CodeReader --> Markdown[Rendered Markdown and source]
    CodeReader --> Split[Two reading panes in one workspace]
    Theme[Saved theme choice] --> CodeReader
```

## Prerequisites

| Tool | Setup | Checked in this run |
| --- | --- | --- |
| Xcode on macOS | Install Xcode and the iOS SDK. Add an iPad simulator with an iOS 18 or newer runtime in Xcode. | Xcode 27.2 (27B52), with booted iOS 27.2 iPad simulators. |
| .NET 10 SDK | Install the macOS .NET 10 SDK for the host architecture. Put `dotnet` on PATH or provide `DOTNET_BIN`. The build script also checks standard Homebrew and user .NET installation paths. | `dotnet --version` reported SDK 11.0.100. The project targets `net10.0`. |
| CMake | Install CMake for macOS and expose `cmake` on PATH or set `CMAKE_BIN` to its executable. | CMake 4.5.1. The build script also searches the standard Homebrew paths. |
| Git | Install Git or use the Git supplied by Xcode Command Line Tools. Configure SSH access to the repository for the clone command below. | The documentation run read the origin from a local checkout of `222aee7`. |

A fresh build can fetch the pinned C library archives and NuGet inputs. The app's minimum deployment target is iPadOS 18.0. [Native build script](../../Scripts/build-native.sh), [Xcode build settings](../../BuildSettings.xcconfig)

## Get it running

1. Clone the repository and enter the checkout. Use a revision that contains `BSDisplayCode.xcodeproj`.

   ```sh
   git clone git@github.com:chandanbsd/bsdisplaycode.git
   cd bsdisplaycode
   ```

   Not run. The documented origin was read from the existing checkout.
2. Check that Xcode sees the app.

   ```sh
   xcodebuild -list -project BSDisplayCode.xcodeproj
   ```

   Ran on `222aee7`. Xcode listed the shared `BSDisplayCode` scheme and the Debug and Release configurations.
3. Build the app for an iPad simulator.

   ```sh
   xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode \
     -configuration Debug -destination 'generic/platform=iOS Simulator' \
     -derivedDataPath .build/xcode-simulator ARCHS="$(uname -m)" build
   ```

   The build succeeded in the previous documentation run on `a6fe710`. Build on `222aee7` was not run for this documentation update.
4. Start an iPad simulator in Xcode, then install and launch the app. When more than one simulator is booted, use the chosen simulator's identifier in place of `booted`.

   ```sh
   xcrun simctl list devices booted
   xcrun simctl install booted .build/xcode-simulator/Build/Products/Debug-iphonesimulator/BSDisplayCode.app
   xcrun simctl launch booted com.chandanbsd.bsdisplaycode
   ```

   The list command ran during this documentation update on `222aee7` and found three booted iPad simulators. Install and launch were not run.
5. Choose **Open Folder** for a Files directory containing C# or Markdown, or **Clone Repository** for an anonymous HTTPS Git URL. With a file open, tap **Split View** in the reading toolbar and select a file or follow a local link to fill the second pane. Use **Theme** to change colors. [Feature guide](features/README.md), [Split View guide](features/split-view.md)

## Repo map

| Folder | What it holds |
| --- | --- |
| `App/` | SwiftUI screen, native reading views, pane state, reader themes, source discovery, repository storage, app icon and privacy manifest. |
| `BSDisplayCode.xcodeproj/` | App target and shared Xcode scheme. |
| `Native/Git/` | C bridge for libgit2 and Markdown rendering. |
| `Native/Semantics/` | C# Native AOT framework for Roslyn highlighting and definition lookup. |
| `Scripts/` | Build phase for native libraries and app bundle resources. |
| `baseline/` | Baseline instructions, design system, validation and these docs. |
| `.github/workflows/` | Baseline checks in GitHub Actions. |
| `assets/` | Image used by the root README. |

Read the [architecture](architecture/README.md) for component boundaries, the [course](course/README.md) for walkthroughs, the [deployment guide](deploy/README.md) for build details, and the [file map](reference/file-map.md) or [glossary](reference/glossary.md) for quick lookup.

## Configuration

| Name | Purpose | Default | Where set | Secret |
| --- | --- | --- | --- | --- |
| `CMAKE_BIN` | CMake executable | `cmake` | Build environment | No |
| `DOTNET_BIN` | .NET CLI executable | `dotnet` | Build environment | No |
| `IPHONEOS_DEPLOYMENT_TARGET` | Minimum iPadOS version | `18.0` | `BuildSettings.xcconfig` | No |
| `PRODUCT_BUNDLE_IDENTIFIER` | Identifier for build and launch | `com.chandanbsd.bsdisplaycode` | `BuildSettings.xcconfig` | No |
| `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` | Bundle version | `0.0.1`, `1` | `BuildSettings.xcconfig` | No |

See the [build settings](../../BuildSettings.xcconfig) and [deployment configuration](deploy/README.md#configuration-and-secrets) for the full packaging inputs.

## Troubleshooting

| Symptom | Check | Fix |
| --- | --- | --- |
| Xcode cannot locate CMake or .NET | Inspect PATH and the executable overrides. | Install the required tool or set the appropriate override before running Xcode. |
| The simulator launch cannot find the app | Check the booted device and the install command's product path. | Boot an iPad simulator and install the Debug simulator build before launching. |
| No Source Files | Check the folder for visible `.cs`, `.md` or `.markdown` files. | Open a folder that contains supported source. |
| The clone URL is rejected | Check anonymous HTTPS access and URL components. | Use the repository's public HTTPS clone URL without credentials, query or fragment. |

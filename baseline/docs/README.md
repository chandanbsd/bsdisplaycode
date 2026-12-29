# BSDisplayCode
covers: the whole repository, what Code Reader does on iPad, how to build and run it, and where things are

## What this is

Code Reader, installed as **BS Display Code**, is an iPad app for reading source code. Open a folder from Files or clone a public Git repository and keep it offline. Tap a name to go to its definition in C#, Swift, Objective-C, C, C++, Java, Python, Rust, Go, Elixir or Lua, often also when it lives in a library. Read Markdown as a formatted page, preview Apple resources, and keep two files side by side. If you turn it on, a language model of your choice answers questions about the code. The app only reads. It never builds or runs what it opens. It is licensed under Apache 2.0.

```mermaid
flowchart LR
    Files[Files folder] --> App[Code Reader on iPad]
    Git[Public Git repository] -->|HTTPS| App
    Libraries[nuget.org, symbol servers, Maven Central, PyPI, crates.io, Hex, Rust and Go servers, GitHub] -->|Library source and packages| App
    App <-->|Your questions with the code they are about| Model[Language model: on the iPad, at a provider or on your own server]
    App --> Code[Code with definitions, outlines and search]
    App --> Docs[Markdown and resource previews]
    App --> Storage[(Repositories, downloads, indexes and conversations on the iPad)]
```

## Prerequisites

The app builds on a Mac. Checked on macOS 27.2.1 with an arm64 processor.

| Tool | Needed for | How to install | Checked with |
| --- | --- | --- | --- |
| Xcode with an iOS SDK and an iPad simulator for iPadOS 18 or newer | The app, Swift tests | App Store | 27.2 |
| .NET 10 SDK | The C# library and its tests | [dotnet.microsoft.com](https://dotnet.microsoft.com/download) | 10.0.403, with 11.0.100 also installed |
| CMake | libgit2 and cmark-gfm | `brew install cmake` | 4.5.1 |
| Python 3 | License and documentation checks | Comes with Xcode's command line tools | 3.9.6 |
| Git | Getting the code | Comes with Xcode's command line tools | 2.54.0 |

The first build needs a network for the C sources and NuGet packages.

## Get it running

1. Clone the repository.

   ```sh
   git clone git@github.com:chandanbsd/bsdisplaycode.git
   cd bsdisplaycode
   ```

   Not run. The address comes from `git remote get-url origin`.
2. Run the tests. They need no simulator.

   ```sh
   swift test --package-path Packages/ReaderIntelligence
   dotnet test Native/Semantics.Tests
   ```

   The Swift tests ran on `c87ea03`: 351 tests in 47 suites and 64 tests in 15 suites passed. The .NET tests ran on `ac23eb0`: 44 tests passed.
3. Build the app for a simulator.

   ```sh
   xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode -configuration Debug \
     -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/xcode \
     CODE_SIGNING_ALLOWED=NO build
   ```

   Ran on `ac23eb0`: `BUILD SUCCEEDED`, with C libraries from an earlier build. On `6afd0ac` it also succeeded without earlier builds.
4. Start an iPad simulator, then install and open the app.

   ```sh
   xcrun simctl install booted .build/xcode/Build/Products/Debug-iphonesimulator/BSDisplayCode.app
   xcrun simctl launch booted com.chandanbsd.bsdisplaycode
   ```

   Not run. You can also open `BSDisplayCode.xcodeproj` in Xcode and choose **Run**.
5. Tap **Open Folder** or **Clone Repository**. To ask a model about code, turn on **AI Features** in **Settings** first. The [feature pages](features/README.md) show what to try next.

Before a pull request, also run `python3 Scripts/check-licenses.py` (ran on `c87ea03`: `0 errors`), and `python3 baseline/check.py` if you changed `baseline/`.

## Repo map

```text
App/                          The iPad app
  Model/                      Windows, open workspaces, chats, panes and files
  Services/                   Git library, C# analysis, page reading, model settings, storage
  Views/                      Screen, sidebar, reading panes, chat, settings and sheets
Packages/ReaderIntelligence/  Swift package with two libraries
  Sources/ReaderIntelligence/ Every language except C#
  Sources/ReaderAssistant/    Asking language models about code
Native/
  ReaderBridge.h              The C functions Swift calls
  Git/                        C bridge to libgit2 and cmark-gfm
  Semantics/                  C# library built on Roslyn
  Semantics.Tests/            Its tests
Scripts/                      Native build phase and license check
assets/                       Icon sources, App Store pictures and privacy policy
baseline/                     Decisions, design system and these documents
.github/workflows/            Tests, app build and documentation check
BSDisplayCode.xcodeproj/      App target and scheme
BuildSettings.xcconfig        Build settings and version
```

| To learn | Read |
| --- | --- |
| How the parts fit together | [Architecture](architecture/README.md) |
| How each feature works in the code | [Course](course/README.md) |
| What a person can do | [Features](features/README.md) |
| How it is built, checked and installed | [Deployment](deploy/README.md) |
| What a folder or a word means | [File map](reference/file-map.md), [glossary](reference/glossary.md) |

## Configuration

| Name | Purpose | Default | Where set | Secret |
| --- | --- | --- | --- | --- |
| `CMAKE_BIN`, `DOTNET_BIN` | Tools the build phase runs | `cmake`, `dotnet` on the PATH | Build environment | No |
| `CURRENT_PROJECT_VERSION`, `MARKETING_VERSION` | App version | `10`, `0.0.1` | [`BuildSettings.xcconfig`](../../BuildSettings.xcconfig) | No |
| `IPHONEOS_DEPLOYMENT_TARGET` | Oldest iPadOS | `18.0` | `BuildSettings.xcconfig` | No |
| `PYTHON_LIVE_TESTS` | `1` runs Python tests against the real PyPI and GitHub | Skipped | Test environment | No |
| `PYTHON_REAL_PROJECTS`, `JAVA_READER_FIXTURE` | Folders of real projects to index in tests | Skipped | Test environment | No |
| `LIVE_TESTS`, `LIVE_SAVED` | `1` runs Rust and Go tests against the real servers, and a folder with saved `RustSources` and `GoSources` to read without a network | Skipped | Test environment | No |
| `REAL_PROJECTS`, `REAL_ONLY`, `REAL_TRUTH`, `REAL_MISSING` | Folder of Rust and Go checkouts to index in tests, which of them, a folder with a compiler's answers to compare with, and whether to list what was not found | Skipped | Test environment | No |
| `READER_LIVE_MODELS` | Models of a local Ollama to ask in tests, separated by commas | Skipped | Test environment | No |
| **Theme** | Code colors and appearance | System | In the app | No |
| **Decompiling** | Whether libraries may be decompiled | On, asks once for each project | In the app | No |
| **AI Features**, **Use AI in …**, **Conversation History** | Whether models may be asked, for each project too, and whether conversations are saved | Off, on, on | **Settings** in the app | No |
| Provider | Address, API format, models and context size of who answers | None | **Settings** in the app | No |
| **API Key** | Your account at a provider | None | **Settings** in the app, kept in the Keychain | Yes |

The [deployment guide](deploy/README.md#configuration-and-secrets) lists every build setting.

## Troubleshooting

| Symptom | Check | Fix |
| --- | --- | --- |
| `cmake is required` or `dotnet is required` | Whether Xcode's PATH has the tool | Install it, or set `CMAKE_BIN` or `DOTNET_BIN`. |
| `The .NET 10 reference assemblies in … are needed` | `dotnet --list-sdks` | Install a .NET 10 SDK, even if a newer one is there. |
| The first build cannot download sources | The network, and access to github.com and nuget.org | Connect and build again. |
| `simctl` finds no app | The path from step 3, and whether a simulator is booted | Build first, and start an iPad simulator. |
| **No Files to Read** in the app | Whether the folder has text files | Open the project's own folder. |
| **Enter a public HTTPS Git clone URL.** | User name, query or `git@` in the address | Use the plain HTTPS clone address. |
| There is no **Chat** or **Ask** button | **AI Features** in **Settings**, and the switch for the open project | Turn both on. |
| A model server on your computer cannot be reached | Whether the address says `localhost` | On an iPad, enter the computer's address and let the server accept connections from the network. |
| **N downloads failed** | Tap it to see the reasons | Connect and tap **Try Again**. Private packages are not supported. |

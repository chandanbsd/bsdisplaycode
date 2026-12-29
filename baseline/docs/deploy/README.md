# Deployment
covers: how the iPad app is built, checked in CI, configured, installed, archived and rolled back, and what its bundle holds

## Topology

```mermaid
flowchart LR
    Repo[Git checkout] --> Mac[Mac with Xcode]
    Repo --> CI[GitHub Actions]
    Archives[C source archives on GitHub] -->|HTTPS, first build| Mac
    NuGet[nuget.org] -->|.NET restore| Mac
    Mac -->|Simulator build| Sim[iPad simulator]
    Mac -->|Signed build or archive| Device[iPad]
    Sim --> Data[(App container)]
    Device --> Data
    Online[Git remotes, nuget.org, symbol servers, Maven Central, PyPI, crates.io, static.rust-lang.org, Go and Hex servers, raw.githubusercontent.com] -->|HTTPS at run time| Sim
    Online -->|HTTPS at run time| Device
    Models[Model provider or own server, if the reader adds one] <-->|HTTPS, or HTTP on the local network| Sim
    Models <-->|HTTPS, or HTTP on the local network| Device
```

The Go servers are `proxy.golang.org`, `sum.golang.org` and `dl.google.com`, and the Hex servers `repo.hex.pm`, `builds.hex.pm` and `hex.pm`. The product is one application bundle, shown on the iPad as **BS Display Code**. There is no backend, and the repository uploads nothing.

| In the bundle | Comes from |
| --- | --- |
| App with `ReaderIntelligence`, `ReaderAssistant`, libgit2 and cmark-gfm linked in | Xcode, `Packages/`, `Scripts/build-native.sh` |
| `Frameworks/ReaderSemantics.framework` | `Native/Semantics`, published with Native AOT |
| `DotNetReference/` and `DotNetReference/AspNetCore/` | The newest .NET 10 reference assemblies on the build Mac |
| `LICENSE.txt`, `NOTICE.txt`, `THIRD_PARTY_NOTICES.md` | The repository |
| `libgit2-license.txt`, `cmark-gfm-license.txt` | The C source archives |
| App icon and privacy manifest | `App/` |

The license files of the NuGet packages inside the framework are not copied. What the app stores at run time is listed under [architecture data](../architecture/README.md#data).

## Environments

| Environment | Purpose | How it is created |
| --- | --- | --- |
| Package tests | Check languages, index, rules, library stores and asking a model, with fakes for the network and the model, without Xcode's app build | `swift test`, on macOS 15 or newer |
| C# tests | Check the analysis library without an iPad | `dotnet test`, on macOS or Linux |
| iPad simulator | Run and debug the app | Debug build with the simulator SDK, arm64 |
| iPad | Use the app | Signed build with the device SDK, arm64, iPadOS 18 or newer |
| Archive | Release build with debugging symbols | **Product > Archive** in Xcode |
| GitHub Actions | Check every pull request and every push to `main` | Two workflows, described in [Pipeline](#pipeline) |

## Configuration and secrets

There are no secrets in the repository or the bundle. Signing certificates and profiles belong to the local Xcode. API keys of model providers are entered in the app by each reader and kept in the Keychain of that iPad.

| Setting | Purpose | Default | Where set | Secret |
| --- | --- | --- | --- | --- |
| `PRODUCT_NAME`, `PRODUCT_BUNDLE_IDENTIFIER` | Bundle name and identity | `BSDisplayCode`, `com.chandanbsd.bsdisplaycode` | [`BuildSettings.xcconfig`](../../../BuildSettings.xcconfig) | No |
| `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` | Version of the app and the framework | `0.0.1`, `10` | `BuildSettings.xcconfig` | No |
| `IPHONEOS_DEPLOYMENT_TARGET`, `TARGETED_DEVICE_FAMILY` | Oldest system, iPad only | `18.0`, `2` | `BuildSettings.xcconfig` | No |
| `SUPPORTED_PLATFORMS`, `ARCHS`, `SUPPORTS_MACCATALYST` | Devices and simulators, one architecture | `iphoneos iphonesimulator`, `arm64`, `NO` | `BuildSettings.xcconfig` | No |
| `SWIFT_VERSION` | Swift 6 language mode, which checks concurrency at compile time | `6.0` | `BuildSettings.xcconfig` | No |
| `SWIFT_OPTIMIZATION_LEVEL` | Optimization | `-Onone` in Debug, `-O` in Release | Xcode project | No |
| `INFOPLIST_FILE`, `GENERATE_INFOPLIST_FILE`, `INFOPLIST_KEY_…` | App metadata and display name | `AppInfo.plist`, plus generated keys | `BuildSettings.xcconfig` | No |
| `UIFileSharingEnabled`, `UISupportedInterfaceOrientations~ipad` | File sharing, all four orientations | On | [`AppInfo.plist`](../../../AppInfo.plist) | No |
| `NSAppTransportSecurity` with `NSAllowsLocalNetworking` | Lets the app reach a model server on the local network without HTTPS. Other plain HTTP stays blocked. | On | `AppInfo.plist` | No |
| `NSLocalNetworkUsageDescription` | What iPadOS says when it asks for access to the local network | Text about a language model in the reader's network | `AppInfo.plist` | No |
| `ASSETCATALOG_COMPILER_APPICON_NAME` | App icon | `AppIcon` | `BuildSettings.xcconfig` | No |
| `ENABLE_USER_SCRIPT_SANDBOXING` | Off, so the build phase can reach the network and `.build/` | `NO` | `BuildSettings.xcconfig` | No |
| `SWIFT_OBJC_BRIDGING_HEADER` | C declarations for Swift | `Native/ReaderBridge.h` | `BuildSettings.xcconfig` | No |
| `READER_NATIVE` | Where the native libraries are | `.build/native/<platform>-arm64` | `BuildSettings.xcconfig` | No |
| `HEADER_SEARCH_PATHS`, `LIBRARY_SEARCH_PATHS`, `FRAMEWORK_SEARCH_PATHS`, `OTHER_LDFLAGS`, `LD_RUNPATH_SEARCH_PATHS` | Find and link them | Folders under `READER_NATIVE` | `BuildSettings.xcconfig` | No |
| `CMAKE_BIN`, `DOTNET_BIN` | Tools the build phase runs | `cmake`, `dotnet` on the PATH | Build environment | No |
| `PLATFORM_NAME` | Device or simulator libraries | From Xcode, else `iphonesimulator` | Xcode | No |
| `EXPANDED_CODE_SIGN_IDENTITY` | Signs the embedded framework | From Xcode, else ad hoc | Xcode | No |
| `ACTION`, `DWARF_DSYM_FOLDER_PATH` | Add the framework's symbols to an archive | From Xcode | Xcode | No |
| `git_version`, `markdown_version` and their SHA-256 | Pin the C libraries | libgit2 `1.9.7`, cmark-gfm `0.29.0.gfm.14` | [`Scripts/build-native.sh`](../../../Scripts/build-native.sh) | No |
| NuGet packages | Pin the C# libraries | Roslyn `5.3.0`, `ICSharpCode.Decompiler` `11.2.0.10050`, `NuGet.Frameworks` and `NuGet.Versioning` `7.0.1` | [`ReaderSemantics.csproj`](../../../Native/Semantics/ReaderSemantics.csproj) | No |
| CPython and typeshed commits | Pin the Python source the app downloads | One release for each series from 3.8 to 3.15 | [`PythonSourcePins.swift`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonSourcePins.swift) | No |
| Swift release tag | Pins the Swift source the app downloads | `swift-6.2-RELEASE` | [`SwiftSourceCatalog.swift`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftSourceCatalog.swift) | No |
| Third-party inventory | Version, license and review of each component | None | [`THIRD_PARTY_INVENTORY.json`](../../../THIRD_PARTY_INVENTORY.json) | No |

Preferences inside the app are listed under [architecture data](../architecture/README.md#data).

## Pipeline

### Checks on GitHub

```mermaid
flowchart LR
    Change[Pull request, or push to main] --> Reader[Reader workflow]
    Change --> Baseline[Baseline workflow]
    Reader --> Intelligence[Language intelligence: license check, Swift tests]
    Reader --> Semantics[C# analysis: dotnet test]
    Reader --> App[iPad app: unsigned simulator build]
    Baseline --> Docs[baseline/check.py with Mermaid]
```

| Workflow and job | Runner | Time limit |
| --- | --- | --- |
| [Reader](../../../.github/workflows/reader-intelligence.yml), Language intelligence | macOS | 15 min |
| Reader, C# analysis | Ubuntu, .NET 10 | 15 min |
| Reader, iPad app | macOS, .NET 10, CMake | 45 min |
| [Baseline check](../../../.github/workflows/baseline.yml) | Ubuntu, Python 3.12, Node 22 | Default |

A newer push to a pull request cancels the older Reader run. The app job caches the C libraries under a key made from `Scripts/build-native.sh`, so they are built again only when the script changes. The jobs do not wait for each other, and nothing they build is kept or released.

### The app build

```mermaid
flowchart TD
    Phase[Build phase: Scripts/build-native.sh] --> C{C libraries built already?}
    C -->|No| Cmake[Download, verify SHA-256, build with CMake]
    C -->|Yes| Dotnet
    Cmake --> Dotnet[Publish ReaderSemantics with Native AOT]
    Dotnet --> Embed[Embed and sign the framework]
    Embed --> Copy[Copy reference assemblies and licenses]
    Copy --> Compile[Compile Swift and C, link the app]
    Dotnet -->|Archive only| Symbols[Framework symbols into the archive]
```

The phase runs on every build, before compiling. The version is the one in `BuildSettings.xcconfig`. It is raised by hand, and no tag or workflow changes it. [Build script](../../../Scripts/build-native.sh), [Xcode project](../../../BSDisplayCode.xcodeproj/project.pbxproj)

## Deploying and rolling back

Each step names the commit it ran on. The runs on `ac23eb0` used macOS 27.2.1, Xcode 27.2, .NET SDK 10.0.403 and 11.0.100, and CMake 4.5.1.

1. Check licenses and run both test suites.

   ```sh
   python3 Scripts/check-licenses.py
   python3 -m unittest Scripts/test_check_licenses.py
   swift test --package-path Packages/ReaderIntelligence
   dotnet test Native/Semantics.Tests
   ```

   The license check ran on `c87ea03`: 0 errors. So did the Swift tests: 351 tests in 47 suites and 64 tests in 15 suites passed. The other two ran on `ac23eb0`: 13 tests OK; 44 tests passed. Suites that need real servers, checkouts or models were skipped.
2. Build for a simulator, as CI does.

   ```sh
   xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode -configuration Debug \
     -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/xcode \
     CODE_SIGNING_ALLOWED=NO build
   ```

   Ran on `ac23eb0`: `BUILD SUCCEEDED`, with C libraries from an earlier build. On `6afd0ac` it also succeeded without earlier builds.
3. Build for a device without signing, to check compiling and packaging.

   ```sh
   xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode -configuration Release \
     -destination 'generic/platform=iOS' -derivedDataPath .build/xcode-device \
     CODE_SIGNING_ALLOWED=NO build
   ```

   Ran on `ac23eb0`: `BUILD SUCCEEDED`.
4. Install on an iPad: open the project in Xcode, choose a signing team and the connected iPad, then **Run**. Not run.
5. Raise `CURRENT_PROJECT_VERSION` in `BuildSettings.xcconfig` before a build that is uploaded, then choose **Product > Archive**. The repository has no export or upload step. Not run.

**Rolling back.** Check out the earlier commit, build it and install it the same way. Not run. Earlier builds may not read newer files:

- An index from another version is ignored and rebuilt.
- Builds up to 10 kept indexes in `Application Support/Indexes`. This version deletes that folder, and an older build makes it again.
- A framework rule pack of schema version 2 is not understood by builds that know only version 1, one of version 3 by builds that cannot read Rust and Go, nor one of version 4 by builds that cannot read Elixir and Lua.
- Library sources in `Application Support/RustSources`, `GoSources` and `ElixirSources` stay on the iPad unused, because older builds do not know these folders.
- Conversations with models and API keys stay on the iPad too. A build without AI features can neither show nor delete them, and removing a repository in it leaves its conversations behind.

**Updating an installed app.** Indexes are made again by themselves. When the new version exports other files, a saved repository is exported again from its clone on the iPad, without a network, the next time it is opened. [How](../course/02-read-a-saved-repository.md#walkthrough)

Removing the app deletes its repositories, downloads, rules and conversations. They are not in device backups, so this cannot be undone. API keys can outlive the app in the Keychain. The next installation deletes them when it starts without a saved provider.

## Troubleshooting

| Symptom | Check | Fix |
| --- | --- | --- |
| `cmake is required` or `dotnet is required` in the build log | Whether the tool is on the PATH that Xcode uses | Install it, or set `CMAKE_BIN` or `DOTNET_BIN`. |
| `Unsupported iPadOS build destination` | The chosen destination | Pick an iPad or an iPad simulator. |
| The build stops after downloading a C archive | Whether the file in `.build/native/sources/` is complete | Delete that archive and build again. |
| `The .NET 10 reference assemblies in … are needed` | `dotnet --list-sdks` for a 10.0 SDK | Install the .NET 10 SDK. |
| Old C libraries after changing a version in the script | `.build/native/<platform>-arm64/lib` | Delete that folder. Locally the script builds them only when they are missing. |
| The app does not install on an iPad | Signing team and provisioning | Use a development team and a signed build. |
| `check-licenses.py` reports a mismatch or a missing file | The inventory against `build-native.sh`, `ReaderSemantics.csproj` and `PythonSourcePins.swift` | Review the new version, then update the inventory. |

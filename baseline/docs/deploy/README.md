# Deployment
covers: local iPad app builds and archives, what the bundle holds, the documentation CI check, and installation and rollback boundaries

## Topology

```mermaid
flowchart LR
    Repo[Git checkout] --> Mac[macOS with Xcode]
    Archives[C library source archives] -->|HTTPS on uncached build| Mac
    NuGet[NuGet packages and .NET runtime packs] -->|.NET restore| Mac
    Mac -->|Simulator build| Sim[iPad simulator]
    Mac -->|Device SDK build or archive| Bundle[BSDisplayCode.app]
    Sim --> Data[(App sandbox)]
    Mac -.->|Locally signed installation| Device[iPad]
    Remote[Public Git remote] <-->|Anonymous HTTPS at runtime| Sim
    Remote <-->|Anonymous HTTPS at runtime| Device
    Online[nuget.org, symbol servers and source hosts] -->|HTTPS at runtime| Sim
    Online -->|HTTPS at runtime| Device
```

The Xcode project packages the runtime in one application bundle, shown on the iPad as **BS Display Code**. The app links the local Swift package `Packages/ReaderIntelligence`, statically links libgit2 and cmark-gfm, and embeds `ReaderSemantics.framework`. The bundle resources hold the .NET 10 and ASP.NET Core 10 reference assemblies, the app icon, the privacy manifest, the project license and notices (`LICENSE.txt`, `NOTICE.txt`, `THIRD_PARTY_NOTICES.md`), and the upstream license texts of libgit2 and cmark-gfm (`libgit2-license.txt`, `cmark-gfm-license.txt`). The build script does not copy individual upstream license files for each NuGet package compiled into the framework. Saved repositories, non-C# workspace indexes, user-imported rule packs, and downloaded packages sit in the app container, and there is no backend. [Xcode build settings](../../../BuildSettings.xcconfig), [native build script](../../../Scripts/build-native.sh), [privacy manifest](../../../App/PrivacyInfo.xcprivacy), [third-party notices](../../../THIRD_PARTY_NOTICES.md)

## Environments

| Environment | Purpose | Configuration |
| --- | --- | --- |
| Local iPad simulator | Run and debug the app using Xcode's iOS Simulator SDK. | Shared scheme uses Debug for launch. The build script supports `iossimulator-arm64` and `iossimulator-x64`. |
| Local device SDK build | Produce an arm64 build for iPadOS. | Build using the `iphoneos` SDK. The native framework uses `ios-arm64`. Installation to an iPad requires a signed build. |
| Archive | Produce a Release archive from Xcode. | The shared scheme archives with Release. The build script adds the framework's dSYM to the archive. |
| Local Swift package tests | Verify `ReaderIntelligence` lexers, indexers, parsers, rule engine, and 500-file benchmark without Xcode. | Swift 6 package targeting `.iOS(.v18)` and `.macOS(.v15)`, zero external dependencies. |
| Local license check | Verify Apache 2.0 `LICENSE`, `NOTICE`, `THIRD_PARTY_NOTICES.md`, and `THIRD_PARTY_INVENTORY.json` against build manifests. | Python 3 standard library (`Scripts/check-licenses.py` and `Scripts/test_check_licenses.py`). |
| GitHub Actions | Validate the baseline, including Mermaid rendering. | Ubuntu with Python 3.12 and Node 22, on pull requests and pushes to `main` or `master`. |

The tracked workflow runs baseline checks only. `ReaderIntelligence` tests and license checks are run locally. The repository has no configured app upload, distribution channel or backend environment. [Xcode scheme](../../../BSDisplayCode.xcodeproj/xcshareddata/xcschemes/BSDisplayCode.xcscheme), [ReaderIntelligence manifest](../../../Packages/ReaderIntelligence/Package.swift), [license check script](../../../Scripts/check-licenses.py), [native build script](../../../Scripts/build-native.sh), [baseline workflow](../../../.github/workflows/baseline.yml)

## Configuration and secrets

| Setting | Purpose | Default | Where set | Secret |
| --- | --- | --- | --- | --- |
| `PRODUCT_NAME`, `PRODUCT_BUNDLE_IDENTIFIER` | Bundle filename and identity | `BSDisplayCode`, `com.chandanbsd.bsdisplaycode` | `BuildSettings.xcconfig` | No |
| `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` | App and embedded framework versions | `0.0.1`, `10` | `BuildSettings.xcconfig` | No |
| `INFOPLIST_FILE`, `GENERATE_INFOPLIST_FILE`, `INFOPLIST_KEY_…` | Bundle info, display name, opening documents in place, and generated scene and launch entries | `AppInfo.plist`; display name `BS Display Code`; generation and the listed entries are enabled | `BuildSettings.xcconfig` | No |
| `ASSETCATALOG_COMPILER_APPICON_NAME` | App icon set in the asset catalog | `AppIcon` | `BuildSettings.xcconfig` | No |
| `UIFileSharingEnabled`, `UISupportedInterfaceOrientations~ipad` | Files sharing and supported iPad orientations | Enabled; both portrait and both landscape orientations | `AppInfo.plist` | No |
| `IPHONEOS_DEPLOYMENT_TARGET`, `TARGETED_DEVICE_FAMILY` | Minimum system and device family | `18.0`, `2` for iPad | `BuildSettings.xcconfig` | No |
| `SUPPORTED_PLATFORMS`, `SUPPORTS_MACCATALYST`, `ONLY_ACTIVE_ARCH` | Target SDKs and architecture selection | `iphoneos iphonesimulator`, `NO`, `YES` | `BuildSettings.xcconfig` | No |
| `SWIFT_VERSION`, `SWIFT_OPTIMIZATION_LEVEL` | Swift language mode and compiler optimization | `5.0`; `-Onone` in Debug, `-O` in Release | `BuildSettings.xcconfig`, Xcode project | No |
| `ENABLE_USER_SCRIPT_SANDBOXING`, `ALWAYS_SEARCH_USER_PATHS` | User script sandboxing and header path behavior | `NO`, `NO` | `BuildSettings.xcconfig` | No |
| `SWIFT_OBJC_BRIDGING_HEADER`, `READER_NATIVE` | Native declarations and native build root | `Native/ReaderBridge.h`, `.build/native/<platform>-<architecture>` | `BuildSettings.xcconfig` | No |
| `HEADER_SEARCH_PATHS`, `LIBRARY_SEARCH_PATHS`, `FRAMEWORK_SEARCH_PATHS` | Locate C and AOT artifacts | `include/`, `lib/`, `frameworks/` under `READER_NATIVE` | `BuildSettings.xcconfig` | No |
| `LD_RUNPATH_SEARCH_PATHS`, `OTHER_LDFLAGS` | Locate the embedded framework and link dependencies | `@executable_path/Frameworks` plus inherited paths; ReaderSemantics, libgit2, cmark-gfm and its extensions, iconv, Security, and SystemConfiguration | `BuildSettings.xcconfig` | No |
| `PLATFORM_NAME`, `CURRENT_ARCH`, `ARCHS` | Select the Native AOT runtime and native build output | Xcode's target; script fallback is `iphonesimulator` and `arm64`. An undefined architecture uses the first value of `ARCHS`. | Xcode environment, `Scripts/build-native.sh` | No |
| `CMAKE_BIN`, `DOTNET_BIN` | Override dependency executables | `cmake`, `dotnet` | Build environment, `Scripts/build-native.sh` | No |
| `TARGET_BUILD_DIR`, `FRAMEWORKS_FOLDER_PATH`, `UNLOCALIZED_RESOURCES_FOLDER_PATH` | Paths for embedding and copying resources | Xcode's product and bundle directories | Xcode environment | No |
| `ACTION`, `DWARF_DSYM_FOLDER_PATH` | Copy `ReaderSemantics.framework.dSYM` when the action is `install`, as in an archive | Xcode's action and dSYM folder | Xcode environment, `Scripts/build-native.sh` | No |
| `EXPANDED_CODE_SIGN_IDENTITY` | Identity used for the embedded framework | Xcode's selected identity, with ad hoc signing as the script fallback | Xcode environment, `Scripts/build-native.sh` | No |
| Local Swift package | Non-C# language registry, lexers, indexers, Apple project parsers, and framework rules | `Packages/ReaderIntelligence`, Swift tools 6.0, `.iOS(.v18)` / `.macOS(.v15)` | `BSDisplayCode.xcodeproj/project.pbxproj`, `Packages/ReaderIntelligence/Package.swift` | No |
| Project license & inventory | Apache 2.0 license, notices, and third-party component review metadata | `Apache-2.0`; `libgit2` approved exception (`GPL-2.0-only WITH GCC-exception-2.0`) | `LICENSE`, `NOTICE`, `THIRD_PARTY_NOTICES.md`, `THIRD_PARTY_INVENTORY.json` | No |
| .NET target and NuGet libraries | Build the managed framework and locate reference assemblies | `net10.0`, Native AOT; `Microsoft.CodeAnalysis.CSharp` `5.3.0`, `ICSharpCode.Decompiler` `11.2.0.10050`, `NuGet.Frameworks` and `NuGet.Versioning` `7.0.1` | `Native/Semantics/ReaderSemantics.csproj` | No |
| C dependency source versions | Pin and verify the library archives that CMake builds | libgit2 `1.9.7`, cmark-gfm `0.29.0.gfm.14`, with SHA-256 values in the script | `Scripts/build-native.sh` | No |

In-app preferences are listed with the [architecture data](../architecture/README.md#data). The checked-in app settings have no API credentials. A developer signing certificate and any required provisioning profile are managed by the local Xcode environment for a physical install. Cross-references in the table refer to [build settings](../../../BuildSettings.xcconfig), [app metadata](../../../AppInfo.plist), [managed build settings](../../../Native/Semantics/ReaderSemantics.csproj) and the [native build script](../../../Scripts/build-native.sh).

## Pipeline

```mermaid
flowchart TD
    Tip[Checked-out revision] --> Xcode[Xcode build phase]
    Xcode --> Cmake[Verify source archives and build static C libraries]
    Xcode --> AOT[Publish ReaderSemantics for destination runtime]
    Cmake --> App[Link and package BSDisplayCode.app]
    AOT --> App
    Xcode --> Resources[Embed framework, reference DLLs, notices and licenses]
    Xcode --> SPM[Compile local ReaderIntelligence package]
    SPM --> App
    Resources --> App
    AOT -->|Archive only| Symbols[Framework dSYM in the archive]
    Tip --> CI[GitHub Actions on PR or main and master pushes]
    CI --> Mermaid[Install Mermaid CLI]
    Mermaid --> Check[Run baseline/check.py]
```

The native phase runs before Swift and C compilation. The script reuses cached C libraries for the platform and architecture, publishes the framework in Release, and copies the framework, reference assemblies, project license/notices, and C library license texts to the Xcode product. Xcode also compiles and links the local `ReaderIntelligence` Swift package. The app bundle version comes from `BuildSettings.xcconfig`, and nothing in the repository raises it or uploads a build. CI checks `baseline/` only and does not build the app or run the Swift/license checks. [Xcode project](../../../BSDisplayCode.xcodeproj/project.pbxproj), [build settings](../../../BuildSettings.xcconfig), [native build script](../../../Scripts/build-native.sh), [baseline workflow](../../../.github/workflows/baseline.yml)

## Deploying and rolling back

Verification commands run on `dd66c58`:

1. Run the `ReaderIntelligence` Swift package test suite (including the 500-file synthetic benchmark).

   ```sh
   swift test --package-path Packages/ReaderIntelligence
   ```

   Ran on `dd66c58`: 29 tests in 8 suites passed in 0.053s (`BENCHMARK: indexed 500 Swift files in 0.049s`).
2. Verify Apache 2.0 licensing files and third-party inventory consistency against `Scripts/build-native.sh` and `Native/Semantics/ReaderSemantics.csproj`.

   ```sh
   python3 Scripts/check-licenses.py
   python3 -m unittest Scripts/test_check_licenses.py
   ```

   Ran on `dd66c58`: `license check: 0 errors`; 5 unit tests passed in 0.010s.

App build and installation steps:

3. Confirm the project exposes the shared scheme.

   ```sh
   xcodebuild -list -project BSDisplayCode.xcodeproj
   ```

   Not run on `dd66c58`.
4. Build an unsigned device product for compiler and packaging checks.

   ```sh
   xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode \
     -configuration Release -destination 'generic/platform=iOS' \
     -derivedDataPath .build/xcode-device CODE_SIGNING_ALLOWED=NO build
   ```

   Not run on `dd66c58`.
5. For a physical installation, open the Xcode project, configure a signing team for the target and select the connected iPad as destination. Xcode's Run action builds a signed app and launches it there. Not run.
6. For an archive, choose **Product > Archive** in Xcode with a signing team. The repository configures no export or upload step. Not run.
7. To return to an earlier compatible version, use a checkout of the known-good commit and rebuild the app with its bundled native components. Use the same destination and normal installation method to install that earlier build. Not run. The app's repository, index, rule pack, and package caches are excluded from backups, and uninstalling the app can remove them.

### Simulator steps

Build a single simulator architecture for the Mac running the simulator.

```sh
xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/xcode-simulator ARCHS="$(uname -m)" build
```

Not run on `dd66c58`. Open a compatible iPad simulator in Xcode, then use the built app path for installation.

```sh
xcrun simctl list devices booted
xcrun simctl install booted .build/xcode-simulator/Build/Products/Debug-iphonesimulator/BSDisplayCode.app
xcrun simctl launch booted com.chandanbsd.bsdisplaycode
```

Not run on `dd66c58`.

## Troubleshooting

| Symptom | Check | Fix |
| --- | --- | --- |
| Unsupported iPadOS build destination | Check SDK platform and active architecture. | Use an arm64 device destination or a simulator build for one supported architecture. |
| Required native tool is missing | Check the build phase's PATH and `CMAKE_BIN` or `DOTNET_BIN`. | Install the missing tool or provide its executable path to the build. |
| First-time dependency download or checksum fails | Check the build log for the archive URL or NuGet source. | Restore dependency access. If a cached C archive is invalid, remove that archive from `.build/native/sources/` and rebuild. |
| The build says the .NET 10 or ASP.NET Core 10 reference assemblies are needed | Check that the .NET SDK has both .NET 10 targeting packs, or that they are in the NuGet cache. | Install the .NET 10 SDK and rebuild so `DotNetReference/` is copied into the app. |
| App will not install on an iPad | Check artifact signing and device provisioning. | Use a development team and a signed device build from Xcode. |
| `check-licenses.py` fails on version or checksum mismatch | Compare `THIRD_PARTY_INVENTORY.json` against `Scripts/build-native.sh` and `Native/Semantics/ReaderSemantics.csproj`. | Update the inventory entry, license review, and integrity checksum after reviewing the dependency change. |

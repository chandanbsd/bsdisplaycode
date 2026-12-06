# Deployment
covers: local iPad app builds, the documentation CI check, and installation and rollback boundaries

## Topology

```mermaid
flowchart LR
    Repo[Git checkout] --> Mac[macOS with Xcode]
    Archives[C library source archives] -->|HTTPS on uncached build| Mac
    NuGet[NuGet packages and .NET runtime packs] -->|.NET restore| Mac
    Mac -->|Simulator build| Sim[iPad simulator]
    Mac -->|Device SDK build| Bundle[BSDisplayCode.app]
    Sim --> Data[(App sandbox)]
    Mac -.->|Locally signed installation| Device[iPad]
    Remote[Public Git remote] <-->|Anonymous HTTPS at runtime| Sim
    Remote <-->|Anonymous HTTPS at runtime| Device
```

The Xcode project packages the runtime in one application bundle. That bundle contains the dynamically loaded `ReaderSemantics.framework`, .NET reference assemblies and dependency license texts. The C libraries are linked statically. Saved repositories sit in the app container. [Xcode build settings](../../../BuildSettings.xcconfig), [native build script](../../../Scripts/build-native.sh)

## Environments

| Environment | Purpose | Configuration |
| --- | --- | --- |
| Local iPad simulator | Run and debug the app using Xcode's iOS Simulator SDK. | Shared scheme uses Debug for launch. The build script supports `iossimulator-arm64` and `iossimulator-x64`. |
| Local device SDK build | Produce an arm64 build for iPadOS. | Build using the `iphoneos` SDK. The native framework uses `ios-arm64`. Installation to an iPad requires a signed build. |
| GitHub Actions | Validate the baseline, including Mermaid rendering. | Ubuntu with Python 3.12 and Node 22, on pull requests and pushes to `main` or `master`. |

The tracked workflow runs baseline checks. The repository has no configured app upload, distribution channel or backend environment. [Xcode scheme](../../../BSDisplayCode.xcodeproj/xcshareddata/xcschemes/BSDisplayCode.xcscheme), [native build script](../../../Scripts/build-native.sh), [baseline workflow](../../../.github/workflows/baseline.yml)

## Configuration and secrets

| Setting | Purpose | Default | Where set | Secret |
| --- | --- | --- | --- | --- |
| `PRODUCT_NAME`, `PRODUCT_BUNDLE_IDENTIFIER` | Bundle filename and identity | `BSDisplayCode`, `com.chandanbsd.bsdisplaycode` | `BuildSettings.xcconfig` | No |
| `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` | App and embedded framework versions | `0.0.1`, `1` | `BuildSettings.xcconfig` | No |
| `INFOPLIST_FILE`, `GENERATE_INFOPLIST_FILE`, `INFOPLIST_KEY_…` | Bundle info, Code Reader display name, opening documents in place, and generated scene and launch entries | `AppInfo.plist`; generation and the listed entries are enabled | `BuildSettings.xcconfig` | No |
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
| `EXPANDED_CODE_SIGN_IDENTITY` | Identity used for the embedded framework | Xcode's selected identity, with ad hoc signing as the script fallback | Xcode environment, `Scripts/build-native.sh` | No |
| .NET target and Roslyn package | Build the managed resolver and locate reference assemblies | `net10.0`, `Microsoft.CodeAnalysis.CSharp` `5.3.0`, Native AOT enabled | `Native/Semantics/ReaderSemantics.csproj` | No |
| C dependency source versions | Pin and verify the library archives that CMake builds | libgit2 `1.9.7`, cmark-gfm `0.29.0.gfm.14`, with SHA-256 values in the script | `Scripts/build-native.sh` | No |

The checked-in app settings have no API credentials. A developer signing certificate and any required provisioning profile are managed by the local Xcode environment for a physical install. Cross-references in the table refer to [build settings](../../../BuildSettings.xcconfig), [app metadata](../../../AppInfo.plist), [managed build settings](../../../Native/Semantics/ReaderSemantics.csproj) and the [native build script](../../../Scripts/build-native.sh).

## Pipeline

```mermaid
flowchart TD
    Tip[Checked-out revision] --> Xcode[Xcode build phase]
    Xcode --> Cmake[Verify source archives and build static C libraries]
    Xcode --> AOT[Publish ReaderSemantics for destination runtime]
    Cmake --> App[Link and package BSDisplayCode.app]
    AOT --> App
    Xcode --> Resources[Embed framework, reference DLLs and licenses]
    Resources --> App
    Tip --> CI[GitHub Actions on PR or main and master pushes]
    CI --> Mermaid[Install Mermaid CLI]
    Mermaid --> Check[Run baseline/check.py]
```

The native phase runs before Swift and C compilation. The script reuses cached C libraries for the platform and architecture, publishes the resolver in Release, and copies framework and resources to the Xcode product. The app bundle version comes from `BuildSettings.xcconfig`. [Xcode project](../../../BSDisplayCode.xcodeproj/project.pbxproj), [build settings](../../../BuildSettings.xcconfig), [native build script](../../../Scripts/build-native.sh)

## Deploying and rolling back

1. Confirm the project exposes the shared scheme.

   ```sh
   xcodebuild -list -project BSDisplayCode.xcodeproj
   ```

   Ran on `47cde7e`. Xcode listed the app target, Debug and Release configurations, and the `BSDisplayCode` scheme.
2. Build an unsigned device artifact for compiler and packaging checks.

   ```sh
   xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode \
     -configuration Release -destination 'generic/platform=iOS' \
     -derivedDataPath .build/xcode-device CODE_SIGNING_ALLOWED=NO build
   ```

   Not run. The same invocation with `-showBuildSettings` in place of `build` ran on `47cde7e` and resolved the arm64 iOS 27.2 SDK and `.build/xcode-device/Build/Products/Release-iphoneos`. The unsigned product is for build verification. For a local simulator build and launch, use the [simulator steps](#simulator-steps) below.
3. For a physical installation, open the Xcode project, configure a signing team for the target and select the connected iPad as destination. Xcode's Run action builds a signed app and launches it there. Not run.
4. To return to an earlier compatible version, use a checkout of the known-good commit and rebuild the app with its bundled native components. Use the same destination and normal installation method to install that earlier build. Not run. The app cache is excluded from backups, and uninstalling the app can remove its downloaded repositories.

### Simulator steps

Build a single simulator architecture for the Mac running the simulator.

```sh
xcodebuild -project BSDisplayCode.xcodeproj -scheme BSDisplayCode \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/xcode-simulator ARCHS="$(uname -m)" build
```

Not run. The same invocation with `-showBuildSettings` in place of `build` ran on `47cde7e` and resolved the arm64 iOS Simulator 27.2 SDK and `.build/xcode-simulator/Build/Products/Debug-iphonesimulator`. Open a compatible iPad simulator in Xcode, then use the built app path for installation.

```sh
xcrun simctl list devices booted
xcrun simctl install booted .build/xcode-simulator/Build/Products/Debug-iphonesimulator/BSDisplayCode.app
xcrun simctl launch booted com.chandanbsd.bsdisplaycode
```

The list command ran on `47cde7e` and found a booted iPad simulator. Install and launch were not run.

## Troubleshooting

| Symptom | Check | Fix |
| --- | --- | --- |
| Unsupported iPadOS build destination | Check SDK platform and active architecture. | Use an arm64 device destination or a simulator build for one supported architecture. |
| Required native tool is missing | Check the build phase's PATH and `CMAKE_BIN` or `DOTNET_BIN`. | Install the missing tool or provide its executable path to the build. |
| First-time dependency download or checksum fails | Check the build log for the archive URL or NuGet source. | Restore dependency access. If a cached C archive is invalid, remove that archive from `.build/native/sources/` and rebuild. |
| .NET reference assemblies are needed | Check that the .NET 10 SDK and targeting pack are present. | Supply the .NET 10 SDK and rebuild so `DotNetReference/` is copied into the app. |
| App will not install on an iPad | Check artifact signing and device provisioning. | Use a development team and a signed device build from Xcode. |

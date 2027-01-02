#!/bin/bash
# Builds the native libraries the app links: libgit2 and cmark-gfm from pinned sources, and the C# analysis in
# Native/Semantics. It also fetches the pinned Mermaid script for rendered Markdown. As an Xcode build phase it also puts
# the framework, reference assemblies, Mermaid and licenses in the app.
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
sdk="${PLATFORM_NAME:-iphonesimulator}"
architecture=arm64
build_dir="$project_dir/.build/native"
product_dir="$build_dir/$sdk-$architecture"
sources="$build_dir/sources"
mkdir -p "$sources" "$product_dir"

case "$sdk" in
    iphonesimulator) runtime=iossimulator-arm64 ;;
    iphoneos) runtime=ios-arm64 ;;
    *) echo "Unsupported iPadOS build destination $sdk" >&2; exit 1 ;;
esac

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/Library/Application Support/dotnetup/dotnet:$HOME/.dotnet"
cmake_bin="${CMAKE_BIN:-cmake}"
dotnet_bin="${DOTNET_BIN:-dotnet}"
for dependency in "$cmake_bin" "$dotnet_bin"; do
    if ! command -v "$dependency" >/dev/null; then
        echo "$dependency is required to build the native reader libraries." >&2
        exit 1
    fi
done

# Every archive holds one top-level folder, whatever its name (npm calls it package). It is unpacked as name-version.
source_archive() {
    local name="$1" version="$2" url="$3" checksum="$4"
    local archive="$sources/$name-$version.tar.gz"
    if [[ ! -d "$sources/$name-$version" ]]; then
        if [[ ! -f "$archive" ]]; then
            curl --fail --location --silent --show-error "$url" -o "$archive.part"
            mv "$archive.part" "$archive"
        fi
        printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 --check --status
        rm -rf "$sources/$name-$version.part"
        mkdir "$sources/$name-$version.part"
        tar -xzf "$archive" -C "$sources/$name-$version.part" --strip-components=1
        mv "$sources/$name-$version.part" "$sources/$name-$version"
    fi
}

git_version=1.9.7
markdown_version=0.29.0.gfm.14
mermaid_version=13.0.0
source_archive libgit2 "$git_version" "https://codeload.github.com/libgit2/libgit2/tar.gz/refs/tags/v$git_version" \
    1a4fbe7589e814777ae76b64734ad80f4ecad22cd33a22682a2aaea4ae5375e7
source_archive cmark-gfm "$markdown_version" "https://codeload.github.com/github/cmark-gfm/tar.gz/refs/tags/$markdown_version" \
    1c1acf50c5e9939e170b6e017ec06fcf94abeb383670b819d091a285b7ba11fe
# Rendered Markdown draws Mermaid diagrams with this file. It is copied into the app and never loaded from a network.
source_archive mermaid "$mermaid_version" "https://registry.npmjs.org/mermaid/-/mermaid-$mermaid_version.tgz" \
    b53f1c4cf2da9c6c17fc1f09c47e5468a53df95b946bf971de53fcd675e0400f

cmake_flags=(
    -DCMAKE_SYSTEM_NAME=iOS
    "-DCMAKE_OSX_SYSROOT=$sdk"
    "-DCMAKE_OSX_ARCHITECTURES=$architecture"
    "-DCMAKE_OSX_DEPLOYMENT_TARGET=${IPHONEOS_DEPLOYMENT_TARGET:-18.0}"
    "-DCMAKE_INSTALL_PREFIX=$product_dir"
    -DCMAKE_BUILD_TYPE=Release
)

if [[ ! -f "$product_dir/lib/libgit2.a" ]]; then
    "$cmake_bin" -S "$sources/libgit2-$git_version" -B "$product_dir/git" "${cmake_flags[@]}" \
        -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTS=OFF -DBUILD_CLI=OFF \
        -DUSE_HTTPS=SecureTransport -DUSE_SSH=OFF -DUSE_NTLMCLIENT=OFF -DUSE_BUNDLED_ZLIB=ON
    "$cmake_bin" --build "$product_dir/git" --target install --parallel 6
fi

if [[ ! -f "$product_dir/lib/libcmark-gfm-extensions.a" ]]; then
    "$cmake_bin" -S "$sources/cmark-gfm-$markdown_version" -B "$product_dir/markdown" "${cmake_flags[@]}" \
        -DCMARK_TESTS=OFF -DCMARK_SHARED=OFF -DCMAKE_MACOSX_BUNDLE=OFF
    "$cmake_bin" --build "$product_dir/markdown" --target install --parallel 6
fi

export DOTNET_NOLOGO=1
semantics="$project_dir/Native/Semantics/ReaderSemantics.csproj"
run_dotnet() {
    env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" DOTNET_NOLOGO=1 "$dotnet_bin" "$@"
}
run_dotnet publish "$semantics" --configuration Release --runtime "$runtime" --output "$product_dir/semantics"
framework="$product_dir/frameworks/ReaderSemantics.framework"
mkdir -p "$framework"
cp "$product_dir/semantics/ReaderSemantics.dylib" "$framework/ReaderSemantics"
xcrun install_name_tool -id @rpath/ReaderSemantics.framework/ReaderSemantics "$framework/ReaderSemantics"
cat > "$framework/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ReaderSemantics</string>
    <key>CFBundleIdentifier</key><string>com.chandanbsd.bsdisplaycode.semantics</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>ReaderSemantics</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleShortVersionString</key><string>${MARKETING_VERSION:-0.0.1}</string>
    <key>CFBundleVersion</key><string>${CURRENT_PROJECT_VERSION:-1}</string>
    <key>MinimumOSVersion</key><string>${IPHONEOS_DEPLOYMENT_TARGET:-18.0}</string>
</dict>
</plist>
PLIST

if [[ -n "${TARGET_BUILD_DIR:-}" && -n "${UNLOCALIZED_RESOURCES_FOLDER_PATH:-}" ]]; then
    embedded="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/ReaderSemantics.framework"
    mkdir -p "$embedded"
    rsync -a --delete "$framework/" "$embedded/"
    codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$embedded"

    if [[ "${ACTION:-}" == install && -n "${DWARF_DSYM_FOLDER_PATH:-}" ]]; then
        symbols="$product_dir/semantics/ReaderSemantics.dylib.dSYM"
        archive_symbols="$DWARF_DSYM_FOLDER_PATH/ReaderSemantics.framework.dSYM"
        rsync -a --delete "$symbols/" "$archive_symbols/"
    fi

    ref_root="$(run_dotnet msbuild "$semantics" -nologo -getProperty:NetCoreTargetingPackRoot)"
    global_packages="$(run_dotnet nuget locals global-packages --list | sed 's/^global-packages: //')"
    # Copies the newest installed .NET 10 reference assemblies of one framework into the app.
    copy_references() {
        local pack="$1" assembly="$2" destination="$3" found
        found="$(find "$ref_root/$pack" "$global_packages/$(tr '[:upper:]' '[:lower:]' <<< "$pack")" \
            -path "*/ref/net10.0/$assembly" -print 2>/dev/null | sort -V | tail -1 || true)"
        if [[ -z "$found" ]]; then
            echo "The .NET 10 reference assemblies in $pack are needed for C# project analysis." >&2
            exit 1
        fi
        mkdir -p "$destination"
        rsync -a --delete --delete-excluded --include='*.dll' --exclude='*' "$(dirname "$found")/" "$destination/"
    }
    resource_dir="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
    copy_references Microsoft.NETCore.App.Ref System.Runtime.dll "$resource_dir/DotNetReference"
    copy_references Microsoft.AspNetCore.App.Ref Microsoft.AspNetCore.dll "$resource_dir/DotNetReference/AspNetCore"
    cp "$sources/libgit2-$git_version/COPYING" "$resource_dir/libgit2-license.txt"
    cp "$sources/cmark-gfm-$markdown_version/COPYING" "$resource_dir/cmark-gfm-license.txt"
    cp "$sources/mermaid-$mermaid_version/dist/mermaid.min.js" "$resource_dir/mermaid.min.js"
    cp "$sources/mermaid-$mermaid_version/LICENSE" "$resource_dir/mermaid-license.txt"
    cp "$sources/mermaid-$mermaid_version/THIRD_PARTY_NOTICES" "$resource_dir/mermaid-third-party-notices.txt"
    cp "$project_dir/LICENSE" "$resource_dir/LICENSE.txt"
    cp "$project_dir/NOTICE" "$resource_dir/NOTICE.txt"
    cp "$project_dir/THIRD_PARTY_NOTICES.md" "$resource_dir/THIRD_PARTY_NOTICES.md"
fi

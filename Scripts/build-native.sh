#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
sdk="${PLATFORM_NAME:-iphonesimulator}"
architecture="${CURRENT_ARCH:-arm64}"
if [[ "$architecture" == "undefined_arch" ]]; then architecture="${ARCHS%% *}"; fi
build_dir="$project_dir/.build/native"
product_dir="$build_dir/$sdk-$architecture"
sources="$build_dir/sources"
mkdir -p "$sources" "$product_dir"

case "$sdk-$architecture" in
    iphonesimulator-arm64) runtime=iossimulator-arm64 ;;
    iphonesimulator-x86_64) runtime=iossimulator-x64 ;;
    iphoneos-arm64) runtime=ios-arm64 ;;
    *) echo "Unsupported iPadOS build destination $sdk-$architecture" >&2; exit 1 ;;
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

source_archive() {
    local name="$1" version="$2" url="$3" checksum="$4"
    local archive="$sources/$name-$version.tar.gz"
    if [[ ! -d "$sources/$name-$version" ]]; then
        if [[ ! -f "$archive" ]]; then
            curl --fail --location --silent --show-error "$url" -o "$archive.part"
            mv "$archive.part" "$archive"
        fi
        printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 --check --status
        tar -xzf "$archive" -C "$sources"
    fi
}

git_version=1.9.7
markdown_version=0.29.0.gfm.14
source_archive libgit2 "$git_version" "https://codeload.github.com/libgit2/libgit2/tar.gz/refs/tags/v$git_version" \
    1a4fbe7589e814777ae76b64734ad80f4ecad22cd33a22682a2aaea4ae5375e7
source_archive cmark-gfm "$markdown_version" "https://codeload.github.com/github/cmark-gfm/tar.gz/refs/tags/$markdown_version" \
    1c1acf50c5e9939e170b6e017ec06fcf94abeb383670b819d091a285b7ba11fe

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
    reference_assembly="$(find "$ref_root/Microsoft.NETCore.App.Ref" "$global_packages/microsoft.netcore.app.ref" \
        -path '*/ref/net10.0/System.Runtime.dll' -print 2>/dev/null | sort | tail -1 || true)"
    if [[ -z "$reference_assembly" ]]; then
        echo "The .NET 10 reference assemblies are needed for C# project analysis." >&2
        exit 1
    fi
    web_assembly="$(find "$ref_root/Microsoft.AspNetCore.App.Ref" "$global_packages/microsoft.aspnetcore.app.ref" \
        -path '*/ref/net10.0/Microsoft.AspNetCore.dll' -print 2>/dev/null | sort | tail -1 || true)"
    if [[ -z "$web_assembly" ]]; then
        echo "The ASP.NET Core 10 reference assemblies are needed for C# project analysis." >&2
        exit 1
    fi
    resource_dir="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
    mkdir -p "$resource_dir/DotNetReference/AspNetCore"
    rsync -a --delete --delete-excluded --include='*.dll' --exclude='*' \
        "$(dirname "$reference_assembly")/" "$resource_dir/DotNetReference/"
    mkdir -p "$resource_dir/DotNetReference/AspNetCore"
    rsync -a --delete --delete-excluded --include='*.dll' --exclude='*' \
        "$(dirname "$web_assembly")/" "$resource_dir/DotNetReference/AspNetCore/"
    cp "$sources/libgit2-$git_version/COPYING" "$resource_dir/libgit2-license.txt"
    cp "$sources/cmark-gfm-$markdown_version/COPYING" "$resource_dir/cmark-gfm-license.txt"
    cp "$project_dir/LICENSE" "$resource_dir/LICENSE.txt"
    cp "$project_dir/NOTICE" "$resource_dir/NOTICE.txt"
    cp "$project_dir/THIRD_PARTY_NOTICES.md" "$resource_dir/THIRD_PARTY_NOTICES.md"
fi

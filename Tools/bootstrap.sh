#!/bin/bash
# Restore Microsoft's ONNX Runtime for Xcode. Pass --linux for the x86_64 tests.
# ORT_ARCHIVE can point to an already downloaded, unmodified NuGet package.
set -euo pipefail
export LC_ALL=C
unset UNZIP UNZIPOPT
linux=0
if [[ ${1:-} == --linux ]]; then linux=1; shift; fi
if [[ $# -ne 0 ]]; then
    echo 'Usage: Tools/bootstrap.sh [--linux]' >&2
    exit 2
fi

root=$(cd "$(dirname "$0")/.." && pwd -P)
vendor="$root/Vendor"
version=1.24.2
url="https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$version/microsoft.ml.onnxruntime.$version.nupkg"
package_sha=782564d3d68e87269ea1812cc94710ad06fe014faf093f01a6f89d0bd58719d3
apple_sha=b36228cf1373603b47682a869586d8fa6394916932865ef000447dfa8d13151b
linux_sha=ffc84d48e845cf0b562ba4ea5ca32aaafc0d4069019fef4f63095b307d0270ad
apple=(include onnxruntime.xcframework LICENSE.txt ThirdPartyNotices.txt "libonnxruntime.$version.dylib")

sha256() {
    if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi | cut -c1-64
}

# The unpacked hash also covers the header paths and framework link targets.
# This allows offline reuse without trusting a stale version marker.
apple_digest() (
    cd "$1" || exit 1
    find "${apple[@]}" \( -type f -o -type l \) ! -name .DS_Store |
    sort | while IFS= read -r item; do
        printf '%s\n' "$item"
        if [[ -L "$item" ]]; then readlink "$item"; else sha256 < "$item"; fi
    done | sha256
)

linux_ready() {
    local lib="$1/linux/libonnxruntime.so"
    [[ ! -L "$1/linux" && -f "$lib.1" && ! -L "$lib.1" && -L "$lib" &&
        $(readlink "$lib") == libonnxruntime.so.1 && $(sha256 < "$lib.1") == "$linux_sha" ]]
}

if [[ -L "$vendor" ]]; then
    echo 'Refusing to write through a Vendor symlink.' >&2
    exit 1
fi
if [[ -d "$vendor" && $(apple_digest "$vendor" 2>/dev/null) == "$apple_sha" ]] &&
   { [[ $linux == 0 ]] || linux_ready "$vendor"; }; then
    echo "ONNX Runtime $version already verified."
    exit 0
fi

work=$(mktemp -d "$root/.ort.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
archive=${ORT_ARCHIVE:-}
if [[ -z "$archive" ]]; then
    archive="$work/runtime.nupkg"
    curl -fL --retry 3 "$url" -o "$archive"
else
    # Hash and extract the same private copy, even if the original changes.
    cp "$archive" "$work/runtime.nupkg"
    archive="$work/runtime.nupkg"
fi
if [[ $(sha256 < "$archive") != "$package_sha" ]]; then
    echo 'ONNX Runtime package SHA-256 mismatch. Vendor was left untouched.' >&2
    exit 1
fi

stage="$work/new"
mkdir "$stage" "$work/previous"
unzip -q "$archive" 'build/native/include/*.h' LICENSE ThirdPartyNotices.txt -d "$stage"
mv "$stage/build/native/include" "$stage/include"
mv "$stage/LICENSE" "$stage/LICENSE.txt"
unzip -p "$archive" runtimes/ios/native/onnxruntime.xcframework.zip > "$work/ios.zip"
unzip -q "$work/ios.zip" -d "$stage"
unzip -p "$archive" runtimes/osx-arm64/native/libonnxruntime.dylib > "$stage/libonnxruntime.$version.dylib"
chmod 755 "$stage/libonnxruntime.$version.dylib"
if [[ $(apple_digest "$stage") != "$apple_sha" ]]; then
    echo 'Apple runtime extraction failed verification.' >&2
    exit 1
fi
items=("${apple[@]}")
if [[ $linux == 1 ]]; then
    mkdir "$stage/linux"
    unzip -p "$archive" runtimes/linux-x64/native/libonnxruntime.so > "$stage/linux/libonnxruntime.so.1"
    chmod 755 "$stage/linux/libonnxruntime.so.1"
    ln -s libonnxruntime.so.1 "$stage/linux/libonnxruntime.so"
    linux_ready "$stage" || { echo 'Linux runtime extraction failed verification.' >&2; exit 1; }
    items+=(linux)
fi

# Replace only generated runtime entries, leaving any other vendor packages alone.
mkdir -p "$vendor"
for item in "${items[@]}"; do
    if [[ -e "$vendor/$item" || -L "$vendor/$item" ]]; then
        mv "$vendor/$item" "$work/previous/$item"
    fi
    mv "$stage/$item" "$vendor/$item"
done
echo "Installed ONNX Runtime $version in $vendor."

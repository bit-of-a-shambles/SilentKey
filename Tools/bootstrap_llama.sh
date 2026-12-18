#!/bin/bash
# Restore llama.cpp from the official b6500 release. Pass --linux to add
# x86_64 CPU backends. LLAMA_APPLE_ARCHIVE and LLAMA_LINUX_ARCHIVE accept
# local copies of the original zip files for fully offline installation.
set -euo pipefail
export LC_ALL=C
unset UNZIP UNZIPOPT
linux=0
if [[ ${1:-} == --linux ]]; then linux=1; shift; fi
if [[ $# -ne 0 ]]; then
    echo 'Usage: Tools/bootstrap_llama.sh [--linux]' >&2
    exit 2
fi

root=$(cd "$(dirname "$0")/.." && pwd -P)
vendor="$root/Vendor"
release=https://github.com/ggml-org/llama.cpp/releases/download/b6500
apple_sha=00e8636fdb02a2cbfec5612d8835b1cc33a1a23242195db331933ce7d4514975
linux_sha=716803084e565fe779bc2d01ea576c418be141f8fabac97509bc6d7c3cd786b2
apple_tree=a623eb8fa3aad4b9dc0ede1af01aa379c87af943a8ce9c734be67794b75d7934
linux_tree=64cc1e30f2cc0e088dbf7cfc3ed9d7644e4fffaa7b1ede33239ac7799f5c60e4
apple=(llama.xcframework llama-LICENSE.txt)

sha256() {
    if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi | cut -c1-64
}

# Verify offline installs too, including the versioned Mac framework links.
tree_hash() (
    cd "$1" || exit 1
    shift
    find "$@" \( -type f -o -type l \) ! -name .DS_Store |
    sort | while IFS= read -r item; do
        printf '%s\n' "$item"
        if [[ -L "$item" ]]; then readlink "$item"; else sha256 < "$item"; fi
    done | sha256
)

fetch() {
    local name="$1" expected="$2" source="$3"
    if [[ -n "$source" ]]; then
        cp "$source" "$work/$name"
    else
        curl -fL --retry 3 "$release/$name" -o "$work/$name"
    fi
    if [[ $(sha256 < "$work/$name") != "$expected" ]]; then
        echo "SHA-256 mismatch for $name. Vendor was left untouched." >&2
        exit 1
    fi
}

if [[ -L "$vendor" ]]; then
    echo 'Refusing to write through a Vendor symlink.' >&2
    exit 1
fi
work=$(mktemp -d "$root/.llama.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
stage="$work/new"
mkdir "$stage" "$work/previous"
items=()
if [[ ! -d "$vendor" || $(tree_hash "$vendor" "${apple[@]}" 2>/dev/null) != "$apple_tree" ]]; then
    fetch llama-b6500-xcframework.zip "$apple_sha" "${LLAMA_APPLE_ARCHIVE:-}"
    unzip -q "$work/llama-b6500-xcframework.zip" 'build-apple/llama.xcframework/*' -d "$stage"
    mv "$stage/build-apple/llama.xcframework" "$stage/llama.xcframework"
    # Verbatim LICENSE from upstream tag b6500, absent from the Apple zip.
    cat > "$stage/llama-LICENSE.txt" <<'LICENSE'
MIT License

Copyright (c) 2023-2024 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
LICENSE
    if [[ $(tree_hash "$stage" "${apple[@]}") != "$apple_tree" ]]; then
        echo 'Apple llama.cpp extraction failed verification.' >&2
        exit 1
    fi
    items+=("${apple[@]}")
fi
if [[ $linux == 1 && $(tree_hash "$vendor" llama-linux 2>/dev/null) != "$linux_tree" ]]; then
    fetch llama-b6500-bin-ubuntu-x64.zip "$linux_sha" "${LLAMA_LINUX_ARCHIVE:-}"
    unzip -jq "$work/llama-b6500-bin-ubuntu-x64.zip" \
        build/bin/libllama.so build/bin/libggml.so build/bin/libggml-base.so \
        'build/bin/libggml-cpu-*.so' -d "$stage/llama-linux"
    if [[ $(tree_hash "$stage" llama-linux) != "$linux_tree" ]]; then
        echo 'Linux llama.cpp extraction failed verification.' >&2
        exit 1
    fi
    items+=(llama-linux)
fi

if [[ ${#items[@]} -eq 0 ]]; then
    echo 'llama.cpp b6500 already verified.'
    exit 0
fi
mkdir -p "$vendor"
for item in "${items[@]}"; do
    if [[ -e "$vendor/$item" || -L "$vendor/$item" ]]; then
        mv "$vendor/$item" "$work/previous/$item"
    fi
    mv "$stage/$item" "$vendor/$item"
done
echo "Installed llama.cpp b6500 in $vendor."

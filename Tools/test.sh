#!/bin/bash
# See VALIDATION.md. Run without arguments for the offline unit suite after setup.
set -euo pipefail
from=$PWD
root=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$root"
work=$(mktemp -d "${TMPDIR:-/tmp}/silentkey.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        bash Tools/bootstrap.sh
        bash Tools/bootstrap_llama.sh
        framework="$root/Vendor/llama.xcframework/macos-arm64_x86_64"
        include=(-F "$framework")
        runtime=("$root/Vendor/libonnxruntime.1.24.2.dylib" -Xlinker -rpath -Xlinker "$root/Vendor"
                 -F "$framework" -framework llama -Xlinker -rpath -Xlinker "$framework")
        ;;
    Linux-x86_64)
        bash Tools/bootstrap.sh --linux
        bash Tools/bootstrap_llama.sh --linux
        include=(-I Vendor/llama.xcframework/ios-arm64/llama.framework/Headers)
        export SK_LLAMA_BACKENDS="$root/Vendor/llama-linux"
        export LD_LIBRARY_PATH="$root/Vendor/linux:$SK_LLAMA_BACKENDS${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        runtime=(-L "$root/Vendor/linux" -lonnxruntime -L "$SK_LLAMA_BACKENDS" -lllama -lggml -lggml-base)
        ;;
    *) echo "These tests require Apple silicon macOS or x86_64 Linux." >&2; exit 1 ;;
esac
python3 -B Tests/test_evaluate.py
clang -I Vendor/include -std=c11 -Wall -Wextra -Werror -O2 -c Core/Reader.c -o "$work/reader.o"
clang "${include[@]}" -std=c11 -Wall -Wextra -Werror -O3 -c Core/Context.c -o "$work/context.o"
swiftc -O -swift-version 5 -import-objc-header Core/Reader.h Core/*.swift Tests/*.swift \
    "$work/reader.o" "$work/context.o" "${runtime[@]}" -o "$work/tests"
cd "$from"
if [[ $# -eq 0 ]]; then "$work/tests"; exit 0; fi
if [[ "$1" == --benchmark || "$1" == --followup ]]; then
    [[ $# -eq 4 ]] || { echo 'Expected --benchmark MODEL_DIR QWEN_FILE CLIP_DIR' >&2; exit 2; }
    models="$2"
    [[ $(shasum -a 256 < "$3" | cut -c1-64) == 6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e ]] ||
        { echo "Language model fingerprint mismatch" >&2; exit 1; }
    python3 -B "$root/Tools/evaluate.py" "$4"
else
    [[ $# -ge 2 ]] || { echo 'Expected a model directory and raw mouth crops.' >&2; exit 2; }
    models=$1
fi
(cd "$models" && shasum -a 256 -c <<'HASHES'
da02d72ee472eb3d7d50f7dd309bfe81973acb4cac8bb770dd86aa97872f195b  lipread_ctc.int8.onnx
97f0f20cfebadaf51f7cdb9e7a26835fa0fbd6a956701434e899a4f9934d979c  tokens.json
HASHES
)
if [[ "$1" == --benchmark || "$1" == --followup ]]; then
    "$work/tests" "$@" > "$work/private.jsonl"
    args=("$4" "$work/private.jsonl")
    if [[ "$1" == --followup ]]; then args+=(--followup); fi
    if [[ -n "${SK_REPORT:-}" ]]; then args+=(--csv "$SK_REPORT"); fi
    python3 -B "$root/Tools/evaluate.py" "${args[@]}"
else
    "$work/tests" "$@"
fi

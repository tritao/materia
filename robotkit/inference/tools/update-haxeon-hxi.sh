#!/usr/bin/env bash
set -euo pipefail

module_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
robotkit_dir=$(dirname "$module_dir")
materia_dir=$(dirname "$robotkit_dir")
haxeon_dir=${HAXEON_DIR:-"$materia_dir/haxeon"}
output="$module_dir/bindings/robotkit-inference.hxi"
destination=$output

if [[ ${1:-} == "--check" ]]; then
    destination=$(mktemp)
    trap 'rm -f -- "$destination"' EXIT
elif [[ $# -ne 0 ]]; then
    echo "usage: tools/update-haxeon-hxi.sh [--check]" >&2
    exit 2
fi

"$haxeon_dir/scripts/haxeon" ffi audit \
    --target=x86_64-linux-gnu \
    --target=x86_64-w64-windows-gnu \
    --target=x86_64-apple-darwin \
    --target=arm64-apple-darwin \
    --target=wasm32-unknown-wasi \
    --target=wasm32-unknown-emscripten \
    --profile=portable \
    --library=robotkit_inference \
    --interface=RobotKitInference \
    --depends=RobotKitRuntime \
    --dependency-hxi="$robotkit_dir/runtime/bindings/robotkit-runtime.hxi" \
    --include="$module_dir/include" \
    --include="$robotkit_dir/runtime/include" \
    --exclude-header="$robotkit_dir/runtime/include/robotkit_runtime.h" \
    --source-label=inference/bindings/robotkit_inference_import.h \
    --output="$destination" \
    "$module_dir/bindings/robotkit_inference_import.h"

if [[ ${1:-} == "--check" ]] && ! cmp -s "$output" "$destination"; then
    echo "RobotKitInference binding is stale; run tools/update-haxeon-hxi.sh" >&2
    diff -u "$output" "$destination" || true
    exit 1
fi

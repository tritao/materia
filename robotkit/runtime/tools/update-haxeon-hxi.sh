#!/usr/bin/env bash
set -euo pipefail

module_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
robotkit_dir=$(dirname "$module_dir")
materia_dir=$(dirname "$robotkit_dir")
haxeon_dir=${HAXEON_DIR:-"$materia_dir/haxeon"}
output="$module_dir/bindings/robotkit-runtime.hxi"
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
    --library=robotkit_runtime \
    --interface=RobotKitRuntime \
    --include="$module_dir/include" \
    --source-label=runtime/bindings/robotkit_runtime_import.h \
    --output="$destination" \
    "$module_dir/bindings/robotkit_runtime_import.h"

if [[ ${1:-} == "--check" ]] && ! cmp -s "$output" "$destination"; then
    echo "RobotKitRuntime binding is stale; run tools/update-haxeon-hxi.sh" >&2
    diff -u "$output" "$destination" || true
    exit 1
fi

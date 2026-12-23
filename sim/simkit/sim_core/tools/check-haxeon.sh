#!/usr/bin/env bash
set -euo pipefail

module_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
simkit_dir=$(dirname "$module_dir")
materia_dir=$(cd "$simkit_dir/../.." && pwd)
scenekit_dir=${SCENEKIT_DIR:-"$materia_dir/core/scenekit"}
spatialkit_dir=${SPATIALKIT_DIR:-"$materia_dir/core/spatialkit"}
haxeon_dir=${HAXEON_DIR:-"$materia_dir/haxeon"}
haxe_bin=${HAXEON_HAXE_BIN:-"$haxeon_dir/.tools/haxe/haxe"}
output=$(mktemp --suffix=.hl)
trap 'rm -f "$output"' EXIT

# The manifests these roots belong to (scenekit, simkit) use nullSafety "warn" and the default escaping closure
# parameters; a direct compiler run is strict and borrowed unless told otherwise.
"$haxe_bin" --cwd "$haxeon_dir" common.hxml --run compiler.driver.CompilerMain \
    --output="$output" \
    --entry=SimBindingCompile \
    --null-safety=warn \
    --escaping-closures="$module_dir/tests/haxeon" \
    --escaping-closures="$module_dir/bindings/haxe" \
    --escaping-closures="$scenekit_dir/scene/bindings/haxe" \
    --root="$module_dir/tests/haxeon" \
    --root="$module_dir/bindings/haxe" \
    --root="$scenekit_dir/scene/bindings/haxe" \
    --root="$spatialkit_dir/haxe" \
    --ffi-interface="$scenekit_dir/scene/bindings/nativekit-scene.hxi" \
    --ffi-interface="$module_dir/bindings/nativekit-sim.hxi" \
    --ffi-projection="$module_dir/bindings/nativekit-sim.hxmap" \
    "$module_dir/tests/haxeon/SimBindingCompile.hx"

echo "check-haxeon: compiled simulation bindings"

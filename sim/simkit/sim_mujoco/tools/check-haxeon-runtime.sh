#!/usr/bin/env bash
set -euo pipefail

module_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
simkit_dir=$(dirname "$module_dir")
materia_dir=$(cd "$simkit_dir/../.." && pwd)
scenekit_dir=${SCENEKIT_DIR:-"$materia_dir/core/scenekit"}
spatialkit_dir=${SPATIALKIT_DIR:-"$materia_dir/core/spatialkit"}
haxeon_dir=${HAXEON_DIR:-"$materia_dir/haxeon"}
haxe_bin=${HAXEON_HAXE_BIN:-"$haxeon_dir/.tools/haxe/haxe"}
hashlink_bin=${HAXEON_HASHLINK_BIN:-"$haxeon_dir/out/sdk/bin/hl"}
native_build=${NKSIM_MUJOCO_SHARED_BUILD_DIR:-"$simkit_dir/build"}
entry=${1:-MujocoBindingRuntime}
if [[ $# -gt 1 || ! "$entry" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    echo "usage: check-haxeon-runtime.sh [fixture-class]" >&2
    exit 2
fi
output=$(mktemp --suffix=.hl)
trap 'rm -f "$output"' EXIT

if [[ ! -x "$haxe_bin" || ! -x "$hashlink_bin" ]]; then
    echo "check-haxeon-runtime: missing Haxeon or HashLink toolchain" >&2
    exit 1
fi

"$haxe_bin" --cwd "$haxeon_dir" common.hxml --run compiler.driver.CompilerMain \
    --output="$output" \
    --entry="$entry" \
    --null-safety=strict \
    --escaping-closures="$module_dir/tests/haxeon" \
    --escaping-closures="$module_dir/bindings/haxe" \
    --escaping-closures="$simkit_dir/sim_core/bindings/haxe" \
    --escaping-closures="$scenekit_dir/scene/bindings/haxe" \
    --root="$module_dir/tests/haxeon" \
    --root="$module_dir/bindings/haxe" \
    --root="$simkit_dir/sim_core/bindings/haxe" \
    --root="$scenekit_dir/scene/bindings/haxe" \
    --root="$spatialkit_dir/haxe" \
    --ffi-interface="$scenekit_dir/scene/bindings/nativekit-scene.hxi" \
    --ffi-interface="$simkit_dir/sim_core/bindings/nativekit-sim.hxi" \
    --ffi-interface="$module_dir/bindings/nativekit-sim-mujoco.hxi" \
    --ffi-projection="$simkit_dir/sim_core/bindings/nativekit-sim.hxmap" \
    "$module_dir/tests/haxeon/$entry.hx"

library_path="$native_build/sim_mujoco:$native_build/sim_core:$native_build/scenekit/scene:$native_build/vendor/mujoco/lib:$native_build/nativekit:$haxeon_dir/out:$haxeon_dir/out/sdk/bin"
if [[ "$(uname -s)" == "Darwin" ]]; then
    export DYLD_LIBRARY_PATH="$library_path${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
else
    export LD_LIBRARY_PATH="$library_path${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

set +e
"$hashlink_bin" "$output"
status=$?
set -e
if [[ $status -ne 42 ]]; then
    echo "check-haxeon-runtime: fixture failed with exit $status" >&2
    exit 1
fi
echo "check-haxeon-runtime: executed MuJoCo simulation bindings ($entry)"

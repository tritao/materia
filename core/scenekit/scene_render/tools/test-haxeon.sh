#!/usr/bin/env bash
# Runs the scene, renderer and interaction bindings end to end against a SceneKit build, on a software GPU.
set -euo pipefail

module_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scenekit_dir=$(dirname "$module_dir")
haxeon_dir=${HAXEON_DIR:-"$scenekit_dir/../../haxeon"}
nativekit_build=${NATIVEKIT_BUILD:-"$scenekit_dir/build"}
output="$scenekit_dir/build/bindings-test/scene-bindings.hl"

"$haxeon_dir/scripts/haxeon" build --compiler-only --quiet --project "$scenekit_dir/haxeon.bindings-test.toml" --output "$output"

status=0
LD_LIBRARY_PATH="$nativekit_build/scene_interaction:$nativekit_build/scene_render:$nativekit_build/scene:$nativekit_build/nativekit/modules/gpu:$nativekit_build/nativekit:$haxeon_dir/out${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
	xvfb-run -a env LIBGL_ALWAYS_SOFTWARE=1 "$("$haxeon_dir/scripts/hashlink-path.sh")/hl" "$output" || status=$?
if [[ $status -ne 42 ]]; then
	echo "NativeKit scene Haxeon smoke test returned $status, expected 42" >&2
	exit 1
fi

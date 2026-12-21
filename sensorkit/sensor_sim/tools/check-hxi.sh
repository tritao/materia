#!/usr/bin/env bash
set -euo pipefail

module_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
sensorkit_dir=$(dirname "$module_dir")
materia_dir=$(dirname "$sensorkit_dir")
scenekit_dir=${SCENEKIT_DIR:-"$materia_dir/scenekit"}
nativekit_dir=${NATIVEKIT_DIR:-"$materia_dir/haxeon/vendor/nativekit"}
haxeon_dir=${HAXEON_DIR:-"$materia_dir/haxeon"}
output=${1:-"$module_dir/bindings/nativekit-sensor-sim.hxi"}
haxeon_bin=${HAXEON_BIN:-"$haxeon_dir/out/sdk/bin/haxeon"}
if [[ ! -x "$haxeon_bin" ]]; then
    haxeon_bin="$haxeon_dir/scripts/haxeon"
fi

"$haxeon_bin" ffi audit \
    --target=x86_64-linux-gnu \
    --target=x86_64-w64-windows-gnu \
    --target=x86_64-apple-darwin \
    --target=arm64-apple-darwin \
    --target=wasm32-unknown-wasi \
    --target=wasm32-unknown-emscripten \
    --profile=portable \
    --library=nativekit_sensor_sim \
    --interface=NativeKitSensorSim \
    --depends=NativeKitScene \
    --depends=NativeKitSceneRender \
    --depends=NativeKitGpu \
    --dependency-hxi="${haxeon_dir}/packages/platform/bindings/nativekit.hxi" \
    --dependency-hxi="$scenekit_dir/scene/bindings/nativekit-scene.hxi" \
    --dependency-hxi="${haxeon_dir}/packages/gpu/bindings/nativekit-gpu.hxi" \
    --dependency-hxi="$scenekit_dir/scene_render/bindings/nativekit-scene-render.hxi" \
    --include="$module_dir/include" \
    --include="$scenekit_dir/scene/include" \
    --include="$scenekit_dir/scene_render/include" \
    --include="$nativekit_dir/include" \
    --include="$nativekit_dir/modules/gpu/include" \
    --exclude-header="$scenekit_dir/scene/include/nativekit_scene.h" \
    --exclude-header="$scenekit_dir/scene_render/include/nativekit_scene_render.h" \
    --exclude-header="$nativekit_dir/include/nativekit_graphics.h" \
    --exclude-header="$nativekit_dir/include/nativekit.h" \
    --exclude-header="$nativekit_dir/modules/gpu/include/nativekit_gpu.h" \
    --source-label=sensor_sim/bindings/nativekit_sensor_sim_import.h \
    --output="$output" \
    "$module_dir/bindings/nativekit_sensor_sim_import.h"

echo "check-hxi: wrote $output"

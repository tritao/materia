#!/usr/bin/env bash
# Runs the MuJoCo simulation bindings against a SimKit build; "--only NAME" runs one probe, "--list" names them.
set -euo pipefail

module_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
simkit_dir=$(dirname "$module_dir")
haxeon_dir=${HAXEON_DIR:-"$simkit_dir/../../haxeon"}
native_build=${NKSIM_MUJOCO_SHARED_BUILD_DIR:-"$simkit_dir/build"}
fixture="$module_dir/tests/haxeon"
output="$fixture/build/bindings.hl"

"$haxeon_dir/scripts/haxeon" build --compiler-only --quiet --project "$fixture/haxeon.toml" --output "$output"

library_path="$native_build/sim_mujoco:$native_build/vendor/mujoco/lib:$native_build/sim_core:$native_build/scenekit/scene:$native_build/nativekit:$haxeon_dir/out"
if [[ "$(uname -s)" == "Darwin" ]]; then
    export DYLD_LIBRARY_PATH="$library_path${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
else
    export LD_LIBRARY_PATH="$library_path${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
hashlink=$("$haxeon_dir/scripts/hashlink-path.sh")
"$hashlink/hl" "$output" "$@"
echo "check-haxeon-runtime: executed MuJoCo simulation bindings"

#!/usr/bin/env bash
# Runs the simulation bindings against a SimKit build.
set -euo pipefail

module_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
simkit_dir=$(dirname "$module_dir")
haxeon_dir=${HAXEON_DIR:-"$simkit_dir/../../haxeon"}
native_build=${NKSIM_SHARED_BUILD_DIR:-"$simkit_dir/build"}
fixture="$module_dir/tests/haxeon"
output="$fixture/build/bindings.hl"

"$haxeon_dir/scripts/haxeon" build --compiler-only --quiet --project "$fixture/haxeon.toml" --output "$output"

library_path="$native_build/sim_core:$native_build/scenekit/scene:$native_build/nativekit:$haxeon_dir/out"
if [[ "$(uname -s)" == "Darwin" ]]; then
    export DYLD_LIBRARY_PATH="$library_path${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
else
    export LD_LIBRARY_PATH="$library_path${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
hashlink=$("$haxeon_dir/scripts/hashlink-path.sh")
status=0
"$hashlink/hl" "$output" || status=$?
if [[ $status -ne 42 ]]; then
    echo "check-haxeon-runtime: fixture failed with exit $status" >&2
    exit 1
fi
echo "check-haxeon-runtime: executed simulation bindings"

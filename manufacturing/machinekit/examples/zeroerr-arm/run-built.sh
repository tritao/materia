#!/usr/bin/env bash
set -euo pipefail
task_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../../.." && pwd)"
cd "$task_root"
export LD_LIBRARY_PATH="$task_root/haxeon/out:$task_root/manufacturing/machinekit/examples/zeroerr-arm/build/host/native/materia-cad:$task_root/manufacturing/machinekit/examples/zeroerr-arm/build/host/native/materia-collision-native${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$task_root/haxeon/out/sdk/bin/hl" manufacturing/machinekit/examples/zeroerr-arm/build/host/main.hl "$@"

#!/usr/bin/env bash
set -euo pipefail
router_repo=$(pwd -P)
router_output="$router_repo/build/sheet-router-work/sr11"
run_heavy() {
  if [[ -n "${MATERIA_HEAVY_RUN:-}" ]]; then
    "$MATERIA_HEAVY_RUN" "$@"
  else
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --mem|--need|--label|--slots|--margin) shift 2 ;;
        --) shift; break ;;
        *) break ;;
      esac
    done
    "$@"
  fi
}
mkdir -p "$router_output"
export HAXEON_COMPILER_SERVER=0
run_heavy --mem 3G --need 1G --label router-sheet-cam-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/camkit/tests/haxeon.toml
run_heavy --mem 6G --need 1G --label router-sheet-cabinet-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/machinekit/examples/sheet-router/haxeon.checks.toml --output "$router_output/checks.hl"
export LD_LIBRARY_PATH="$router_repo/haxeon/out:$router_repo/build/sheet-router-work/sr9/compact:$router_repo/manufacturing/stockkit/tests/build/host/native/stockkit${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for router_provider in "$router_repo/manufacturing/machinekit/tests/build/host/native"/*; do
  [[ ! -d "$router_provider" ]] || LD_LIBRARY_PATH+=":$router_provider"
done
# Reuse the SR9 core. Build it with sheet-scale/check.sh if this working directory was cleaned.
export LD_PRELOAD="$router_repo/build/sheet-router-work/sr9/compact/libstockkit_core.so"
run_heavy --mem 3G --need 1G --label router-sheet-cam-tests haxeon/out/sdk/bin/hl manufacturing/camkit/tests/build/host/main.hl --only SheetOperationsChecks,SheetLegacyChecks
run_heavy --mem 6G --need 1G --label router-sheet-cabinet-tests haxeon/out/sdk/bin/hl "$router_output/checks.hl" sheet-ops "$router_output/cabinet-validation.json"

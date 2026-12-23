#!/usr/bin/env bash
set -euo pipefail
router_repo=$(pwd -P)
router_output="$router_repo/build/sheet-router-work/sr8"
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
mkdir -p "$router_output" "$router_repo/build/sheet-router-work/sr13"
export HAXEON_COMPILER_SERVER=0
run_heavy --mem 6G --need 1G --label stock-components-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/stockkit/tests/core/haxeon.toml --output "$router_output/core.hl"
run_heavy --mem 6G --need 1G --label router-vacuum-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/machinekit/examples/sheet-router/haxeon.checks.toml --output "$router_output/vacuum.hl"
export LD_LIBRARY_PATH="$router_repo/haxeon/out:$router_repo/manufacturing/stockkit/tests/build/host/native/stockkit${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for router_provider in "$router_repo/manufacturing/machinekit/tests/build/host/native"/*; do
  [[ ! -d "$router_provider" ]] || LD_LIBRARY_PATH+=":$router_provider"
done
run_heavy --mem 3G --need 1G --label stock-components-native haxeon/out/sdk/bin/hl "$router_output/core.hl" --only StockComponentsChecks
run_heavy --mem 3G --need 1G --label router-vacuum-native haxeon/out/sdk/bin/hl "$router_output/vacuum.hl" --only SheetRouterVacuumChecks

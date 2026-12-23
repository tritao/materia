#!/usr/bin/env bash
set -euo pipefail
router_repo=$(pwd -P)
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
export HAXEON_COMPILER_SERVER=0
export LD_LIBRARY_PATH="$router_repo/haxeon/out:$router_repo/build/sheet-router-work/sr9/compact:$router_repo/manufacturing/stockkit/tests/build/host/native/stockkit${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for router_provider in "$router_repo/manufacturing/machinekit/tests/build/host/native"/*; do
 [[ ! -d "$router_provider" ]] || LD_LIBRARY_PATH+=":$router_provider"
done
export LD_PRELOAD="$router_repo/build/sheet-router-work/sr9/compact/libstockkit_core.so"
mkdir -p build/sheet-router-work/sr13
run_heavy --mem 6G --need 1G --label router-checks-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/machinekit/examples/sheet-router/haxeon.checks.toml --output build/sheet-router-work/sr13/checks.hl
for router_case in cutting sizing force-vacuum force-sheet; do
 if [[ "$router_case" == sizing ]]; then export SHEET_ROUTER_SIZING_OUTPUT=build/sheet-router-work/sr13/sizing; fi
 case "$router_case" in
   cutting) run_heavy --mem 6G --need 1G --label "router-$router_case-check" haxeon/out/sdk/bin/hl build/sheet-router-work/sr13/checks.hl cutting "build/sheet-router-work/sr13/$router_case.json" ;;
   sizing) run_heavy --mem 6G --need 1G --label "router-$router_case-check" haxeon/out/sdk/bin/hl build/sheet-router-work/sr13/checks.hl --only SheetRouterSizingChecks ;;
   force-vacuum) run_heavy --mem 6G --need 1G --label "router-$router_case-check" haxeon/out/sdk/bin/hl build/sheet-router-work/sr13/checks.hl --only SheetRouterVacuumChecks ;;
   force-sheet) run_heavy --mem 6G --need 1G --label "router-$router_case-check" haxeon/out/sdk/bin/hl build/sheet-router-work/sr13/checks.hl sheet-ops "build/sheet-router-work/sr13/$router_case.json" ;;
 esac
done

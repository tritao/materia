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
export LD_LIBRARY_PATH="$router_repo/haxeon/out:$router_repo/build/sheet-router-work/sr9/compact:$router_repo/stockkit/tests/build/host/native/stockkit${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for router_provider in "$router_repo/machinekit/tests/build/host/native"/*; do
 [[ ! -d "$router_provider" ]] || LD_LIBRARY_PATH+=":$router_provider"
done
export LD_PRELOAD="$router_repo/build/sheet-router-work/sr9/compact/libstockkit_core.so"
mkdir -p build/sheet-router-work/sr13
for router_case in cutting sizing force-vacuum force-sheet; do
 run_heavy --mem 6G --need 1G --label "router-$router_case-build" haxeon/scripts/haxeon build --compiler-only --project "machinekit/examples/sheet-router/haxeon.$router_case.json"
 if [[ "$router_case" == sizing ]]; then export SHEET_ROUTER_SIZING_OUTPUT=build/sheet-router-work/sr13/sizing; fi
 run_heavy --mem 6G --need 1G --label "router-$router_case-check" haxeon/out/sdk/bin/hl "build/sheet-router-work/sr13/$router_case/host/main.hl" "build/sheet-router-work/sr13/$router_case.json"
done

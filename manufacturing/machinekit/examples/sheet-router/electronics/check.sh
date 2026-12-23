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
run_heavy --mem 6G --need 1G --label router-electrical-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/machinekit/examples/sheet-router/haxeon.checks.toml --output build/sheet-router-work/sr17/checks.hl
router_libs="$router_repo/haxeon/out"
for router_provider in "$router_repo/manufacturing/machinekit/tests/build/host/native"/*; do
 [[ ! -d "$router_provider" ]] || router_libs+=":$router_provider"
done
run_heavy --mem 6G --need 1G --label router-electrical-export env LD_LIBRARY_PATH="$router_libs" haxeon/out/sdk/bin/hl build/sheet-router-work/sr17/checks.hl electrical build/sheet-router-work/sr17/model-channels.json
python3 manufacturing/machinekit/examples/sheet-router/electronics/schematic.py build/sheet-router-work/sr17/model-channels.json
python3 manufacturing/machinekit/examples/sheet-router/electronics/check.py

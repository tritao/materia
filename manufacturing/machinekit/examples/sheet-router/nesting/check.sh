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
mkdir -p build/sheet-router-work/sr12
run_heavy --mem 3G --need 1G --label router-sheet-nesting-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/camkit/tests/haxeon.toml
run_heavy --mem 3G --need 1G --label router-sheet-schema-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/manufacturingkit/tests/haxeon.toml
export LD_LIBRARY_PATH="$router_repo/haxeon/out${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for router_provider in "$router_repo/manufacturing/machinekit/tests/build/host/native"/*; do
  [[ ! -d "$router_provider" ]] || LD_LIBRARY_PATH+=":$router_provider"
done
run_heavy --mem 3G --need 1G --label router-sheet-nesting-tests env SHEET_NESTING_OUTPUT=build/sheet-router-work/sr12/nesting-validation.json haxeon/out/sdk/bin/hl manufacturing/camkit/tests/build/host/main.hl --only SheetNestingChecks
run_heavy --mem 3G --need 1G --label router-sheet-schema-tests haxeon/out/sdk/bin/hl manufacturing/manufacturingkit/tests/build/host/main.hl --only SheetCuttingTests

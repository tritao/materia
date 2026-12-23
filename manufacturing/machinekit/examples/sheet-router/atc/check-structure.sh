#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 ]]; then
  echo "Usage: $0 <retained-sr6-manifest-directory-with-y2600.json-and-y3150.json>" >&2
  exit 2
fi
router_repo=$(pwd -P)
router_inputs=$(realpath "$1")
router_output="$router_repo/build/sheet-router-work/sr7"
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
router_ccx=${SHEET_ROUTER_CCX:-"$router_repo/manufacturing/machinekit/examples/bench-mill/build/fem/tools/calculix/usr/bin/ccx"}
router_sampler=${SHEET_ROUTER_PLANNER_SAMPLE:-"$router_output/planner-sample"}
[[ -x "$router_sampler" && -x "$router_ccx" ]] || { echo "Run the ATC check first to install the pinned planner; existing CCX is required" >&2; exit 2; }
mkdir -p "$router_output"
export HAXEON_COMPILER_SERVER=0
run_heavy --mem 6G --need 1G --label router-atc-mass-build haxeon/scripts/haxeon build --compiler-only --project manufacturing/machinekit/examples/sheet-router/haxeon.checks.toml --output "$router_output/mass.hl"
export LD_LIBRARY_PATH="$router_repo/haxeon/out${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for router_provider in "$router_repo/manufacturing/machinekit/tests/build/host/native"/*; do
  [[ ! -d "$router_provider" ]] || LD_LIBRARY_PATH+=":$router_provider"
done
run_heavy --mem 3G --need 1G --label router-atc-mass haxeon/out/sdk/bin/hl "$router_output/mass.hl" --only SheetRouterAtcMass
export OPENBLAS_NUM_THREADS=1
export LD_LIBRARY_PATH="$(dirname "$router_ccx")/../lib/x86_64-linux-gnu"
run_heavy --mem 6G --need 1G --label router-atc-structure python3 manufacturing/machinekit/examples/sheet-router/atc/structural_check.py \
  --inputs "$router_inputs" --mass "$router_output" --fabrication manufacturing/machinekit/examples/sheet-router/fabrication \
  --ccx "$router_ccx" --sampler "$router_sampler" --output "$router_output/structural"

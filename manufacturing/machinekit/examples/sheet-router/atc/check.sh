#!/usr/bin/env bash
set -euo pipefail
router_repo=$(pwd -P)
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
router_sampler=${SHEET_ROUTER_PLANNER_SAMPLE:-"$router_output/planner-sample"}
mkdir -p "$router_output"
if [[ -z "${SHEET_ROUTER_PLANNER_SAMPLE:-}" ]]; then
  # Built from the source beside it, so its arguments always match what the checks pass.
  router_native="$router_repo/manufacturing/machinekit/tests/build/host/native"
  router_includes=("-I$router_repo/robotics/motionkit/native/include")
  while IFS= read -r router_header; do
    router_includes+=("-I$router_repo/$(dirname "$router_header")")
  done < <(git ls-files 'robotics/trajectorykit/*.h')
  run_heavy --mem 3G --need 1G --label router-atc-sampler "${CXX:-g++}" -std=c++17 -O2 "${router_includes[@]}" \
    manufacturing/machinekit/examples/sheet-router/fem/planner_sample.cpp -o "$router_sampler" \
    -L"$router_native/motionkit" -L"$router_native/trajectorykit" -lmotionkit_core -ltrajectory_core \
    -Wl,-rpath,"$router_native/motionkit:$router_native/trajectorykit"
fi
export HAXEON_COMPILER_SERVER=0
export SHEET_ROUTER_PLANNER_SAMPLE="$router_sampler"
run_heavy --mem 6G --need 1G --label router-atc-build haxeon/scripts/haxeon build --compiler-only \
  --project manufacturing/machinekit/examples/sheet-router/haxeon.checks.toml --output "$router_output/full.hl"
export LD_LIBRARY_PATH="$router_repo/haxeon/out${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
for router_provider in "$router_repo/manufacturing/machinekit/tests/build/host/native"/*; do
  [[ ! -d "$router_provider" ]] || LD_LIBRARY_PATH+=":$router_provider"
done
run_heavy --mem 3G --need 1G --label router-atc-policy haxeon/out/sdk/bin/hl "$router_output/full.hl" --only SheetRouterAtcChecks --policy-only
run_heavy --mem 5G --need 1G --label router-atc-clearance haxeon/out/sdk/bin/hl "$router_output/full.hl" --only SheetRouterAtcChecks --sequence-only

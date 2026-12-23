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
if [[ ! -x "$router_sampler" ]]; then
  [[ ! -e "$router_sampler" && ! -L "$router_sampler" ]] || { echo "Refusing to overwrite planner sampler" >&2; exit 2; }
  run_heavy --mem 3G --need 1G --label router-atc-sampler python3 - "${SHEET_ROUTER_ATC_ARCHIVE:?set SHEET_ROUTER_ATC_ARCHIVE to sr7-atc.tar.gz}" "$router_output" <<'PYTOOL'
import os,sys,tarfile,pathlib
root=pathlib.Path(sys.argv[2]);(root/'native').mkdir(exist_ok=True)
with tarfile.open(sys.argv[1],'r:gz') as archive:
    for name in ('planner-sample','native/libmotionkit_core.so.0','native/libtrajectory_core.so.0'):
        entry=archive.getmember('sr7-atc/'+name)
        if not entry.isfile():raise ValueError('Planner dependency is not a regular file')
        target=root/name
        if target.exists() or target.is_symlink():raise ValueError('Refusing to overwrite planner dependency')
        with target.open('xb') as out:out.write(archive.extractfile(entry).read())
        os.chmod(target,0o755)
PYTOOL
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

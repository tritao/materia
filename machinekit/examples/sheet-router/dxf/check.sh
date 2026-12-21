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
run_heavy --mem 3G --need 1G --label router-dxf-build haxeon/scripts/haxeon build --compiler-only --project cadkit/haxe/tests/dxf-import/haxeon.json
run_heavy --mem 3G --need 1G --label router-dxf-writer-build haxeon/scripts/haxeon build --compiler-only --project cadkit/haxe/tests/haxeon-drawing.json
export LD_LIBRARY_PATH="$router_repo/haxeon/out${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
run_heavy --mem 3G --need 1G --label router-dxf-tests haxeon/out/sdk/bin/hl build/sheet-router-work/sr10/host/main.hl
run_heavy --mem 3G --need 1G --label router-dxf-writer-tests haxeon/out/sdk/bin/hl cadkit/haxe/tests/build/drawing/host/main.hl

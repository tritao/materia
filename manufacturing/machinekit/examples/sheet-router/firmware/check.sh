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
python3 manufacturing/machinekit/examples/sheet-router/firmware/check.py
run_heavy --mem 3G --need 1G --label router-firmware-host env CARGO_TARGET_DIR="$router_repo/build/sheet-router-work/sr15/host" cargo test --offline --manifest-path robotics/robotkit/device_protocol/Cargo.toml --features std --lib router
run_heavy --mem 3G --need 1G --label router-g474-check env CARGO_TARGET_DIR="$router_repo/build/sheet-router-work/sr15/arm" cargo check --offline --manifest-path robotics/robotkit/device_protocol/boards/nucleo-g474re/Cargo.toml --target thumbv7em-none-eabihf

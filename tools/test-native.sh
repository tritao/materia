#!/usr/bin/env bash
# Configures, builds and runs the first-party native (ctest) suites of each kit, then `cargo test` for each
# first-party host Rust crate. Vendored code is not tested. Build trees go under build/native-tests/.
#
#   tools/test-native.sh                 # everything
#   tools/test-native.sh robotkit cargo  # only these entries (kit names below, or "cargo")
#   JOBS=4 tools/test-native.sh          # build parallelism (default: half the cores)
#   CLEAN=1 tools/test-native.sh         # delete each build tree after its run (keeps the logs)
#
# Exits non-zero when any configure, build, ctest run or cargo test fails; the summary lists each one.
set -uo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
out="$root/build/native-tests"
clean=${CLEAN:-0}
jobs=${JOBS:-$(( $(nproc) / 2 > 0 ? $(nproc) / 2 : 1 ))}
generator=()
command -v ninja >/dev/null 2>&1 && generator=(-G Ninja)

# name | source directory | extra configure arguments | ctest arguments
kits=(
  "cadkit|core/cadkit|-DCADKIT_BUILD_TESTS=ON|"
  "collisionkit|core/collisionkit/native|-DBUILD_TESTING=ON|"
  "motionkit|robotics/motionkit/native|-DBUILD_TESTING=ON|"
  "trajectorykit|robotics/trajectorykit/native|-DBUILD_TESTING=ON|"
  "stockkit|manufacturing/stockkit/native|-DBUILD_TESTING=ON|"
  "robotkit|robotics/robotkit|-DRK_BUILD_TESTS=ON|"
  "scenekit|core/scenekit|-DNK_BUILD_TESTS=ON|-L scene"
  "simkit|sim/simkit|-DNK_BUILD_TESTS=ON|-L sim"
  "sensorkit|robotics/sensorkit|-DNK_BUILD_TESTS=ON|-L sensor"
  "visionkit|robotics/visionkit/native|-DVK_BUILD_TESTS=ON|"
)

# Host crates only: the pendant firmware and the Nucleo board crate build for an embedded target
# (.cargo/config.toml) and have no host tests.
crates=(
  manufacturing/machinekit/cabinet_node
  manufacturing/machinekit/operator_link
  manufacturing/machinekit/pendant_core
  manufacturing/machinekit/pendant_virtual
  robotics/robotkit/device_protocol
  robotics/robotkit/device_virtual
)

wanted() {
  [[ ${#selection[@]} -eq 0 ]] && return 0
  local item
  for item in "${selection[@]}"; do [[ $item == "$1" ]] && return 0; done
  return 1
}

selection=("$@")
failures=()
passes=()
mkdir -p "$out"

for entry in "${kits[@]}"; do
  IFS='|' read -r name source configure ctest_args <<<"$entry"
  wanted "$name" || continue
  dir="$out/$name"
  log="$out/$name.log"
  echo "== $name ($source)"
  # shellcheck disable=SC2086
  if ! cmake -S "$root/$source" -B "$dir" "${generator[@]}" -DCMAKE_BUILD_TYPE=Debug $configure >"$log" 2>&1; then
    failures+=("$name: configure failed (see $log)")
    [[ $clean == 1 ]] && rm -rf "$dir"
    continue
  fi
  if ! cmake --build "$dir" --parallel "$jobs" >>"$log" 2>&1; then
    failures+=("$name: build failed (see $log)")
    [[ $clean == 1 ]] && rm -rf "$dir"
    continue
  fi
  # shellcheck disable=SC2086
  if ctest --test-dir "$dir" --output-on-failure --parallel "$jobs" $ctest_args >>"$log" 2>&1; then
    passes+=("$name: $(grep -E 'tests passed' "$log" | tail -1)")
  else
    failures+=("$name: $(grep -E 'tests passed|tests failed' "$log" | tail -1) (see $log)")
  fi
  [[ $clean == 1 ]] && rm -rf "$dir"
done

for crate in "${crates[@]}"; do
  wanted cargo || wanted "$crate" || continue
  name=${crate//\//-}
  log="$out/cargo-$name.log"
  echo "== cargo test ($crate)"
  if (cd "$root/$crate" && CARGO_TARGET_DIR="$out/cargo/$name" cargo test >"$log" 2>&1); then
    passes+=("cargo $crate: $(grep -E '^test result' "$log" | awk '{p+=$4; f+=$6} END {print p " passed, " f " failed"}')")
  else
    failures+=("cargo $crate: failed (see $log)")
  fi
  [[ $clean == 1 ]] && rm -rf "$out/cargo/$name"
done

echo
echo "Passed:"
for line in "${passes[@]}"; do echo "  $line"; done
if [[ ${#failures[@]} -gt 0 ]]; then
  echo "Failed:"
  for line in "${failures[@]}"; do echo "  $line"; done
  exit 1
fi

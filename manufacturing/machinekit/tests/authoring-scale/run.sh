#!/usr/bin/env bash
# Linux host runner. Build once, measure each size in a separate process.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
project=manufacturing/machinekit/tests/authoring-scale
host="$PWD/$project/build/host"
if [[ ${SKIP_BUILD:-0} != 1 ]]; then
  haxeon/scripts/haxeon build --project "$project" --diagnostic-format=short
fi
export LD_LIBRARY_PATH="$PWD/haxeon/out:$PWD/haxeon/out/sdk/bin:$(find "$host/native" -mindepth 1 -maxdepth 1 -type d | paste -sd:)${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
mode=()
while [[ ${1:-} == --local || ${1:-} == --replay ]]; do
  mode+=("$1")
  shift
done
if (( $# == 0 )); then set -- 100 1000; fi
for count in "$@"; do
  [[ $count =~ ^[0-9]+$ ]] || { echo "Usage: $0 [--local] [--replay] [count ...]" >&2; exit 2; }
  /usr/bin/time -f 'peak_rss_kib=%M elapsed_s=%e' stdbuf -oL haxeon/out/sdk/bin/hl "$host/main.hl" "$count" "${mode[@]}"
done

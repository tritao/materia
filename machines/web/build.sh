#!/usr/bin/env bash
# Compiles the pure-data 20-machine web configurator (`machines/web/haxeon.toml`)
# to Wasm-GC (`machines/web/site/configurator.wasm`) and verifies it end-to-end in Node V8.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
haxeon_bin="${HAXEON_BIN:-$repo/haxeon/scripts/haxeon}"
out="$here/site/configurator.wasm"

if [[ ! -x "$haxeon_bin" ]]; then
  echo "haxeon CLI not found at $haxeon_bin (set HAXEON_BIN or initialize the haxeon submodule)" >&2
  exit 1
fi

"$haxeon_bin" build --project "$here/haxeon.toml" --target wasm-gc --build-mode release --output build/configurator.wasm
[[ -f "$here/build/configurator.wasm" ]] || { echo "configurator.wasm was not generated" >&2; exit 1; }
cp "$here/build/configurator.wasm" "$out"

raw_bytes=$(stat -c %s "$out")
gzip_bytes=$(gzip -9c "$out" | wc -c)
echo "machines/web/site/configurator.wasm: ${raw_bytes} bytes raw, ${gzip_bytes} bytes gzipped"

node "$here/check.mjs" "$out"

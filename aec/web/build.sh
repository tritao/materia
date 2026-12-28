#!/usr/bin/env bash
# Compiles the pure-data AEC browser viewer & configurator (`aec/web/haxeon.toml`)
# to Wasm-GC release (`aec/web/dist/aec-web.wasm`) and copies static `site/` assets
# into `aec/web/dist/`. Zero C++, zero OCCT, zero npm build step.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
haxeon_bin="${HAXEON_BIN:-${HAXEON:-$repo/haxeon/scripts/haxeon}}"
dist_dir="$here/dist"
wasm_out="$dist_dir/aec-web.wasm"

if [[ ! -x "$haxeon_bin" ]]; then
  echo "haxeon CLI not found at $haxeon_bin (set HAXEON_BIN or HAXEON, or build the haxeon submodule)" >&2
  exit 1
fi

"$haxeon_bin" build --project "$here/haxeon.toml" --target wasm-gc --build-mode release --build-cache=off --output build/aec-web.wasm
[[ -f "$here/build/aec-web.wasm" ]] || { echo "aec-web.wasm was not generated" >&2; exit 1; }

mkdir -p "$dist_dir/shared"
cp "$here/build/aec-web.wasm" "$wasm_out"
cp "$repo/tools/web/shared/"*.js "$dist_dir/shared/"
cp "$here/site/index.html" "$here/site/style.css" "$dist_dir/"
for js in "$here/site/"*.js; do
  sed 's|\.\./\.\./\.\./tools/web/shared/|./shared/|g' "$js" > "$dist_dir/$(basename "$js")"
done
if grep -rn 'tools/web/shared/' "$dist_dir"/*.js; then
  echo "Unrewritten shared JS import left in $dist_dir" >&2
  exit 1
fi

raw_bytes=$(stat -c %s "$wasm_out")
gz_bytes=$(gzip -9c "$wasm_out" | wc -c)
echo "aec/web/dist/aec-web.wasm: ${raw_bytes} bytes raw, ${gz_bytes} bytes gzipped"

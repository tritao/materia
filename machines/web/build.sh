#!/usr/bin/env bash
# Compiles BOTH:
#   1. The pure-data 20-machine web configurator (`machines/web/haxeon.toml`)
#      to Wasm-GC (`machines/web/site/configurator.wasm`), and
#   2. Vendored elalish/manifold v3.5.5 + `manifold_feature_graph.cpp` (zero OCCT)
#      to wasm32 (`machines/web/site/manifold-preview.wasm`),
# then verifies both end-to-end in Node V8 across all 20 machines.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
haxeon_bin="${HAXEON_BIN:-$repo/haxeon/scripts/haxeon}"
cfg_out="$here/site/configurator.wasm"
manifold_out="$here/site/manifold-preview.wasm"

if [[ ! -x "$haxeon_bin" ]]; then
  echo "haxeon CLI not found at $haxeon_bin (set HAXEON_BIN or initialize the haxeon submodule)" >&2
  exit 1
fi

# 1. Build Wasm-GC configurator
"$haxeon_bin" build --project "$here/haxeon.toml" --target wasm-gc --build-mode release --output build/configurator.wasm
[[ -f "$here/build/configurator.wasm" ]] || { echo "configurator.wasm was not generated" >&2; exit 1; }
cp "$here/build/configurator.wasm" "$cfg_out"

# 2. Discover wasm32 C++17 toolchain (zig c++ or wasi-sdk clang++)
resolve_wasm_cxx() {
  if [[ -n "${WASM_CXX:-}" ]]; then
    echo "$WASM_CXX"
    return 0
  fi
  if [[ -n "${ZIG_BIN:-}" && -x "$ZIG_BIN" ]]; then
    echo "zig:$ZIG_BIN"
    return 0
  fi
  if command -v zig >/dev/null 2>&1; then
    echo "zig:$(command -v zig)"
    return 0
  fi
  if [[ -n "${WASI_SDK_PATH:-}" && -x "$WASI_SDK_PATH/bin/clang++" ]]; then
    echo "wasi:$WASI_SDK_PATH"
    return 0
  fi
  for candidate in \
    "$repo/haxeon/.tools/zig/zig" \
    "$HOME/.local/zig/zig" \
    "$HOME/dev/ghostling/.tools"/zig-*/zig \
    "/opt/wasi-sdk" \
    "/usr/share/wasi-sdk"; do
    if [[ -x "$candidate" && "$(basename "$candidate")" == "zig" ]]; then
      echo "zig:$candidate"
      return 0
    elif [[ -x "$candidate/bin/clang++" ]]; then
      echo "wasi:$candidate"
      return 0
    fi
  done
  return 1
}

wasm_tc=$(resolve_wasm_cxx || true)
if [[ -z "$wasm_tc" ]]; then
  echo "No wasm32-wasi C++17 toolchain found (install zig or wasi-sdk, or set ZIG_BIN / WASI_SDK_PATH)" >&2
  exit 1
fi

# Compile core/cadkit/core/src/feature_graph_common.cpp and manifold_feature_graph.cpp
# directly (zero OCCT headers, zero duplicated validator/shim).
manifold_sources=(
  "$here/wasm/manifold_web_entry.cpp"
  "$repo/core/cadkit/core/src/feature_graph_common.cpp"
  "$repo/core/cadkit/core/src/manifold_feature_graph.cpp"
  "$repo/core/cadkit/vendor/manifold/src/boolean3.cpp"
  "$repo/core/cadkit/vendor/manifold/src/boolean_result.cpp"
  "$repo/core/cadkit/vendor/manifold/src/constructors.cpp"
  "$repo/core/cadkit/vendor/manifold/src/csg_tree.cpp"
  "$repo/core/cadkit/vendor/manifold/src/edge_op.cpp"
  "$repo/core/cadkit/vendor/manifold/src/execution_impl.cpp"
  "$repo/core/cadkit/vendor/manifold/src/face_op.cpp"
  "$repo/core/cadkit/vendor/manifold/src/impl.cpp"
  "$repo/core/cadkit/vendor/manifold/src/manifold.cpp"
  "$repo/core/cadkit/vendor/manifold/src/minkowski.cpp"
  "$repo/core/cadkit/vendor/manifold/src/polygon.cpp"
  "$repo/core/cadkit/vendor/manifold/src/properties.cpp"
  "$repo/core/cadkit/vendor/manifold/src/quickhull.cpp"
  "$repo/core/cadkit/vendor/manifold/src/sdf.cpp"
  "$repo/core/cadkit/vendor/manifold/src/smoothing.cpp"
  "$repo/core/cadkit/vendor/manifold/src/sort.cpp"
  "$repo/core/cadkit/vendor/manifold/src/subdivision.cpp"
  "$repo/core/cadkit/vendor/manifold/src/tree2d.cpp"
)

common_flags=(
  -std=c++17 -Oz -DNDEBUG
  -fno-exceptions -fno-rtti -ffp-contract=off
  -DMANIFOLD_PAR=-1 -DMANIFOLD_NO_IOSTREAM -DMANIFOLD_NO_FILESYSTEM
  -DCADKIT_MANIFOLD_NO_C_API
  "-I$here/wasm/shim"
  "-I$repo/core/cadkit/core/include"
  "-I$repo/core/cadkit/core/src"
  "-I$repo/core/cadkit/vendor/manifold/include"
  "-I$repo/core/cadkit/vendor/manifold/src"
  -w
  -Wl,--strip-all -Wl,--gc-sections
)

if [[ "$wasm_tc" == zig:* ]]; then
  zig_bin="${wasm_tc#zig:}"
  "$zig_bin" c++ -target wasm32-wasi -mexec-model=reactor \
    "${common_flags[@]}" "${manifold_sources[@]}" -o "$manifold_out"
elif [[ "$wasm_tc" == wasi:* ]]; then
  wasi_sdk="${wasm_tc#wasi:}"
  "$wasi_sdk/bin/clang++" --target=wasm32-wasi --sysroot="$wasi_sdk/share/wasi-sysroot" \
    -mexec-model=reactor "${common_flags[@]}" "${manifold_sources[@]}" -o "$manifold_out"
else
  # Custom WASM_CXX command
  $wasm_tc "${common_flags[@]}" "${manifold_sources[@]}" -o "$manifold_out"
fi

[[ -f "$manifold_out" ]] || { echo "manifold-preview.wasm was not generated" >&2; exit 1; }

cfg_raw=$(stat -c %s "$cfg_out")
cfg_gz=$(gzip -9c "$cfg_out" | wc -c)
mf_raw=$(stat -c %s "$manifold_out")
mf_gz=$(gzip -9c "$manifold_out" | wc -c)

dist_dir="$here/dist"
mkdir -p "$dist_dir/shared"
cp "$cfg_out" "$manifold_out" "$dist_dir/"
cp "$repo/tools/web/shared/"*.js "$dist_dir/shared/"
cp "$here/site/index.html" "$here/site/style.css" "$dist_dir/"
for js in "$here/site/"*.js; do
  sed 's|\.\./\.\./\.\./tools/web/shared/|./shared/|g' "$js" > "$dist_dir/$(basename "$js")"
done
if grep -rn 'tools/web/shared/' "$dist_dir"/*.js; then
  echo "Unrewritten shared JS import left in $dist_dir" >&2
  exit 1
fi

echo "machines/web/site/configurator.wasm:     ${cfg_raw} bytes raw, ${cfg_gz} bytes gzipped"
echo "machines/web/site/manifold-preview.wasm: ${mf_raw} bytes raw, ${mf_gz} bytes gzipped"

node "$here/check.mjs" "$cfg_out" "$manifold_out"

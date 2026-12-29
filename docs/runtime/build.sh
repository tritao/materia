#!/usr/bin/env bash
# Compiles the docs runtime (src/DocsRuntime.hx with CncKit and ToolpathKit) to Wasm GC for the site's
# live widgets. The result is committed as docs-runtime.wasm with docs-runtime.inputs, a hash of what it was
# built from (inputs.py), because the site's own build has no Haxe toolchain. Run after changing the runtime,
# those kits or the Haxeon pin; CI fails while the hash is stale.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
haxeon="$repo/haxeon"
out="$here/build"
mkdir -p "$out"
# The compiler runs as HashLink bytecode, built once per content of its sources.
compiler=$("$haxeon/scripts/haxeon" dev tool-path compiler.driver.CompilerMain)
hashlink=$("$haxeon/scripts/hashlink-path.sh")
scoped_kits=("materia.cnc=$repo/manufacturing/cnc/src" "materia.toolpath=$repo/manufacturing/toolpath/src")
# RobotKit's model is reached through its imports alone; its runtime needs the native core, which the docs
# runtime does not link.
libraries=("$repo/robotics/trajectory/src")
scoped_libraries=(
	"materia=$repo/core/project/src"
	"materia.robot=$repo/robotics/robot/core/src"
	"materia.spatial=$repo/core/spatial/src"
	"materia.collision=$repo/core/collision/src"
)
sources=("$here/src/DocsRuntime.hx")
for entry in "${scoped_kits[@]}"; do
	kit="${entry#*=}"
	while IFS= read -r file; do sources+=("$file"); done < <(find "$kit" -name '*.hx' | sort)
done
roots=(--root="$here/src")
escaping=()
for entry in "${scoped_kits[@]}" "${scoped_libraries[@]}"; do
	roots+=(--package-root="$entry")
	escaping+=(--escaping-closures="${entry#*=}")
done
for kit in "${libraries[@]}"; do
	roots+=(--root="$kit")
	escaping+=(--escaping-closures="$kit")
done
rm -f "$out/docs-runtime.wasm"
# The kit manifests default to escaping closure parameters; a direct compiler run is borrowed unless told otherwise.
(cd "$haxeon" && LD_LIBRARY_PATH="$haxeon/out${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
	HAXEON_WASM_LEGACY_EXCEPTIONS=1 \
	"$hashlink/hl" "$compiler" --target=wasm-gc --output="$out/docs-runtime.wasm" --entry=DocsRuntime \
	"${escaping[@]}" \
	"${roots[@]}" "${sources[@]}") | grep -vE '^(loading|compiler|driver) ' || true
[[ -f "$out/docs-runtime.wasm" ]] || { echo "docs runtime did not compile" >&2; exit 1; }
cp "$out/docs-runtime.wasm" "$here/docs-runtime.wasm"
python3 "$here/inputs.py" > "$here/docs-runtime.inputs"
node --experimental-strip-types "$here/check.mjs"
echo "docs-runtime.wasm: $(stat -c %s "$here/docs-runtime.wasm") bytes, $(gzip -9c "$here/docs-runtime.wasm" | wc -c) gzipped"

#!/usr/bin/env bash
# Compiles the Moonraker client for the browser. `haxeon build` has no wasm32 provider for the native packages, so the
# manifest's packages reach the compiler as they do for the editor's browser guest (app/web/build.sh).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../../.." && pwd)
haxeon="$root/haxeon"
out="$here/build"
mkdir -p "$out"
rm -f "$out/client.wasm"
compiler=$("$haxeon/scripts/haxeon" dev tool-path compiler.driver.CompilerMain)
hashlink=$("$haxeon/scripts/hashlink-path.sh")
python3 "$root/tools/web/guest-arguments.py" "$here/haxeon.toml" --generated="$out/generated" > "$out/guest-arguments.txt"
mapfile -t arguments < "$out/guest-arguments.txt"
(cd "$haxeon" && LD_LIBRARY_PATH="$haxeon/out${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
	"$hashlink/hl" "$compiler" --target=wasm32 --entry=MoonrakerWebCompile --output="$out/client.wasm" \
	"${arguments[@]}") > "$out/compile.log" 2>&1 || true
if [[ ! -f "$out/client.wasm" ]]; then
	grep -vE '^(loading|compiler|driver) ' "$out/compile.log" | tail -20 >&2
	exit 1
fi
echo "Moonraker web client compiled"

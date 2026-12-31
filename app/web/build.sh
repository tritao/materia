#!/usr/bin/env bash
# Builds the reference editor for the browser into app/build/web/site.
#
#   1. Compiles the editor to a Haxeon guest module (entry app.desktop.MainWeb), wasm-gc by default or
#      wasm32 with MATERIA_WEB_TARGET=wasm32, against the same portable FFI interfaces as desktop.
#      Uses --build-mode=release by default (set MATERIA_WEB_BUILD_MODE=development to keep Wasm
#      name and live-patch custom sections).
#   2. Links the Emscripten host, Haxeon's SDK web host with the native kits, and exports every C
#      function the guest imports from those libraries.
#   3. Assembles the page, both modules and the fonts.
#
# Serve the result over HTTP: python3 -m http.server --directory app/build/web/site 8080
set -euo pipefail

app_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
materia_dir=$(dirname "$app_dir")
haxeon_dir=${HAXEON_DIR:-"$materia_dir/haxeon"}
emsdk_dir=${EMSDK_DIR:-"$materia_dir/haxeon/vendor/nativekit/.tools/emsdk"}
build_dir=${MATERIA_WEB_BUILD_DIR:-"$app_dir/build/web"}
build_type=${CMAKE_BUILD_TYPE:-Release}
# wasm-gc keeps Haxe values as Wasm GC objects and uses Emscripten's native growable linear memory (contract v2);
# wasm32 keeps them in a fixed partitioned linear memory with Haxeon's own collector and NativeKit's host allocator
# (contract v1), needing no Wasm GC support at several times the frame cost.
guest_target=${MATERIA_WEB_TARGET:-wasm-gc}
guest_build_mode=${MATERIA_WEB_BUILD_MODE:-release}
if [[ "$guest_build_mode" != "release" && "$guest_build_mode" != "development" ]]; then
	echo "build.sh: unsupported MATERIA_WEB_BUILD_MODE=$guest_build_mode (expected release or development)" >&2
	exit 2
fi
site_dir="$build_dir/site"
guest="$build_dir/materia_guest.wasm"

page_size=65536
if [[ "$guest_target" == "wasm-gc" ]]; then
	memory_mode="host-managed"
	initial_memory=${MATERIA_WEB_INITIAL_MEMORY_BYTES:-16777216}
	max_memory=${MATERIA_WEB_MAXIMUM_MEMORY_BYTES:-0}
	if (( initial_memory <= 0 || initial_memory % page_size != 0 || max_memory < 0 || max_memory % page_size != 0 || (max_memory > 0 && max_memory < initial_memory) )); then
		echo "build.sh: initial/maximum memory sizes must be 64 KiB multiples (maximum 0 or >= initial)" >&2
		exit 2
	fi
elif [[ "$guest_target" == "wasm32" ]]; then
	memory_mode="partitioned"
	# Linear memory: the Emscripten host heap ends at host_limit and the guest's
	# managed heap fills the rest. Both sides must agree, so both are derived here.
	# A scene with a CAD part, a worker and a stock simulation peaks near 240 MB of host heap while it simulates.
	host_limit=${MATERIA_WEB_HOST_HEAP_BYTES:-402653184}
	memory_size=${MATERIA_WEB_MEMORY_BYTES:-805306368}
	if (( host_limit <= 0 || host_limit % page_size != 0 || memory_size % page_size != 0 || host_limit >= memory_size )); then
		echo "build.sh: memory sizes must be 64 KiB multiples with the host heap below the total" >&2
		exit 2
	fi
else
	echo "build.sh: unsupported MATERIA_WEB_TARGET=$guest_target (expected wasm-gc or wasm32)" >&2
	exit 2
fi

emsdk_env=""
if [[ -f "$emsdk_dir/emsdk_env.sh" ]]; then
	emsdk_env="$emsdk_dir/emsdk_env.sh"
elif [[ -n "${EMSDK:-}" && -f "$EMSDK/emsdk_env.sh" ]]; then
	emsdk_env="$EMSDK/emsdk_env.sh"
elif ! command -v emcmake >/dev/null 2>&1; then
	echo "build.sh: Emscripten is not installed; run haxeon/vendor/nativekit/tools/setup-web.sh or set EMSDK_DIR" >&2
	exit 1
fi
hashlink_dir=$("$haxeon_dir/scripts/hashlink-path.sh")
if [[ ! -x "$hashlink_dir/hl" ]]; then
	echo "build.sh: the checkout HashLink VM is missing; run haxeon/scripts/build-native.sh" >&2
	exit 1
fi
mkdir -p "$build_dir" "$site_dir/assets"
echo "== Downloadable examples"
if [[ -n "${MATERIA_WEB_EXAMPLES_DIR:-}" ]]; then
  [[ -f "$MATERIA_WEB_EXAMPLES_DIR/catalog.json" ]] || { echo "Missing examples catalog" >&2; exit 1; }
  mkdir -p "$site_dir/examples"
  cp -a "$MATERIA_WEB_EXAMPLES_DIR/." "$site_dir/examples/"
else
  "$app_dir/web/build-examples.sh" "$site_dir/examples"
fi

echo "== Haxeon $guest_target guest ($memory_mode, $guest_build_mode)"
contract="$build_dir/memory_contract.json"
if [[ "$memory_mode" == "host-managed" ]]; then
cat > "$contract" <<JSON
{
  "name": "nativekit-haxeon-linear-memory",
  "version": 2,
  "address_model": "wasm32",
  "page_size": $page_size,
  "host_base": 0,
  "host_limit": 0,
  "guest_base": 0,
  "guest_limit": 0,
  "memory_size": $max_memory
}
JSON
else
cat > "$contract" <<JSON
{
  "name": "nativekit-haxeon-linear-memory",
  "version": 1,
  "address_model": "wasm32",
  "page_size": $page_size,
  "host_base": 0,
  "host_limit": $host_limit,
  "guest_base": $host_limit,
  "guest_limit": $memory_size,
  "memory_size": $memory_size
}
JSON
fi
# The compiler runs as HashLink bytecode, built once per content of its sources.
compiler=$("$haxeon_dir/scripts/haxeon" dev tool-path compiler.driver.CompilerMain)
# The pendant's firmware core is Rust with no wasm32 build yet; Main registers its drivers only off wasm.
python3 "$materia_dir/tools/web/guest-arguments.py" "$app_dir/haxeon.toml" \
	--generated="$build_dir/generated" --omit=app-extensions --omit=materia-machine-pendant-native > "$build_dir/guest-arguments.txt"
guest_arguments=()
while IFS= read -r argument; do
  [[ "$argument" == "$app_dir/src/PreparationWorkerMain.hx" ]] || guest_arguments+=("$argument")
done < "$build_dir/guest-arguments.txt"
# The page's own services (materia.js), which only the browser guest imports.
guest_arguments+=("--ffi-interface=$app_dir/web/MateriaWebFiles.hxi")
(cd "$haxeon_dir" && LD_LIBRARY_PATH="$haxeon_dir/out:$hashlink_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
	HAXEON_WASM_LEGACY_EXCEPTIONS=1 \
	"$hashlink_dir/hl" "$compiler" --target="$guest_target" --build-mode="$guest_build_mode" --output="$guest" --entry=app.desktop.MainWeb \
	--export=haxeon.platform.app.BrowserHost.tick \
	--wasm-import-memory --wasm-memory-contract="$contract" \
	"${guest_arguments[@]}") > "$build_dir/guest-compile.log" 2>&1 || true
grep -E '^compiled' "$build_dir/guest-compile.log" || true
if [[ ! -f "$guest" || "$guest" -ot "$contract" ]]; then
	grep -vE '^(loading|compiler|driver) ' "$build_dir/guest-compile.log" | tail -20 >&2
	echo "build.sh: the guest did not compile; see $build_dir/guest-compile.log" >&2
	exit 1
fi

echo "== Preparation worker guest ($guest_build_mode)"
# Resolve only the portable entry and its dependencies; never root the editor's exposed entry points.
worker_arguments=()
for argument in "${guest_arguments[@]}"; do
  [[ "$argument" == --* && "$argument" != "--ffi-interface=$app_dir/web/MateriaPreparation.hxi" && "$argument" != "--ffi-interface=$app_dir/web/MateriaWebFiles.hxi" ]] && worker_arguments+=("$argument")
done
worker_memory_args=()
if [[ "$guest_target" == "wasm32" ]]; then
  worker_memory_args+=(--wasm-import-memory)
fi
worker_guest="$build_dir/materia_preparation.wasm"
(cd "$haxeon_dir" && LD_LIBRARY_PATH="$haxeon_dir/out:$hashlink_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
  HAXEON_WASM_LEGACY_EXCEPTIONS=1 \
  "$hashlink_dir/hl" "$compiler" --target="$guest_target" --build-mode="$guest_build_mode" --output="$worker_guest" \
  --entry=app.desktop.PreparationWorkerMain "${worker_memory_args[@]}" \
  "${worker_arguments[@]}" --ffi-interface="$app_dir/web/MateriaPreparation.hxi" \
  "$app_dir/src/PreparationWorkerMain.hx") > "$build_dir/worker-compile.log" 2>&1
[[ -f "$worker_guest" ]] || { tail -20 "$build_dir/worker-compile.log" >&2; exit 1; }
node "$app_dir/web/tools/check-preparation-imports.js" "$worker_guest"

echo "== Emscripten host ($memory_mode)"
# Export the guest's imports from the libraries the host links; haxeon-host.js
# gives the guest's remaining imports stubs that throw when called.
exports="$build_dir/exports.json"
node - "$guest" "$exports" "$memory_mode" <<'NODE'
const fs = require("fs");
const [guestPath, exportsPath, memoryMode] = process.argv.slice(2);
const linked = new Set(["nativekit", "nativekit_gpu", "nativekit_canvas", "nativekit_image", "nativekit_ui", "nativekit_scene", "nativekit_scene_render",
  "nativekit_sim_core", "nativekit_sim_mujoco", "nativekit_sensor_sim", "robotkit_runtime", "animkit_core", "stockkit_core", "motionkit_core", "trajectory_core", "kinematicskit_core",
  "collisionkit_core"]);
// CadKit links only with a browser build of OCCT (MATERIA_WEB_OCCT_DIR); otherwise it stays unavailable.
if (process.env.MATERIA_WEB_OCCT_DIR) linked.add("cadkit-core");
const module = new WebAssembly.Module(fs.readFileSync(guestPath));
// haxeon-host.js allocates with malloc/free for FFI scratch (wasm-gc host-managed) and host errors (runtime.wasm.HostError).
// haxeon-host.js reads the memory contract through the SDK host's haxeon_memory_contract_* exports.
const names = new Set(["_main", "_malloc", "_free", "_nk_last_error", "_nkgpu_last_error", "_haxeon_memory_contract_status",
  "_haxeon_memory_contract_version", "_haxeon_memory_contract_page_size",
  "_haxeon_memory_contract_host_base", "_haxeon_memory_contract_host_limit",
  "_haxeon_memory_contract_guest_base", "_haxeon_memory_contract_guest_limit",
  "_haxeon_memory_contract_memory_size"]);
if (memoryMode === "partitioned") names.add("_nk_wasm_host_allocator_statistic");
for (const entry of WebAssembly.Module.imports(module))
  if (entry.kind === "function" && linked.has(entry.module)) names.add("_" + entry.name);
fs.writeFileSync(exportsPath, JSON.stringify([...names].sort()));
NODE
# MuJoCo and RobotKit fetch dependencies with FetchContent. Reuse sources desktop SimKit and RobotKit builds already
# fetched (this checkout's or, from a worktree, the main checkout's), or MATERIA_WEB_DEPS; otherwise CMake downloads
# them. The first directory holding a dependency wins.
deps_args=()
declare -A deps_seen=()
main_checkout=$(cd "$(git -C "$materia_dir" rev-parse --git-common-dir)/.." && pwd)
for deps_dir in "${MATERIA_WEB_DEPS:-}" "$materia_dir"/{sim/sim,robotics/robot}/build/_deps "$main_checkout"/{sim/sim,robotics/robot}/build/_deps; do
	[[ -n "$deps_dir" && -d "$deps_dir" ]] || continue
	for source in "$deps_dir"/*-src; do
		[[ -d "$source" ]] || continue
		name=$(basename "$source" -src)
		[[ -z "${deps_seen[$name]:-}" ]] || continue
		deps_seen[$name]=1
		deps_args+=("-DFETCHCONTENT_SOURCE_DIR_${name^^}=$source")
	done
done
if [[ -n "$emsdk_env" ]]; then
	source "$emsdk_env" >/dev/null 2>&1
fi
memory_cmake_args=(-DHAXEON_WEB_MEMORY_MODE="$memory_mode")
if [[ "$memory_mode" == "host-managed" ]]; then
	memory_cmake_args+=(-DHAXEON_WEB_INITIAL_MEMORY="$initial_memory" -DHAXEON_WEB_MAXIMUM_MEMORY="$max_memory")
else
	memory_cmake_args+=(-DNK_WASM_HOST_HEAP_LIMIT="$host_limit" -DHAXEON_WEB_MEMORY_SIZE="$memory_size")
fi
emcmake cmake -S "$app_dir/web" -B "$build_dir/host" -G Ninja -DCMAKE_BUILD_TYPE="$build_type" \
	-DMATERIA_WEB_GUEST_WASM="$guest" -DMATERIA_WEB_EXPORTS_FILE="$exports" \
	"${memory_cmake_args[@]}" \
	-DMATERIA_WEB_OCCT_DIR="${MATERIA_WEB_OCCT_DIR:-}" "${deps_args[@]}" >/dev/null
cmake --build "$build_dir/host" --target materia_web
# Instantiation stops at the first mismatched import; report them all here.
node "$app_dir/web/tools/check-imports.js" "$guest" "$build_dir/host/host/host.wasm" "$build_dir/host/host/host.js"

echo "== Site"
mkdir -p "$site_dir/host"
cp "$build_dir/host/host/host.js" "$build_dir/host/host/host.wasm" "$site_dir/host/"
cp "$guest" "$guest.build-id" "$site_dir/"
cp "$worker_guest" "$worker_guest.build-id" "$app_dir/web/preparation-worker.js" "$site_dir/"
cp "$app_dir/web/index.html" "$app_dir/web/materia.js" "$app_dir/web/examples.js" "$haxeon_dir/stdlib/runtime/wasm/haxeon-host.js" "$site_dir/"
fonts="$materia_dir/haxeon/vendor/nativekit/modules/canvas/vendor/skribidi/example/data"
cp "$fonts/IBMPlexSans-Regular.ttf" "$fonts/NotoEmoji-Regular.ttf" "$site_dir/assets/"
echo "Built $site_dir"
echo "Serve it with: python3 -m http.server --directory \"$site_dir\" 8080"

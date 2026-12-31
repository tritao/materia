# Browser build

The reference editor also runs in the browser as two WebAssembly modules that
share one linear memory:

- **Guest**, `materia_guest.wasm`: the editor itself, compiled by Haxeon from
  `app.desktop.MainWeb` (see [Guest target](#guest-target)).
- **Host**, `host/host.{js,wasm}`: Haxeon's SDK web host
  (`haxeon_add_web_host`, `haxeon/cmake/sdk/HaxeonWebHost.cmake`), an Emscripten
  executable linking NativeKit, UIKit, SceneKit, SimKit with MuJoCo, RobotKit's
  runtime and, when given OCCT, CadKit. It provides WebGL2, input, fonts and the
  C functions the guest imports, and its `haxeon_memory_contract_*` exports
  describe the memory contract.

`materia.js` loads both through `haxeon-host.js` (`HaxeonWasmHost.instantiateEmscripten`
and `emscriptenContract`), which checks that they agree on the
[memory contract](../../haxeon/vendor/nativekit/docs/wasm-host-memory.md), starts the
editor (`app.desktop.MainWeb.main`, on Haxeon's shared app loop) and, from each
`requestAnimationFrame`, runs the loop's frame (`haxeon.platform.BrowserHost.tick`)
and the editor's own work (`app.desktop.MainWeb.tick`).

## Build and run

```sh
./haxeon/vendor/nativekit/tools/setup-web.sh          # once: installs Emscripten
./app/web/build.sh                      # about 2 minutes from clean
python3 -m http.server --directory app/build/web/site 8080
```

### CadKit and OCCT

CadKit links when `MATERIA_WEB_OCCT_DIR` names an Emscripten install of the
pinned OCCT source (`cad/third_party/occt`); without it CadKit stays
unavailable. OCCT takes long to build, so build it once into a shared prefix,
with the toolkits CadKit uses, static, and with `-fwasm-exceptions` like the
rest of the host. `-UOCC_CONVERT_SIGNALS` drops OCCT's conversion of signals to
exceptions, which the browser has no signals for: it puts a `setjmp` inside
every guarded `try`, and LLVM emits invalid Wasm for that mix under Wasm
exceptions (V8: "br_table: label arity inconsistent").

```sh
source haxeon/vendor/nativekit/.tools/emsdk/emsdk_env.sh
emcmake cmake -S cad/third_party/occt -B <build> -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=<prefix> \
  "-DCMAKE_CXX_FLAGS=-fwasm-exceptions -UOCC_CONVERT_SIGNALS" \
  "-DCMAKE_C_FLAGS=-fwasm-exceptions -UOCC_CONVERT_SIGNALS" \
  -DBUILD_LIBRARY_TYPE=Static -DUSE_FREETYPE=OFF -DUSE_OPENGL=OFF -DUSE_GLES2=OFF \
  -DUSE_XLIB=OFF -DUSE_TK=OFF -DUSE_TCL=OFF -DUSE_TBB=OFF -DBUILD_DOC_Overview=OFF \
  -DBUILD_RESOURCES=OFF -DBUILD_MODULE_ApplicationFramework=OFF \
  -DBUILD_MODULE_DataExchange=OFF -DBUILD_MODULE_Draw=OFF \
  -DBUILD_MODULE_Visualization=OFF -DBUILD_MODULE_FoundationClasses=OFF \
  -DBUILD_MODULE_ModelingData=OFF -DBUILD_MODULE_ModelingAlgorithms=OFF \
  "-DBUILD_ADDITIONAL_TOOLKITS=TKBO;TKDE;TKDESTEP;TKFillet;TKOffset;TKMesh;TKPrim;TKTopAlgo;TKXSBase"
ninja -C <build> -j8 && cmake --install <build>
MATERIA_WEB_OCCT_DIR=<prefix> ./app/web/build.sh
```

The toolkit list is the one `cad/CMakeLists.txt` builds for the desktop.

`app/web/test.sh` opens the page in headless Chrome and checks that the editor
starts and draws. `--click X,Y` clicks after startup and `--screenshot PATH`
saves the result.

`app/web/test.sh --tour` walks through the edits people make most (an empty
scene, adding rectangles from the Add menu, undo and redo, typing a position
into the inspector, delete, the 3D view), turns each built-in workbench off and
on, types commands into the palette, and checks the editor's state after each
step. It then opens a building: it exercises the LGS workbench, changes a level's
height, and saves and reopens the HXON. A building variant opens together with its base
and overlays from dropped files, a dropped folder, **Open folder...** and **Open**, and
saving it changes only its own file. The House template also opens when the
build links CadKit, which makes its solids; without it, the tour checks that the
editor says why it cannot. Controls are found by style key or accessibility label through
`window.materia.inspect()`, which prints `app.desktop.MainWeb.report` as a
`materia-report` console line, so the tour survives layout changes. Run it
against both guest targets:

```sh
./app/web/build.sh && ./app/web/test.sh --tour
MATERIA_WEB_TARGET=wasm32 ./app/web/build.sh && ./app/web/test.sh --tour
```

CI builds the wasm-gc editor and runs the first two on every push to main
(`.github/workflows/web.yml`), without the downloadable examples: their exporter
needs OCCT to build, so CI only type-checks it. Run `--missions` and `--examples`
here when a change concerns them.

## Guest target

`build.sh` compiles the guest with Haxeon's `wasm-gc` backend, which keeps Haxe
values as Wasm GC objects collected by the browser. It uses Haxeon's
**host-managed** memory contract (v2): Emscripten's own native allocator manages
a growable linear memory starting at 16 MiB (`-sALLOW_MEMORY_GROWTH=1`), without
`NativeKit::wasm_host_allocator`, and only FFI scratch buffers and host-owned
byte regions cross linear memory. It needs Wasm GC: Chrome 119, Firefox 120 or
Safari 18.2 and later.

`MATERIA_WEB_TARGET=wasm32` builds the linear-memory backend instead, which
keeps Haxe values in a fixed partitioned linear memory (contract v1, with
`NativeKit::wasm_host_allocator` below the guest heap) with Haxeon's own
collector and runs where Wasm GC does not.

Both guest modules (`materia_guest.wasm` and `materia_preparation.wasm`) default
to `--build-mode=release`, omitting development `name`, `haxeon.patch` and
`haxeon.patch.slots` custom sections (~40% smaller raw Wasm, ~32% smaller
gzipped/brotli). Set `MATERIA_WEB_BUILD_MODE=development` when debugging in
browser DevTools to retain Wasm function names and live-patch metadata.

Both use the same C interfaces. Measured on 2026-10-01 in
headless Chrome with software WebGL, a frame while hovering the 3D view took
3.1 ms on wasm-gc and 25 ms on wasm32; download size (about 5.5 MB gzipped)
and startup (under half a second to the first frame) were about the same.

`build.sh` generates the downloadable example catalog, then builds the editor:

1. Compiles the guest with arguments derived from `app/haxeon.toml`
   (`tools/web/guest-arguments.py`). `haxeon build` cannot target wasm32 yet,
   because native providers only build for the host and Android. The script
   also runs the packages' `[[generate]]` entries, as `haxeon build` does. The guest
   loads the kits' committed interfaces, the same files as desktop: each is
   generated with `@target("portable")` (every kit's `update-haxeon-hxi.sh`
   audits the desktop and wasm32 targets), so it describes the host's C ABI for
   both guest targets.
2. Links the host and exports every C function the guest imports from it.
3. Runs `tools/check-imports.js`, which lists every guest import whose Wasm
   type differs from the host function it binds to.

## Examples and local storage

The Start page uses the desktop's `ExampleCatalog`: all 25 examples, including job
variants and worker scenes. Startup downloads only `examples/catalog.json` (about
11 KB). Selecting a card downloads its missing artifact or saved document and
animation assets, with progress, cancellation and retry. Files are checked against
the catalog's byte count and SHA-256 before installation. Project artifacts include
selected jobs, dynamic parts and joint motion tracks, preserving desktop behavior.

The native publisher compiles project sources at build time. It writes immutable,
content-addressed files under `examples/objects/`; the complete current catalog is
about 74 MB, which is hosted but never fetched as one bundle. Run the publisher
separately to reuse an existing bundle:

```sh
./app/web/build-examples.sh /tmp/materia-examples
MATERIA_WEB_EXAMPLES_DIR=/tmp/materia-examples ./app/web/build.sh
```

Set `window.MATERIA_EXAMPLES_URL` before `materia.js` to serve the index and its
relative objects from another location; cross-origin hosting needs CORS. Publish
the index together with all objects it references.

Verified raw files and derived preparation persist in OPFS when available. Opening
an example again, including after reload, reuses those files without downloading
model data. This does not make the editor shell itself available offline. Browser
storage can be evicted; missing or damaged files are acquired again. Animation
assets are also restored into the native host filesystem.

Cold project preparation runs in a dedicated Web Worker. Cached preparation and
final scene installation use the shared project loader on the UI thread. Desktop
loads retain native generation and the filesystem caches. Browser source compilation
still needs native child processes; downloading published artifacts avoids that
requirement. Schema 18 artifacts retain compatibility with schema 17 inputs.

Run the real Start page acquisition checks with `./app/web/test.sh --examples`.
They cover catalog parity, no eager model downloads, cancel/failure/retry, persistent
reuse with network requests blocked, selected job variants, native animation assets
and compiled setup examples. Run against both guest targets.

A page opened as `index.html?example=ID` starts loading that published example,
as if its Start page card had been clicked; the documentation's "Open in
Materia" links use this. An unknown id is logged and ignored. Check it with
`./app/web/test.sh --launch`.

## What works and what does not yet

The editor shell, docking, inspector, console, 3D viewport, primitive editing,
published examples and standalone prebuilt projects work. Files are mirrored to
OPFS when the browser supports it. The native host includes AnimKit and StockKit;
CadKit requires OCCT (see [CadKit and OCCT](#cadkit-and-occt)). VisionKit is not linked,
as the host has no OpenCV: marker detection and printed marker textures need the desktop
editor. Unavailable native imports throw `runtime.wasm.HostError`; `window.materia.unavailable` lists them.

Simulation steps and workspace saves run on the UI thread. RobotKit's self-driven
runtimes and recordings, and its serial and simulated-board devices, are not built.

Robot missions link MotionKit, KinematicsKit and TrajectoryKit into the browser
host, using the host's exception model. The browser import check rejects missing
native functions except those of CadKit and VisionKit, so scene-only smoke tests
cannot conceal an unlinked planning kernel. Run `./app/web/test.sh --missions` to
open the Six-axis robot arm, exercise pause/resume and complete a pick/place cycle.
Published binary artifacts bypass source-only project UI extension discovery.

MotionKit uses its incremental program compiler on both platforms: desktop
schedules it on a native worker; single-threaded browser builds advance it on
demand with bounded lookahead. Browser planning does not wait on thread
conditions. Individual planning steps still run on the UI thread.

### Canvas layout

The page owns the editor canvas layout through CSS. NativeKit observes its size
and updates the framebuffer and UI layout without replacing the viewport sizing
with inline pixel dimensions. Container-based embeddings can use ordinary CSS
width and height too. Set `data-nativekit-sizing="native"` on the canvas only
when NativeKit's window/surface sizing APIs should control its displayed size.

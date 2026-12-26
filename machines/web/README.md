# Materia 20-Machine Wasm-GC + Manifold-WASM WebGL Configurator

Zero-OCCT, zero-filesystem browser configurator for all 20 ADR-006 machines under `machines/`,
rendering real **Manifold-WASM (`elalish/manifold v3.5.5`)** watertight CSG/extruded/revolved
triangle meshes in **WebGL 3D** (with automatic Canvas 2D fallback).

## Build & Verify

```bash
./machines/web/build.sh
```

This compiles:
1. `machines/web/haxeon.toml` with `--target wasm-gc --build-mode release` into
   `machines/web/site/configurator.wasm` (gitignored), and
2. Vendored `core/cadkit/vendor/manifold` + `core/cadkit/core/src/manifold_feature_graph.cpp`
   via `machines/web/wasm/manifold_web_entry.cpp` (zero OCCT) into
   `machines/web/site/manifold-preview.wasm` (gitignored),

then executes `node machines/web/check.mjs` against real V8 Wasm-GC + Manifold-WASM to verify
all 20 machines produce watertight triangle meshes, typed unit edits, CSG holes & cutouts,
extrude/revolve 2D profile side-tables, formula propagation, 0-recompile kinematic FK joints,
BOM rollups, lockfile status, and `.assembly.hxon` export.

## Run Locally in a Browser

```bash
python3 -m http.server -d machines/web/site 8080
```

Then open <http://localhost:8080>. No npm install or bundler required.

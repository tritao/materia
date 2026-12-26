# Materia 20-Machine Wasm-GC Web Configurator

Zero-OCCT, zero-filesystem browser configurator for all 20 ADR-006 machines under `machines/`.

## Build & Verify

```bash
./machines/web/build.sh
```

This compiles `machines/web/haxeon.toml` with `--target wasm-gc --build-mode release` into
`machines/web/site/configurator.wasm` (gitignored) and executes `node machines/web/check.mjs`
against real V8 Wasm-GC to verify all 20 machines, typed unit edits, formula propagation,
live kinematic FK joints, BOM rollups, lockfile status, and `.assembly.hxon` export.

## Run Locally in a Browser

```bash
python3 -m http.server -d machines/web/site 8080
```

Then open <http://localhost:8080>. No npm install or bundler required.

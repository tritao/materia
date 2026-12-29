# Materia Pure-Data AEC Wasm-GC Studio & Configurator

Zero-OCCT, zero-filesystem browser AEC studio, live HXON editor, and configurator built directly on
top of Materia's pure-data AEC kits (`materia-arch`, `materia-bim`, `materia.bim.core`, `materia-framing`, `materia.framing.authoring`,
`codes-pt`, `materia-building`, `materia-supply`, `materia-drawing`, and `std.schema.HxonAssist`).

## Embedded Canonical Buildings

- `housing-t1` — **Casa Pátio T1** (7.2 × 8.4 m, 1-storey LGS gable)
- `housing-t2` — **Casa Pátio T2** (10.8 × 8.4 m, 1-storey LGS gable)
- `housing-t3` — **Casa Pátio T3** (12.3 × 8.4 m, 1-storey LGS gable)
- `housing-two-storey-hip` — **Casa Serra T3 — 2-Storey Hip** (10.2 × 9.3 m L-plan, hip roof + dormer + U-stair)
- `warehouse-500` — **Warehouse 500** (25 × 20 m, 500 m², 6 m clear height, 3-phase MEP)

## Studio Features

- **In-Browser HXON Intelligence (`op: "assist"`)**: powered by `std.schema.HxonAssist` against
  `materia.arch.Plan.schema()` using 1-based `(line, column)` Unicode code-point coordinates. Provides live
  debounced evaluation, inline schema/syntax diagnostics (click to jump), `Ctrl+Space` schema-aware
  completions, hover documentation, and `#id` symbol outline linked bidirectionally with 3D picking.
- **4 Pure-Data Client-Side Exports (`op: "exportSheet"` & `op: "exportIfc"`)**: instant zero-server-round-trip
  **Download SVG**, **Download DXF (R12 / `AC1009`)** with native `ARC`/`CIRCLE` door swings,
  **Download PDF/A-2b** rendered purely in-browser by `materia.drawing.SheetPdf`, and **Download IFC4**
  (`ISO-10303-21`) generated directly in Wasm-GC by `materia.bim.IfcExporter`.

## Build & Verify

```bash
bash aec/web/build.sh && node aec/web/check.mjs
```

`build.sh` compiles `aec/web/haxeon.toml` with `--target wasm-gc --build-mode release` into
`aec/web/dist/aec-web.wasm` and copies `aec/web/site/` assets into `aec/web/dist/` (gitignored).
`check.mjs` loads `aec/web/dist/aec-web.wasm` in Node V8 and verifies all 5 canonical buildings,
live HXON editing, `HxonAssist` completions/hover/diagnostics/symbols, and SVG + DXF R12 + PDF/A-2b + IFC4 exports.

## Run Locally in a Browser

```bash
python3 -m http.server -d aec/web/dist 8080
```

Then open <http://localhost:8080>. No npm install or bundler required.

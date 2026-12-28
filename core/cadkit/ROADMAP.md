# CadKit Roadmap & Architecture TODOs

This document tracks the next high-leverage architectural cleanups and modeling
capabilities in `core/cadkit`. Completed milestones (TN1–TN9, `FeatureGraph`
Waves 1–8, `AssetStore` STEP/BREP/STL `import`, Sheet-Metal Wave 2, and 60fps
Manifold preview) are summarized in [README.md](README.md) and
[ARCHITECTURE.md](ARCHITECTURE.md).

---

## C-1 — Converge `DocumentHxon` onto ONE `FeatureGraph` Execution Engine *(Queued)*

### Problem
Two parametric execution stacks currently coexist in
`core/cadkit/src/cadkit/parametric/`:
1. **Unified `FeatureGraph` IR** (`core/cadkit/ir/` → `FeatureGraphLowerer` →
   128-byte POD `CadFeatureOp` → `cad_feature_graph_execute_with_inputs` /
   Manifold / `manifold-preview.wasm`).
2. **Legacy OO `Document` + 56 `*Feature.hx` classes** (`DocumentHxonCompiler`
   → per-feature FFI round trips duplicating `Extrude`, `Revolve`, `Loft`,
   `Sweep`, `Hole`, `Fillet`, `Chamfer`, `Shell`, `Draft`, `Mirror`, `Rib`,
   `Split`, `Thread`, `Import`, `PinnedAssetFeature`, etc.).

Every new feature currently has to be maintained in two places, and legacy
`*Feature` classes carry dead code (e.g. `PinnedAssetFeature.hx`, superseded by
first-class `block "import"` + `AssetStore`).

### Long-Term Clean Design
1. **Checkpointed batch execution in `cadkit-core`:**
   - Extend `cad_feature_graph_execute_with_inputs` with an optional checkpoint
     list (`checkpoint_op_indices[]` → retained `CadShapeHandle` per authored
     feature ID, plus optional prefix seed `seed_shape` for incremental
     recompute from the first dirty op).
   - Every op stamps persistent `ElementMap` names so timeline inspection,
     face picking on earlier features, and `PendingReferenceChoice` work
     directly on the single C++ batch engine.
2. **Thin `DocumentHxon` host:**
   - `DocumentHxon` owns the parsed `.part.hxon` AST, parameter table, solved
     `SketchSolver` wires, `FeatureGraphProgram`, and cached checkpoint shapes —
     no parallel per-feature OCCT orchestration.
3. **Retire redundant `*Feature.hx` classes (zero compat shims):**
   - Delete dead `PinnedAssetFeature.hx` immediately and progressively retire
     every `*Feature.hx` class whose sole consumer was `DocumentHxonCompiler`,
     keeping only programmatic/BIM-specific helpers (`Level*`, `DatumSketch`,
     `ConstrainedSketch`) until they also lower to `FeatureGraph`.

### Acceptance Criteria
- `.part.hxon` evaluation executes through ONE OCCT `FeatureGraph` path across
  desktop, CLI, MCP, and `BlueprintCompiler`.
- `DocumentHxon` vs `FeatureGraph` volume/topology parity is exact (`0.000%`,
  same kernel call), with 0 OCCT handle leaks and measurable net LOC deletion.

---

## C-2 — Multi-Body `.part.hxon` & Master-Modeling *(Queued)*

### Problem
A `.part.hxon` currently evaluates to a single active solid (`split` discards
the other half). Split enclosures, multi-material 3D prints, weldments, and
master-model assemblies need multiple named bodies authored in one parametric
file and referenced individually in `.assembly.hxon`.

### Long-Term Clean Design
`CadFeatureOp` already uses an SSA register array (`shapes[0..N-1]` with
explicit `target`/`tool` op indices), so multi-body requires **zero** new C++
handle concepts:
1. **Named Body Table in `FeatureGraphLowerer` (pure L1, Wasm-GC safe):**
   - Solid-producing features accept optional `body = "<name>"` (default
     `"main"`, preserving 100% single-body compatibility).
   - Modifying features (`hole`, `fillet`, `shell`, `rib`, `split`, etc.) accept
     optional `body = "<name>"` (defaulting to the active body).
   - `block "split"` supports `keep = "both"` + `secondary_body = "<name>"`,
     emitting two `CAD_FEATURE_OP_SPLIT` ops sharing the same input SSA index
     and binding both body names.
   - Add `block "combine"` (`operation = "union" | "subtract" | "intersect"`,
     `target`, `tools = [...]`, `keep_tools = false`) lowering directly to
     existing `CAD_FEATURE_OP_FUSE` / `CUT` / `COMMON`.
2. **Named Multi-Body Output Table on `FeatureGraphProgram`:**
   - `FeatureGraphProgram` carries `outputs:Map<String, Int>` (body name → SSA
     op index) plus optional per-body `material` and `export:Bool` (so
     construction/tool bodies stay out of STEP and BOM).
   - Single-body `.part.hxon` maps cleanly to `{"main" => lastOp}`.
   - Works uniformly across OCCT (`Map<String, Shape>`), native Manifold, and
     `manifold-preview.wasm`.
3. **Master-Modeling in `.assembly.hxon` (`part = "enclosure.part.hxon#lid"`):**
   - Extend `PartBodySource` / `BlueprintCompiler` to accept `#<bodyName>` on
     `.part.hxon` references.
   - Compile the master `.part.hxon` **once** in `BlueprintCompiler`'s cache,
     extracting each requested named body with its own B-Rep shape, persistent
     `ElementMap` names, BOM line, material/mass, and independent assembly
     mates/joints (e.g., hinged lid mated to base).

### Acceptance Criteria
- Multi-body split (`keep = "both"`) and `combine` pass OCCT vs Manifold parity
  (`< 0.5%`), 0 OCCT leaks, and Wasm-GC lowering tests.
- Master-model `.assembly.hxon` referencing `part.hxon#base` and `part.hxon#lid`
  compiles the master part once, resolves `TopologyAnchor` mates across both
  halves, and keeps all 20/20 existing ADR-006 machines bit-exact `Pinned`.

---

## C-3 — Higher-End B-Rep & Direct Imported-STEP Editing *(Backlog)*

- **Variable-radius & full-round fillets:** edge radius laws (`r_start`,
  `r_end`, intermediate `(u, r)` stops) via `BRepFilletAPI_MakeFillet` and
  3-face full-round blends.
- **Guide-curve Loft & 3D Spline rails:** 3D guide/spine curves constraining
  `BRepOffsetAPI_ThruSections` for ergonomic/aerodynamic housings.
- **Parametric direct editing on imported STEP solids:** `delete_face`
  (`BRepAlgoAPI_Defeaturing` for removing bosses/holes/fillets from vendor
  STEP files) and `offset_face` (`BRepOffsetAPI_MakeThickSolid`) as first-class
  `.part.hxon` ops after `block "import"`.

---

## C-4 — Selective Topological Naming: N1 & N2 *(Backlog)*

Builds on [plans/TOPOLOGICAL_NAMING.md](plans/TOPOLOGICAL_NAMING.md) (TN1–TN9
and N3 bounded 1-level neighbour stems):
- **N1 — Reference-scoped naming gate:** gate naming audits on referenced faces
  (mates, datums, threads, hole records, drawings, CAM setups, picks, editable
  outline edges) rather than requiring strong unique names on every unreferenced
  face of high-face-count parts.
- **N2 — Single decision point for `withoutNames`:** decide named vs unnamed
  geometry once at part/component evaluation boundaries so display-only solids,
  cutting tools, and 10k-face hobbed/lattice parts automatically skip OCCT
  history and take the single-pass general fuse while authored/referenced faces
  retain full persistent naming.

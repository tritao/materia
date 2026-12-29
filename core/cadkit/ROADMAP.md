# CadKit Roadmap & Architecture TODOs

This document tracks the next high-leverage architectural cleanups and modeling
capabilities in `core/cadkit`. Completed milestones (TN1–TN9, `FeatureGraph`
Waves 1–8, `AssetStore` STEP/BREP/STL `import`, Sheet-Metal Wave 2, and 60fps
Manifold preview) are summarized in [README.md](README.md) and
[ARCHITECTURE.md](ARCHITECTURE.md).

## Completed Platform Waves (since `A-1`)

| Wave | Delivered | Commits |
|---|---|---|
| `W-6` — Web Wave 3 | Part Lab drags reuse a cached op prefix; feature hover, section plane and X-ray in the web viewer | `d02e2d1da` |
| `R-1` .. `R-6` | Architectural simplifications | — |
| `DRW-4` | Persisted section planes, angled section views and parametric callouts | `0d2f790a0` |
| `MCP-1` .. `MCP-2` | Stateless CAD and Blueprint MCP: inspect, edit and unified export | `23f201c68`, `8752333cd` |
| `CAM-1a` / `1b` / `2` / `3` | Declarative `.job.hxon` CAM, 3D cut-stock verification, multi-setup, 3+2 and lathe turning | `1f8cbfc1b`, `3846cf3e6`, `936e61932`, `7c0917ce5` |

## Next Horizon

- **`SIM-1`** — kinematic motion sweeps and joint torque.
- **`DRW-5`** — exploded and ballooned assembly drawings.
- **`W-7`** — nesting and quoting in the browser.

---

## C-1 — Converge `DocumentHxon` onto ONE `FeatureGraph` Execution Engine *(Done — `1a247f77a`)*

### Problem
Two parametric execution stacks currently coexist in
`core/cadkit/src/parametric/`:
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

### Where it stands
- `FeatureGraphCheckpoints` produces the solids in one batch run.
  `DocumentHxonCompiler` still evaluates, per feature, what the batch cannot, and
  is split into `DocumentHxonCompileContext`, `DocumentHxonSketchBuilder`,
  `DocumentHxonFeatureEval` and `DocumentHxonFinishEval`.
- The `*Feature.hx` classes remain, `PinnedAssetFeature.hx` included: codec
  registries, `DocumentBuilder` or tests still reference them.

### Acceptance Criteria
- `.part.hxon` evaluation executes through ONE OCCT `FeatureGraph` path across
  desktop, CLI, MCP, and `BlueprintCompiler`.
- `DocumentHxon` vs `FeatureGraph` volume/topology parity is exact (`0.000%`,
  same kernel call), with 0 OCCT handle leaks and measurable net LOC deletion.

---

## C-2 — Multi-Body `.part.hxon` & Master-Modeling *(Done — `ab529f1de`)*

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

## C-3 — Higher-End B-Rep & Direct Imported-STEP Editing *(Done — `98ae8e551`)*

- Variable-radius and full-round `fillet`, spine `loft`, and `delete_face` /
  `offset_face` on native and imported STEP solids are `.part.hxon` ops.
- Exposed to agents as `cad.delete_face`, `cad.offset_face_brep` and
  `cad.fillet_shaped`, and in the editor as Delete Face, Stretch Face, Variable
  Fillet and Full-Round Fillet.
- The Manifold backend skips these ops, so their previews are exact OCCT.

---

## C-4 — Selective Topological Naming: N1 & N2 *(Done — `3eed00fcc`)*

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

---

## Direct Modeling & 3D Spatial Inference UX Wave 1 (`S-1` .. `S-4`) *(Done)*

Turns Materia's OCCT B-Rep + 60fps Manifold + `.part.hxon` stack into
Shapr3D / Plasticity-speed direct modeling — **zero destructive mesh soup, zero
duplicate mini-kernels**. Every gesture writes clean, lossless, parametric
`.part.hxon` / `.assembly.hxon` AST edits.

### S-1 — Shared 3D Spatial Inference Engine & VCB Shorthand *(Done — `a96fbee9a`)*
- Build ONE pure-math `SpatialInference3D` engine (`core/spatialkit` /
  `app/core`) shared across Part Push/Pull, Modeless On-Face Sketching, and
  Assembly Drag/Patterning:
  - RGB world/local axis locks (`→`/`←`/`↑`), `Shift` plane/direction lock,
    magenta parallel/perpendicular reference locks, and **cross-face /
    cross-body height projection** (hover any vertex, edge midpoint, arc center,
    or face mid-drag to snap flush to its exact height with dashed guide lines).
- Extend `DraftInput` with VCB multiplier/divider shorthand (`*5` / `5x` repeat
  at spacing, `/5` divide dragged span evenly).

### S-2 — 1-Click Face Push/Pull & Direct 3D Face Offset *(Done)*
- Landed: `FaceTopologyQuery`, `PartPushPullDraft`, `PartFaceOffsetDraft`, their
  context-bar actions and Manifold previews. A pull is drawn on `projectEdge`
  points, so it follows later edits of its base; a through cut is `through_all`
  only when nothing lies behind the wall it cuts.
- Landed: drag handles in `PartHandles` (feeding `updateFromDragRay`), the `P` / `F`
  keys, a status line, and `LOD_PREVIEW` meshes (20 segments per circle) while a
  handle moves. `O` stays the sketch offset of S-3. With no flat face picked, `F`
  frames the selection as before.
- Add `FaceTopologyQuery` (`core/cadkit/src/parametric/`) extracting a
  picked planar face's workplane, outer/inner boundary loops, and opposite
  parallel face distance (by persistent `ElementMap` name).
- **1-Click Push/Pull (`P` or face hover handle):** drag outward → 60fps
  Manifold `pad` (or smart edit-in-place on the cap of the last extrude); drag
  inward → `pocket` auto-snapping to a clean `through_all` cut at the opposing
  face; integrates S-1 flush-height snapping.
- **Direct 3D Face Offset (`F` or popover `Offset face`):** drag a face's
  outer/inner perimeter inward/outward directly in 3D to create instant walls
  and recesses ready for immediate Push/Pull.

### S-3 — Modeless "Draw on Any Face" & Instant Region Pull *(Done — `295211c08`)*
- Expose `Line (L)`, `Rect (R)`, `Circle (C)`, `Arc (A)`, `Offset (O)` directly
  in `CadWorkbench` with zero workbench switching.
- Hovering any 3D planar face auto-locks onto its plane (`Shift` holds it beyond
  the face), auto-projects its boundary loop (`ExternalProjection.withOutline`),
  and splits it live via `SketchRegion` so drawing one line across a face
  immediately creates two pullable regions — committing a clean, lossless
  `constrained` sketch + `extrude` (`pad`/`pocket`) pair in one undoable edit
  (with full `SketchWorkbench` still 1 click away).

### S-4 — Move-Copy (`Ctrl`-Drag) & VCB Pattern Gestures (`*N` / `/N`) *(Done — `82da87211`)*
- **Assemblies:** `Ctrl`-drag any occurrence along an S-1 axis to copy at
  spacing `d`; typing `*5` promotes it to `block "pattern"` (`linear`,
  `count = 5`, `spacing = d`), `/5` divides the span (`spacing = d / 4`), and
  rotational `Ctrl`-drag + `*N`/`/N` creates circular `block "pattern"`.
- **Parts:** `Ctrl`-drag feature/body handle + `*N`/`/N` emits `linearPattern`
  / `circularPattern` in `.part.hxon`.

---

## Direct Modeling UX Wave 2 (`S-5` .. `S-10`) *(Done)*

Builds directly on `S-1` (`SpatialInference3D` + VCB), `S-2..S-4`, `C-2`
(multi-body), `M-Mat` (`materials.hxon` via `Embed.hxon<T>`), and Drawings
Wave 3 without adding any destructive mesh editing:

### S-5 — In-Context Part Editing ("Double-Click in Assembly") *(Done — `a85aa25b6`)*
- Double-click any occurrence in `AssemblyWorkbench` to edit its `.part.hxon`
  in-place at its world `Transform3` while the rest of the assembly renders as
  translucent ghost context.
- Expose neighbouring occurrences' faces, edges, and bore centers as read-only
  `SpatialInference3D` snap targets so Push/Pull and modeless face sketches
  snap directly flush/coaxial to adjacent components; `Esc` returns to the
  assembly and updates every patterned/shared instance live.

### S-6 — Tape Measure & Construction Guides (`T` Key) *(Done — `b1c5c8cf0`)*
- Keys while the tape is out: digits type a guide's distance, `→` / `←` / `↑` hold
  an edge's guide to X / Y / Z, `Ctrl` lets go of snaps, `Enter` takes the typed
  distance or writes a face's guide as a `datumPlane`, `Esc` steps back. Guides
  live in the session and are not saved with the part.
- **3D Caliper:** click two vertices, edges, or faces for instant live
  readouts (`distance`, `ΔX / ΔY / ΔZ`, diameter, angle).
- **Offset Construction Guides:** drag off any edge or face and type a VCB
  distance (`15mm`) to drop a dashed guide line or `datumPlane` in `.part.hxon`
  whose intersections serve as first-class `SpatialInference3D` snap targets.

### S-7 — Live 3D Section Plane Gizmo → 2D Section View *(Done — `7ba1053b5`)*
- Drop a movable clip plane onto any face and drag it live through a part or
  assembly to inspect internal clearances, bearings, O-rings, and fasteners in
  real time.
- Expose a 1-click **"Create Drawing Section View"** action that emits a
  declarative `section_view` (`DrawingSectionViewInput`) directly into Wave 3
  2D engineering drawings.

### S-8 — Paint-Bucket Material Dropper (`B` Key) *(Done — `b1c5c8cf0`, assemblies `793ea89ba`)*
- Click paints the part or the body under the pointer, `Alt`-click picks a material
  up, `Esc` puts the bucket away.
- An occurrence takes a material only through a declared `material` input.
- Pick any material from `core/materialkit/materials.hxon` (or a project
  `materials.hxon` overlay) and 1-click apply it to any part, multi-body
  (`#base` / `#lid`), or assembly occurrence directly in the 3D viewport —
  updating PBR appearance, `.part.hxon` / `.assembly.hxon` `material`, BOM,
  mass/CoG reticle, and MuJoCo `<inertial>` atomically.

### S-9 — X-Ray / Back-Edges Toggle (`K` Key) Mid-Drag *(Done — `7ba1053b5`)*
- Toggle dashed hidden back-edges or translucent X-Ray while Push/Pulling,
  click-to-mating, or snapping so hidden internal bores and rear faces can be
  picked and flush-snapped without orbiting around.

### S-10 — Protractor (`Q` Key) & 1-Click 3D Emboss / Engrave Text *(Done)*
- **Protractor (`Q`):** click pivot (auto-aligns to hovered 3D face or RGB
  axis) → reference arm → drag angle (or type degrees / slope) + `Ctrl`-drag
  `*N` / `/N` to author angled `datumPlane`s or circular patterns.
- **3D Emboss / Engrave:** click any planar face, type label text (e.g.
  `"REV B"`), and drag depth to author clean engraved/embossed markings via
  `StrokeText` + `extrude` (`pad` / `pocket`).

---

## Manifold Backend & Agent Tools (`M-1`, `M-2`, `A-1`) *(Done)*

- **M-1** (`90eadaa2a`): shell, chamfer, fillet and draft run on the Manifold
  backend.
- **M-2** (`60718662f`): drags reuse a cached op prefix, and picked faces know
  their feature.
- **A-1** (`fe9d47dbd`): MCP direct-modeling, face-topology and multi-body tools
  for `.part.hxon`.

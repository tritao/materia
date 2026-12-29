# CadKit architecture

CadKit is a headless CAD kernel boundary. Its core must remain usable from a
CLI, test process, server worker, simulator, or GUI host without linking to a
window system, renderer, NativeKit, or Haxeon.

## Dependency rule

```text
Haxeon / Web Wasm-GC ──► cad/ir (pure FeatureGraph IR, 128B POD)
                              ├──► cadkit-core (C ABI) ──► OCCT B-Rep (exact STEP/drawings/batch)
                              └──► Manifold native / manifold-preview.wasm (60fps drag & web)
```

`cadkit-core` may depend on:

- C and C++;
- OCCT;
- the C/C++ standard libraries.

`cadkit-core` must not depend on NativeKit, Haxeon, a renderer, a window
system, a simulator, or the parametric document model.

## FeatureGraph IR & Dual-Engine Execution

`cad/ir` (L1, pure Haxeon, Wasm-GC safe) lowers `.part.hxon` and
sheet-metal parts (`FeatureGraphLowerer`, `HxonSheetLowerer`) into a flat SSA
register program of fixed 128-byte POD `CadFeatureOp` instructions (validated
across 6 target triples). The same program runs through:

- **OCCT batch (`cad_feature_graph_execute_with_inputs`)** — executes the full
  feature DAG (plus pre-solved `SketchSolver` wires and `AssetStore` imported
  B-Rep shapes) in a single C++ call for exact analytical B-Rep, STEP export,
  2D drawings, and mass properties.
- **Manifold (`cad/manifold/` & `manifold-preview.wasm`)** — executes
  the same IR for 60fps interactive direct-modeling drag previews and browser
  configurator meshes with `< 0.5%` volume parity against OCCT.

See [ROADMAP.md](ROADMAP.md) for planned convergence of the remaining legacy
`Document` / `*Feature.hx` hierarchy onto this single `FeatureGraph` engine
(Track C-1), multi-body `.part.hxon` (Track C-2), higher-end B-Rep (Track C-3),
and selective topological naming (Track C-4).

## ABI contract

1. The public ABI is C, never C++.
2. OCCT classes never cross the ABI.
3. Public CAD objects are opaque, kind-tagged, generation-checked handles.
4. Ownership and destruction are explicit.
5. Native exceptions never escape the C boundary.
6. Large geometry crosses the ABI in bulk rather than item-by-item.
7. CAD topology and render meshes are separate concepts.
8. Parametric documents live above `cadkit-core`.
9. ABI additions are backwards-compatible once public.

Handle values are process-local and must not be persisted. Slots retire when
their generation reaches its limit rather than wrapping and making an old
handle valid again; shape, mesh, and operation handles have distinct tags.

The initial implementation proves the handle table, primitive construction,
bounds queries, immutable transforms, and bulk tessellation into owned mesh
buffers with CAD-face index ranges, unique topology enumeration through
generic shape handles, and basic
boolean/measurement operations. Haxeon additionally receives mesh streams as
bulk byte buffers and projects lazy typed face/edge/vertex collections through
value types. Face area/normals, edge curve kinds/tangents, and OCCT `IsSame`
topology identity are the first selector-ready interrogation operations. More
operations should preserve an explicit generated/modified/deleted operation
history, which is now available through an owning operation result handle and
indexed C/Haxeon accessors. Profile extrusion and revolution plus constant
all-edge and selected-edge fillet and chamfer operations are also headless core
operations. Selected finishing crosses the ABI as a counted list of
generation-checked edge handles, validated against the source shape before
OCCT is called. More operations should be added only after this boundary is
tested from a language-neutral caller.

The first parametric document layer is Haxeon-only. It owns feature IDs,
parameters, dependency ordering, staged recompute, and parameter transactions;
it consumes `materia.cad.Shape` and `materia.cad.Operation` but is not visible to the
native core. Every core shape carries topological names for its faces, edges
and vertices (`plans/TOPOLOGICAL_NAMING.md`): primitives and sketches give
starting names, each operation carries them through its OCCT history, and
the document stamps what each feature creates with the feature's id.
`TopologyReference` keeps an owning topology snapshot and, after recompute,
finds the element again by its name, with a conservative geometric
fingerprint as the tie-breaker and the fallback (`TopologyResolver`).
Operation history is only consumed inside one operation; it relates that
evaluation's inputs to its outputs, not one recompute to the next. Haxeon
selectors require deterministic selection: `unique` reports empty and
ambiguous matches as typed errors, and ambiguous topology-reference
resolution is preserved as an explicit state rather than guessed. Document recompute
returns aggregate remap counts through the Haxeon document layer, including
selected-edge failures discovered while evaluating staged results. A failed
recompute records `Deleted` or `Ambiguous` before raising `RecomputeError`,
so callers can inspect the failure and recover through undo/redo.
`DocumentCodec` serializes the feature graph, parameters, and those
fingerprints and names as versioned JSON; native handles and meshes never enter the
document format. Profile extrusion and revolution are headless core
operations; their Haxeon feature wrappers consume face or wire profiles.
`FaceFeature` uses an index only for initial selection, then captures
a geometric fingerprint and persists it for remapping across recompute.
`FilletFeature` and `ChamferFeature` can own persistent selected-edge
references while remapping those references against their source feature.
Geometric sketches are supplied by the modeling layer described below. The
Haxeon-owned `materia.cad.sketch` layer adds constrained authored geometry, a pure
Haxeon numerical solver, diagnostics, and validated conversion to native
profiles without adding solver policy to the native core.

STEP file transfer is also a core boundary operation: `cad_step_import` and
`cad_step_export` use OCCT's `TKDESTEP` provider without introducing a UI,
renderer, NativeKit, or Haxeon dependency. The initial boundary transfers one
shape and intentionally excludes application metadata, assemblies, and
parametric document semantics.

## OCCT policy

OCCT is vendored under `third_party/occt` from released version `V8_0_1`,
commit `b8f597c677811d1f9f4d8a97f5ae2825c0353a42`. Updating OCCT is an explicit
maintenance change that must replace the vendored source and update the
documented version together; builds must never silently follow an OCCT branch.

## Immediate modeling layer

`materia.cad.modeling` sits above the CadKit shape/operation façade. Immutable
vectors, axes, workplanes, and placements provide coordinate semantics;
Curve/Sketch/Part and explicit callback builders provide modeling semantics.
Native line/arc/circle/spline, wire/face, compound, placement, loft, sweep,
planar-wire offset, shell, and directional projection operations cross the
same generation-checked C boundary. Profile constructors validate connectivity,
planarity, containment, and resulting topology. TKOffset is a headless core
dependency for the additional sweep/offset operations.

Selections own deduplicated topology handles, support geometric sorting and
nested selection, and preserve ambiguity at extrema. Modeling scopes and
builders release owned intermediates on failures. Operation variants retain
OCCT history for placement, loft, sweep, offset, and shell; projection and
profile construction currently return shapes without history.

The optional parametric `SketchFeature` adapter consumes the modeling layer
and persists rectangle/circle/slot parameters and a workplane through
`DocumentCodec`. The modeling layer does not depend on the document model.
See [MODELING.md](MODELING.md) for ownership rules and operation limits.
Geometric sketch construction, constrained sketch solving, and interactive
sketch editing (`SketchWorkbench`) live in `materia.cad.sketch` and `materia.cad.ui`.

The document adapter additionally serializes wire extraction, editable
polyline paths, solid loft, sweep, planar-wire offset, selected-face shell,
directional projection, and centered XY grid features. They consume staged
results through `EvaluationContext` and inherit document recompute atomicity
and parameter transactions. Loft/sweep/offset/shell retain native operation
history; projection and grid assembly return shapes without history.

`SelectionRecipe` stores a geometric query with an expected cardinality for
shell/fillet/chamfer. It evaluates against each staged source and rejects missing
or changed-cardinality selections, independently of persistent topological
reference remapping. Both selection mechanisms are serialized by the codec;
documents without a recipe retain their original reference semantics.
The editable mounting-plate example exercises parameter edits, selection
reevaluation, transactional failure recovery, persistence, and undo/redo.

`materia.cad.parametric.recording.DocumentBuilder` constructs this same feature DAG
through an explicit builder API. `NamedParameter` records one-to-many bindings
to stable feature parameter names; edits route through a document transaction,
so all bound slots undo together. The codec stores these bindings and the
selected output feature. Immediate modeling builders remain independent and
never create hidden document state.

Documents also own persistent `DocumentId` and `ElementId` values. An element
records a name and one output feature, and several elements can expose separate
committed shapes from the same feature graph. Element creation, removal,
renaming, duplication, and output reassignment use document undo/redo without
deleting features. Format version 2 persists this registry. Version 1 input is
migrated by exposing its effective output as a `Model` element. These IDs
describe document-level objects and do not replace topology remapping for faces
or edges.

Levels and reference planes are geometry-free element kinds. Datum references
distinguish missing documents, missing elements, and incompatible kinds.
`DatumSketchFeature` resolves a workplane from either datum kind, while
`LevelExtrudeFeature` derives placement and height from two levels and their
offsets. Explicit datum dependencies invalidate affected features, and failed
resolution preserves their committed geometry.

Geometry elements also own a rigid local `Placement` and may reference a
geometry-element parent. World placement composes the parent transform with the
local transform. Datum attachment establishes feature-local geometry first,
then element and parent placements apply to its committed output. Reparenting
can preserve either local or world placement. Placement edits invalidate only
cached placed views, leaving unchanged local feature geometry clean.

Reusable definitions own persistent IDs, typed defaults, named local outputs,
and a revision. Instance elements combine a definition reference, validated
overrides, and the normal element placement hierarchy. Local definition shapes
are cached by definition revision and resolved inputs, remain immutable, and
are shared by equivalent instances. Definition and override edits stage every
affected local result before replacing committed instance geometry.

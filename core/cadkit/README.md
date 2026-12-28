# CadKit

Headless CAD core with a C ABI, OCCT B-Rep underneath, and a portable 128-byte
POD `FeatureGraph` IR shared across OCCT batch execution, native Manifold, and
browser `manifold-preview.wasm`. NativeKit and Haxeon are integration layers
above `cadkit-core`; they are not core dependencies.

See [ARCHITECTURE.md](ARCHITECTURE.md), [HAXEON_API.md](HAXEON_API.md),
[MODELING.md](MODELING.md), and the active [ROADMAP.md](ROADMAP.md) for C-1..C-4.

## HXON parts (`.part.hxon`)

Open `.part.hxon` parts with `cadkit.parametric.DocumentHxon.parse(source)` or
lower them directly via `FeatureGraphLowerer` (pure-L1 `core/cadkit/ir/`,
Wasm-GC safe) against [schemas/parametric.schema.hxon](schemas/parametric.schema.hxon).

Supported features across OCCT + Manifold + Web WASM include:
- **2D Sketches:** rectangles, circles, slots, regular polygons (`across_flats`),
  ellipses, lines/arcs/splines, multi-primitive cutouts, `projectEdge`
  projections, and constrained `SketchSolver` profiles (pre-solved before batch
  execution).
- **Primary & Modifying Solids:** `extrude` (`new`/`pad`/`pocket`), `revolve`,
  multi-section `loft`, `sweep` (open/closed/axis-locked), `shell`, `draft`,
  selective edge `fillet` & `chamfer`, `split`, `mirror` (`XY|XZ|YZ`, datum
  plane, `merge`), `rib` (stiffener/gusset, `both`/`symmetric`), `linearPattern`
  & `circularPattern`, and first-class `import` (STEP/BREP/STL via `AssetStore`
  with post-machining).
- **Bodies:** a solid with `body = "<name>"` starts a body of its own (`"main"`
  otherwise) and a later feature with that `body` works on it. `split` with
  `keep = "both"` makes two (`body`, `secondary_body`), and `combine` joins,
  subtracts or intersects bodies by name. `body "<name>" { material = "..."
  export = false }` sets a body's material or keeps it out of the part. An
  assembly uses one body with `use "lid" { component = "enclosure.part.hxon#lid" }`;
  all bodies of a part come from one compile. Set `body` on a port that is on
  just one of them.
- **Holes & Threads:** plain, counterbore, countersink, `through_all`, and
  bolt-circle hole patterns; cosmetic and multi-start (`1..8`) chamfered
  geometric swept ISO threads.
- **Sheet Metal (`HxonSheetLowerer`):** `sheetBase`, `sheetFlange`, `sheetHem`
  (`closed`/`open`/`teardrop`), `sheetJog`, `sheetCorner`
  (`circular`/`rectangular`/`obround` relief), K-factor & `bend_deduction` bend
  tables (`computeBendTable`), and 4-layer flat-pattern DXF R12 export
  (`OUTLINE`, `BEND_UP`, `BEND_DOWN`, `CUTOUTS`).

The [reducer](examples/transition.part.hxon) lofts ordered sections.
The [ring](examples/swept-ring.part.hxon) sweeps a section around a guide.
Both use existing sketch or profile IDs directly. Each loft section and
each closed guide must have one boundary. For a picked path, `path` names
the supporting solid and `edge_name` identifies the edge, with optional
`edge_geometry` for a geometry check. Both operations produce one solid.

The [bent tube](examples/bent-tube.part.hxon) uses a single annular section
and a planar line–arc–line guide. Set `open_path = true` on a `constrained`
sketch to produce a wire. The default remains a closed profile. A path
must have two distinct ends, no branches and no disconnected components
or crossings. Construction entities are ignored. Travel follows the first
defining entity's direction. Connected entities may be authored out of
order or reversed. Each guide edge retains its sketch entity ID for face
naming. A sweep requires tangent joins along an open path.

Open the [mounting plate](examples/mounting-plate.part.hxon) or [pivot lug](examples/lug.part.hxon) with
`cadkit.parametric.DocumentHxon.parse(source)`. Both use the [generated part contract](schemas/parametric.schema.hxon).
The lug uses a `constrained` feature. Points, entities and constraints carry persistent IDs.
Line and arc endpoints refer to point IDs within that sketch. An arc also names a center point
and defaults to counterclockwise travel. This matches the authored model in `SketchEditor`.

Point coordinates and circle radii seed the solver. In the example, `distance "Reach" #41`
moves the straight edge from its initial −56 mm to −60 mm. Changing its `length` to 75 mm
leaves the authored coordinates intact. Nested constraint changes rebuild the projection,
while ordinary feature parameters can still use incremental recomputation.

### Attaching a sketch to a face

A constrained sketch can use a solid feature as its workplane support.
For example, append this sketch to the [two-sketch lug](examples/two-sketch-lug.part.hxon)
inside the part block.

```hxon
constrained "Face sketch 1" #f1 {
  support = "b3"
  face_axis = [0, 0, 1]
  point #d0 { x = 0mm y = 0mm }
  circle #d1 { center = "d0" radius = 3mm }
}
```

The selector matches planar faces normal to `face_axis` and uses
`face_position` (default `"max"`) to choose an extreme along that axis.
Exactly one face must match. The origin is its center of mass. Local X
follows projected world X, using world Y when X is nearly normal to the
face. Omit the fixed `plane`, `x`, `y` and `z` fields for attached sketches.

### Pad and pocket

An `extrude` with `operation = "pad"` or `operation = "pocket"` takes its
target and normal from the face sketch. In the [face sketch lug](examples/face-sketch-lug.part.hxon),
add this block inside the part and change the part's explicit output to `"b4"`.

```hxon
extrude "Pad 4" #b4 { source = "f1" operation = "pad" amount = 5mm }
```

A pad fuses the extrusion to the support. A pocket cuts to the specified
depth. Both require a positive amount and derive their direction from the
face. Omit `direction`, `reversed` and `symmetric`. Existing extrusions default
to `operation = "new"` and continue to create a separate solid.

### Shell and draft

The [drafted tray](examples/drafted-tray.part.hxon) combines two named face
operations. Each stores the source solid ID, a `face_name` and the expected
outward normal in `face_axis`. A changed reference stops regeneration.

- `draft` tilts a planar wall about its intersection with the neutral plane.
  The plane has equation `normalize(pull) · point = offset`. The pull direction
  must be parallel to the wall. The signed angle is in radians in the native API.
- `shell` removes the selected face. Its signed `thickness` offsets the other
  walls inward for negative values and outward for positive values.

The programmatic builder exposes `draft(source, selection, pull, offset, angle)`
and `shell(source, thickness, selection)`. Both use the same CadKit features
and history as HXON.

### Solid patterns and mirror

The [bolt-circle part](examples/bolt-circle.part.hxon) uses a circular pattern
as a boolean cutter. The same operations work inside a body. They compile
to CadKit's existing LinearPatternFeature, PolarPatternFeature and MirrorFeature.

- `linearPattern` takes `source`, `count`, `spacing` and an optional `direction`
  vector. The default is centred along X.
- `circularPattern` takes `source`, `count` and `radius`. The default axis is
  Z through the world origin. `radial` sets the starting direction, projected
  onto the plane perpendicular to the axis. It defaults to X, or Y near the
  X axis. Set `start` and `span` in angular units. With `orient = true`,
  each copy rotates about the axis before the radial translation. Set
  `orient = false` for translation only.
- `mirror` uses a plane defined by `normal` and signed `offset` from the
  origin. The default normal is X. Set `mode` to `"both"`, `"copy"` or `"fuse"`.

### Finishing an explicit set of edges

Use `cadkit.parametric.SelectionSet` when the design calls for specific
named edges on one input solid. Pass its recipe to the same builder method
used for geometric queries.

```hx
final picks = new SelectionSet([
  new SelectionRecipe("edge", "line", elementName:firstName),
  new SelectionRecipe("edge", "line", elementName:secondName)
]);
final rounded = builder.fillet(body, radius, picks.recipe());
```

Every pick must resolve uniquely and pass its own curve check. If two names
resolve to the same edge, the operation fails. The [HXON example](../app/README.md#finishing-an-edge)
uses one `edge` child per member of a fillet or chamfer. Each child has its own
ID so the editor can replace one pick while preserving the others.

### Projecting an edge into a sketch

The [projected-edge lug](examples/projected-edge-lug.part.hxon) measures the drill center
from the extruded outline. Inside a `constrained` block, select exactly one edge
using the same filters as a fillet. Here the minimum along X + Z distinguishes
the bottom left edge from the top left edge.

```hxon
projectEdge #e1 {
  source = "b1"
  edge_geometry = "line"
  edge_parallel = [0, 1, 0]
  edge_position = "min"
  edge_axis = [1, 0, 1]
}
horizontalDistance "Inset" #51 { start = "e1.a" end = "50" length = 14mm }
```

The projected curve is construction geometry. Lines and arcs expose endpoints
`.a` and `.b`. Arcs and circles expose a center `.c`, and circles have a rim
point `.r`. CadKit generates and fixes these points. Only the selector and
user-authored constraints belong in the file.

For interactive authoring, `HxonEdgeProjection` tests geometric extrema against
the picked edge on its source solid. It accepts a query only when the single
match is that edge. The draft keeps the generated geometry for snapping and
solving. `HxonSketchPatch` writes the query for each surviving selection and
checks that the reloaded sketch agrees with the draft.

For a face pick, `ExternalProjection.withOutline` lends all boundary edges
that project to curves, including inner loops. Resolve each new selector before
appending the batch to the sketch. The same `projectEdge` blocks represent
single and batch picks, so each linked curve keeps its own persistent ID.

Parts containing projections rebuild on parameter edits so that opening the
saved file resolves the same selector. Missing or ambiguous matches, cyclic
dependencies and unsupported projections fail the build.

## Build the first smoke test

```sh
cmake -S . -B build/debug -DCMAKE_BUILD_TYPE=Debug
cmake --build build/debug --parallel
ctest --test-dir build/debug --output-on-failure
```

The first configure builds the pinned vendored OCCT source with the foundation
and modeling modules needed by the initial primitive, bounds, transform, and
tessellation/topology/boolean API. OCCT is currently pinned to stable release
`V8_0_1`.

## Haxeon integration

`cadkit-core` remains headless and depends only on OCCT and the standard
library. Haxeon consumes its annotated C ABI from above; it is not a core
dependency. The default build produces a shared `libcadkit-core` for
Haxeon's dynamic FFI loader. See [HAXEON_API.md](HAXEON_API.md) for HXI
generation and the runtime smoke test, and [MODELING.md](MODELING.md) for the
fluent modeling API.

## Building OCCT once

Compiling OCCT takes most of an hour, so a build never starts it by accident. CadKit uses a prebuilt install of the
pinned source, found through `CADKIT_OCCT_DIR` or in the shared cache at
`<checkout>/../materia-cache/occt-<source id>-release` (the id is a hash of the content of `third_party/occt`;
`MATERIA_CACHE_DIR` moves the cache). Create it once with:

```sh
core/cadkit/scripts/build-occt-prefix.sh
```

Every checkout and worktree next to that cache then finds it automatically. If it is missing, configuring fails with
that instruction. To compile OCCT as part of one build instead, pass `-DCADKIT_BUILD_OCCT_FROM_SOURCE=ON` (or set the
environment variable of the same name). A changed OCCT pin changes the id, so the old prefix is not reused.

STEP export honors `SOURCE_DATE_EPOCH` (nonnegative Unix seconds, UTC) when set.
This fixes the creation timestamp and numbers generated product/occurrence
identifiers per file for reproducible exports. Normal exports keep the current
creation time and OCCT identifiers. Invalid timestamps are rejected before writing.

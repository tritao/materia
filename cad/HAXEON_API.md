# CadKit Haxeon integration

This directory contains the Haxeon projection of CadKit's C ABI. It is not a
generic Haxe binding and does not add a dependency from `cadkit-core` to
Haxeon.

The checked-in `abi/CadKit.hxi` is portable: one audit across the desktop and
wasm32 targets publishes it for native and Web builds alike. Regenerate it, or
check that it is current, with:

```sh
./scripts/update-haxeon-hxi.sh [--check]
```

The projection uses Haxeon value types for `cad_vec3`, `cad_bounds`, and
`cad_mesh_options`, and closeable owned handles for `cad_shape` and `cad_mesh`.
`materia.cad.Shape` and `materia.cad.Geometry` are the first small semantic façade above
the generated `CadKit` module. `Shape.faces()`, `Shape.edges()`, and
`Shape.vertices()` provide lazy indexed collections of typed `Face`, `Edge`,
and `Vertex` wrappers. These wrappers expose selector-ready surface/curve
metadata without making one native call per collection construction.
Each collection also exposes a typed query builder: face queries can filter by
surface, parallel normal, area, and center; edge queries by curve, length,
parallel tangent, and endpoint; vertex queries by position. Terminal query
operations (`all`, `first`, `unique`, and `count`) consume the query and close
the temporary owner; an unused query can be released with `close()`. Returned
topology wrappers are caller-owned and must be closed. `unique` throws
`SelectionError` with `Empty`, `Ambiguous`, or `Invalid` kind rather than
silently choosing a topology element.

`Shape.tessellate()` returns immutable bulk vertex, normal, and index streams
plus `MeshFaceRange` entries. A range uses the same face index as
`Shape.faces().at(index)`, so `mesh.rangeFor(face)` identifies the index
subrange belonging to that CAD face. Tessellation results are cached per
immutable shape and exact deflection options; closing the shape releases the
cache while already returned mesh values remain valid.
`Shape.massProperties()` reports solid volume, surface area, center of mass,
and centroidal inertia in the shape's current length unit. Inertia has
length-to-the-fifth units for unit density; `inertiaAtDensity()` scales it by
density per cubic length unit.

Modeling methods with an `Operation` suffix retain OCCT result history:
`Operation.resultShape()` returns the new shape, while `Operation.history()`
indexes generated, modified, and deleted topology entries.
`Shape.extrude()` and `Shape.revolve()` sweep a face or wire profile; their
`extrudeOperation()` and `revolveOperation()` variants preserve the same
history information. Revolve axes use an origin, a direction, and a radian
angle.
`Shape.fillet()` and `Shape.chamfer()` apply constant finishing operations to
all edges of a solid in the initial API; their operation variants retain
history in the same way. `Shape.filletEdges()` and `Shape.chamferEdges()` take
an explicit array of selected `Edge` wrappers; their operation variants retain
the same history information and reject edges that do not belong to the source
shape.

The Haxeon-only `materia.cad.parametric` package owns the first document layer:
`Document` manages a dependency DAG of box, cylinder, face, transform,
extrude, revolve, fillet, chamfer, and boolean features. `FaceFeature` extracts
an indexed face profile from a source shape, captures its fingerprint after
the first evaluation, and uses that fingerprint for subsequent remapping;
old documents without a fingerprint still use their stored index initially.
Extrude and revolve features consume that profile (or any custom feature
evaluating to a face or wire). Recompute stages dirty feature results before
replacing committed shapes, and `Transaction` groups
parameter edits for undo/redo. A
`TopologyReference` can own a selected face, edge, or vertex and remap it
after recompute: operation history is preferred, with a geometric fingerprint
fallback. Ambiguous fingerprint matches remain explicitly `Ambiguous` instead
of being guessed. `DocumentCodec` persists the feature graph and topology
fingerprints as versioned JSON and reconstructs a fresh document by
recomputing it; native handles are never serialized. NativeKit is not involved
in this layer. `ReferenceState` distinguishes initially `Resolved` references,
history/fingerprint `Remapped` references, `Deleted` topology, unresolved
references, and ambiguous matches. `Document.lastRemapReport` aggregates those
outcomes for each recompute, including selected-edge failures during staged
evaluation; `RecomputeError.referenceState` identifies a deleted or ambiguous
selection. `FilletFeature` and `ChamferFeature` optionally
own persistent edge references; those references remap against their source
feature while the finishing feature evaluates against staged source shapes.

`Shape.importStep(path)` and `Shape.exportStep(path)` provide the first
headless STEP file boundary. M14 transfers one OCCT shape and intentionally
does not preserve STEP application metadata, assemblies, or parametric
documents; those belong in later layers.

`examples/nativekit/MeshUpload.hx` is intentionally outside the CadKit package
boundary. It shows an application importing both packages and uploading the
three CadKit mesh byte streams through NativeKit GPU buffers.

After configuring CadKit with its default shared-library build, run the
compile-and-runtime smoke test with:

```sh
./scripts/test-haxeon
./scripts/test-haxeon --only "Naming*,ShapeBytesSmoke"
```

`--list` names the suites. Set `HAXEON_ROOT` when Haxeon is not the checkout's `haxeon` submodule, or
`CADKIT_BUILD_ROOT` when the native build is not `build/debug`; it also takes the directory of a built app.

## Modeling layer

`materia.cad.modeling` adds workplanes, curves, sketches, parts, explicit builders,
patterns, richer selectors, and resource scopes. See [MODELING.md](MODELING.md)
and the [mounting plate example](../examples/modeling/MountingPlate.hx).
`SketchFeature` connects rectangle, circle, and slot profiles to the existing
parametric document and its JSON codec.

The document layer also includes loft, sweep, offset, shell, projection, wire,
polyline, and grid features. `SelectionRecipe` persists geometric selection
intent for finishing and shell operations. See the
[editable mounting plate](../examples/modeling/EditableMountingPlate.hx) for
parameter editing, recompute, JSON persistence, and undo/redo.

`materia.cad.parametric.recording.DocumentBuilder` is the explicit bridge from
builder-style construction to a serializable feature graph. Named dimensions
can drive multiple feature parameters and retain their bindings after reload.
`ImportedShapeFeature` embeds STEP text in that graph and imports it again
during evaluation, so a saved document retains its source geometry without
depending on the original file path.

`Document.createSubgraphDefinition()` snapshots another authored feature
document as a reusable definition. Typed definition inputs bind to named
parameters in that graph, and each named output selects a feature result.
Instances apply their overrides to the graph's parameters and retain their own
placement; the first geometry output is the instance's primary shape. These
definitions round-trip through `DocumentCodec`. `InstanceElement.makeUnique()`
copies the definition's inputs and outputs, then reassigns only that instance;
its identity, overrides, and placement remain intact, and the reassignment can
be undone. Registered recipe evaluators
remain available for domain-owned procedural definitions such as BimKit's
window, using the same typed-input and named-output contract.

`Document.createObject()` creates a placeable persistent element with identity
and a name but no feature geometry. Core structural kinds remain geometry,
instance, datum, and object; domain classes are represented by typed
`TypedProperty` values on elements and definitions. Properties support scalar
quantities with units, text and token values, booleans, integers, placements,
and persistent references to elements, definitions, and features. Their type,
unit, token domain, metadata, and JSON-compatible value are stored directly in
`DocumentCodec`, including values whose domain schema is not loaded. Property
edits participate in document transactions and undo/redo, and cloning remaps
references that point back into the cloned document. Removing an element with a
live placement, feature, property, or relationship reference is rejected; an
owning transaction must remove those references first. Typed relationships have
their own persistent identity, type name, source and target element references,
and typed properties, and are serialized with the rest of the document. Layers
can register multiple before and after recompute hooks; the former callback
fields remain as compatibility adapters.

`AssemblyDocuments.fromDefinition(document, definition)` stores an
`AssemblyDefinition` as assembly, component, and occurrence objects. Nested
assembly occurrences retain their referenced definition IDs. Mechanical joints
and couplings are `cadkit.joint` and `cadkit.coupling` relationships between
occurrence objects; their connector names and joint parameters are typed
properties. `AssemblyDocuments.toDefinition(root)` reconstructs the mechanical
definition after document loading or edits. Changing a joint's
`cadkit.assembly.defaultValue` scalar property changes the rebuilt solve.

## Constrained sketches

`materia.cad.sketch` provides an OCCT-independent two-dimensional constraint model
with stable string IDs, construction geometry, explicit workplanes and units,
and separate authored and solved coordinates. `ConstrainedSketch.solve()` uses
bounded damped nonlinear least squares and commits a new solution snapshot only
after convergence. Diagnostics distinguish invalid input, local under- or
full-constraint rank, redundant constraints, and nonconvergent/conflicting
constraints; the latter reports the constraint IDs with significant residuals.
`SketchSession` keeps an editable draft separate from profile construction, so
open or under-constrained geometry can expose solved points and remaining
freedom while conflicting edits retain the last valid solution for preview.

The initial constraint set includes fixed points, coincidence, horizontal and
vertical lines, distance and radius dimensions, equal length/radius, parallel,
perpendicular, angle, concentricity, point-on-entity, tangency, and reflection
symmetry. Tangency supports line-circle, line-arc, circle-circle, circle-arc,
and arc-arc combinations. Arcs retain their authored direction.

Sketch points, radii, and dimensional constraints use the authored sketch
length unit (`mm`, `cm`, `m`, `in`, or `ft`) while solving and editing.
`SketchProfile.build()` converts local geometry to canonical millimetres before
creating native edges, wires, and planar faces; the workplane origin stays in
world millimetres. Constrained-sketch feature dimensions are stored in canonical
millimetres (angles in radians), with persistence converting them back to the
authored sketch unit. Construction entities are
excluded. Open, branching, self-intersecting, empty, and native-invalid
boundaries raise `ProfileError` with entity IDs. Nested loops become holes.

`ConstrainedSketchFeature` integrates constrained profiles with staged document
recompute. Distance, radius, and angle constraints become bindable feature
parameters named `constraint.<id>`. The document codec persists entities,
constraints, solver settings, workplanes, and named bindings. The recording
builder exposes `constrainedSketch()`. See
`examples/modeling/ConstrainedMountingPlate.hx` for one centered, filleted plate
whose width, height, edge clearance, hole radius, and thickness survive
recompute, undo/redo, and JSON reload.


`CompiledAssembly` publishes flattened assembly topology and an `AssemblyKinematics`
model for reuse by `AssemblyState.fromModel`. Its definition, nested records, arrays
and compiled kinematics are read-only after publication. `snapshot(definition)`
protects caller-owned editable data; `takeOwnership(definition)` transfers exclusive
ownership and avoids copying already-flat data. New authored topology requires a new
compiled assembly. States share that topology while owning joint coordinates, root
pose overrides and evaluation buffers independently. `new AssemblyState(definition)`
continues to snapshot editable input for compatibility.

### Explicit shape refinement

Call `Part.refined()` when a part is finished, before producing its mesh and STEP
export. `Shape.refined()` and `Shape.refineOperation()` expose the same operation
for lower-level callers. The input remains owned by the caller and unchanged.
Refinement uses OCCT same-domain unification in safe-input mode; it merges redundant
faces/edges, without repairing invalid topology or joining separate solids. The
native operation checks validity, solid count, bounds, area and volume before
publishing its result.

Use the returned part for both preview tessellation and export. Refinement is
explicit rather than performed after every boolean, so intermediate modeling
history and selections remain available. Its operation history preserves merged
face names as aliases and carries threaded-face metadata through the usual
`Operation` path. Redundant removed edges are reported as deleted; an eliminated
seam cannot remain a selectable edge. Named selections resolve to the merged face,
whose extent/centroid may change. Author face-derived connector placements after
finalization, or revalidate such placements; explicit assembly connector frames
are not modified by this operation.

Run the focused integration checks from the repository root:

```sh
./haxeon/scripts/haxeon run --project=cadkit/haxe/tests/haxeon-refinement.json
```

# ArchKit TODOs

## Integration and regression coverage

- [ ] Integrate the remaining plan dimension and viewport changes with the committed constraint model. Keep unrelated editor work separate.
- [ ] Verify a clean checkout can build the desktop editor and run the native, WebAssembly and viewport suites.
- [ ] Preserve the current orthogonal workflows in regression tests. Cover shared boundaries, constrained openings, undo, reopening and drawing output.

## Deferred — angled walls and arbitrary planar geometry

Revisit when a project needs a non-orthogonal footprint. Keep the existing rectangular editing workflow working throughout.

### 1. Audit and define geometry operations

- [ ] Inventory points, vectors, segments, arcs, curves, local coordinate systems and tolerances in CadKit, DrawingKit, BIMKit and ArchKit before adding abstractions.
- [ ] Establish shared conventions for projections, intersections, offsets and stable geometric references. Keep building-specific rules in ArchKit.
- [ ] Test reversed strokes, nearly parallel lines, coincident endpoints and tolerance boundaries.

### 2. Author angled walls

- [ ] Draw and snap straight walls at arbitrary angles. Resolve mitres, corners and T-junctions.
- [ ] Position doors and windows along the host baseline. Preserve IDs and driving dimensions when walls move or rotate.
- [ ] Support angular measurements and constraints. Reject incompatible edits atomically.

### 3. Derive rooms, floors and drawings

- [ ] Detect closed polygonal footprints and retain room identity through edits.
- [ ] Derive usable area, perimeter, floor assemblies and material quantities from the same boundaries.
- [ ] Verify a non-rectangular building with a shared partition and hosted opening across plan, 3D, sections, elevations, schedules and exported sheets. Repeat after editing, undo and reopening.

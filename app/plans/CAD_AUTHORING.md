# CAD authoring roadmap

> **Active kernel & direct-modeling roadmap:** see
> [`core/cadkit/ROADMAP.md`](../../core/cadkit/ROADMAP.md) for current status
> of `C-1..C-4` and Direct Modeling Waves 1–2 (`S-1..S-10`, including in-context
> part editing `S-5`, tape measure guides `S-6`, live section plane `S-7`,
> paint-bucket materials `S-8`, X-Ray `S-9`, and protractor/emboss `S-10`).

The first end-to-end target is a mounting bracket. Draw and constrain its profile,
extrude it, drill mounting holes and finish the edges. Change the profile width,
rebuild the bracket and reopen the saved file. The holes and edge treatments
must still refer to the intended geometry.

## Ownership

- HXON is the editable source for a part. Store stable block IDs, units, formulas
  and named references or geometric queries. Keep transient picks, rollback and previews in memory.
- CadKit evaluates the feature graph, solves sketches and resolves topology.
  Use the [shared sketch editor](SKETCH_UNIFICATION.md) for all sketch owners.
- Materia translates gestures into commands. A timeline action, a viewport
  action and an inspector action should reach the same edit session.
- MachineKit supplies component definitions and domain knowledge. Exercise
  common operations with its [feature parts](../../machinekit/FEATURE_PARTS_PLAN.md).

## 1. Edit a part in context

- [x] Timeline rollback, suppression, dependency-checked reorder and face selection.
- [x] Edit sketches and extrusion depths with a cancellable preview and diagnostics.
- [x] Open the selected face's editable operation by double-clicking in the viewport.
- [ ] Offer context actions for rename, dependency inspection and safe deletion.
- [ ] Drive the same depth preview from a viewport handle and the numeric field.
- [ ] Edit named parameters and formulas while protecting dependent expressions.

## 2. Model the bracket

- [x] Project geometry, sketch on a face, pad and pocket.
- [x] Create and resize a fillet or chamfer on one uniquely identifiable line or circle.
- [x] Place and edit through, blind, counterbored and countersunk holes.
  Verify both position and diameter after a width edit.
- [x] Use stable feature IDs and named faces for sketches and holes on
  stepped and recessed surfaces. Reject ambiguous picks and preserve legacy queries.
- [x] Replace a single named reference in an open part. Pick on the input
  solid and preview the rebuilt part. Commit both edits in one undo step.
- [x] Open recoverable parts on a supporting solid and repair several named picks together.
- [x] Extend named picks to edge treatments and projections, retaining
  geometric queries for intentional sets of edges.
- [x] Edit and preview explicit fillet and chamfer sets with individual named picks.
- [x] Create and edit revolves and booleans with explicit input selectors and preview.
- [ ] Pick a construction line or model edge as a persistent revolve axis.
- [x] Add linear and circular solid patterns, mirrored solids and patterned boolean tools.
- [ ] Repeat individual operations on an existing body, including holes and pockets.
- [x] Shell and draft one named planar face with live preview and reference repair.
- [ ] Support sets of opening faces and drafted walls.
- [x] Sweep along a profile or named edge and loft ordered profiles with smooth or ruled spans.
- [x] [Review the reducer and tube elbow](CAD_WORKFLOW_REVIEW.md) through
  upstream edits, reference failures, repair, save and reopen.
- [x] Share typed HXON indexing between root and body features. Extract ordered
  section editing while retaining the existing preview and transaction.
- [ ] Highlight the selected guide curve and section origin during a sweep.
- [x] Support planar multi-edge guides through the shared constrained sketch.
  Verify [the bent tube](../../cadkit/examples/bent-tube.part.hxon) through
  dimension changes, rollback, undo and reopening.
- [ ] Extend guide authoring to non-planar paths and explicit section orientation.

## 3. Regeneration and repair

The [tube elbow](../../cadkit/examples/tube-elbow.part.hxon) exercises two
sweeps with a shared guide. Opening the broken file, cancelling, staging
both picks, undoing, redoing and saving are covered by `recoverElbow`.
A blocked consumer is checked again after its producer is repaired.
Further work includes diagnosing missing producers and showing the
dependency chain for blocked operations.

Apply [topological naming](../../cadkit/plans/TOPOLOGICAL_NAMING.md) as each new
operation lands. Test upstream edits that split, remove or move a referenced face.
Surface ambiguous references with a repair pick and a preview of affected features.
Profile larger histories before changing incremental evaluation or mesh caching.

## 4. Assemble components

Reference reusable parts from an assembly. Allow independent instance placement
and variant overrides. Validate joints, motion and BOM quantities against a
MachineKit mechanism. Keep shared definition changes distinct from instance edits.

## 5. Document and manufacture

Derive dimensioned views and sections from the same evaluated part. Carry the
bracket through [sheet metal](../../cadkit/plans/SHEET_METAL.md) or a machined
toolpath as appropriate. Verify that changing a driving dimension invalidates
dependent outputs.

## Acceptance checks for each command

Preview without changing committed source. Reject invalid input without losing
the last valid shape. Cancel must restore the original model. Apply must make
one undoable edit and preserve unrelated HXON text. Save and reopen, compare
geometry and references, then test the command in the desktop viewport.

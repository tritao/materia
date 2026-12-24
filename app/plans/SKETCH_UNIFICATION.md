# One sketch editor for Materia

Migration • 2026-12-22 • [Authoring ownership](../../componentkit/ADR-002-project-and-feature-authoring.md)

## Decision

Use **Edit sketch → work in a draft → Apply or Cancel** for every sketch. Both
document owners use [SketchDraft](../src/editor/SketchDraft.hx), the
[controller](../src/editor/SketchEditController.hx), [commands](../src/editor/SketchCommands.hx)
and [panel](../src/editor/SketchPanel.hx). Each gesture enters draft history.
Apply regenerates the part and creates one project edit for the whole session.

## Document ownership

| Concern | CAD | HXON part |
|---|---|---|
| Target | [CadSketchEditSession](../src/CadSketchEditSession.hx) tracks a new or existing feature | [PartSketch](../src/PartSketch.hx) exposes the accepted sketch and labels |
| Publication | [EditorScene](../src/EditorScene.hx) adds or replaces a feature | [HxonPartProject](../src/HxonPartProject.hx) installs staged source snapshots |
| Recovery | SketchDraftCodec stores a draft in a scene | Part files store accepted source only |

Both paths already use CadKit's ConstrainedSketch, solver and geometry. Keep those. Preserve standalone CAD and code-generated parts. Each feature has exactly one owner. For an HXON part the file owns the feature, and a regenerated CadKit feature is derived. Never update both independently. No Haxeon API changes or project format conversion are required.

## Boundaries

- **CadKit** owns the sketch model, tools, selection, inference, constraints, drag solving, diagnostics and draft undo. Move useful behavior from the prototype here when it is generic. Keep syntax and file operations outside the solver.
- **Materia** owns one active editing session, viewport input and drawing, the command registry, panel, focus, shortcuts and project history. Separate the selected sketch and its read-only annotations from an active draft. Merely opening a part must leave project undo available.
- **Document owners** open a draft and accept a candidate. Start with two concrete owners and extract only the boundary they actually share. Opening supplies a stable target, base revision, authored sketch, SketchSpace, and supported edits including field locks. Applying receives the original and final authored snapshots plus the base revision. It returns success or actionable diagnostics. The owner stages regeneration before publication. Keep the existing CAD new-feature path and HXON existing-feature path distinct inside their owners.
- **HXON mapping** belongs with [HxonSketch](../../cadkit/haxe/src/cadkit/parametric/HxonSketch.hx). Translate changes to authored IDs, fields and relationships into lossless HXON edits. Allocate persistent IDs once for new draft objects and remap their references together. Preserve unrelated source, comments, units, formulas and unchanged seeds. Validate edits against the owning schema even when invoked by a shortcut. Never serialize a solved sketch wholesale.

## One editing lifecycle

1. Open from the feature tree or part hierarchy. Resolve identity and placement once, including CAD object transforms and HXON model units. Reject a stale or unavailable target.
2. Route all pointer and keyboard events through the shared controller. A preview is disposable. A completed gesture is one draft undo step. Escape cancels the gesture first. Draft undo never falls through to project undo.
3. Allow temporary invalidity and display diagnostics. Disable unsupported operations with a reason. Check representability again at Apply. Where a feature requires a closed profile, enforce that at publication. Keep explicit fixed-anchor relocation, formula locks and dependency warnings.
4. Apply against the original revision. Validate the candidate, regenerate downstream features and compare the reopened solution with the intended geometry. Publish geometry and source together through the existing project history. A failure keeps the draft editable and the accepted source, geometry and history unchanged.
5. Cancel discards the draft and releases capture, caches and native resources. A dirty draft needs Apply, Discard or Stay before switching targets or closing. Save must offer to apply first or return to editing. Preserve existing scene draft recovery and dirty tracking. Never silently write an unfinished draft into a part file.

## Migration order and exit checks

### 1. Extract the existing draft boundary

- [x] Add characterization tests for CAD new and existing features, local undo, Cancel, failed Apply, scene draft restore and project undo. Keep the HXON gesture tests running.
- [x] Split the editor and draft lifetime out of CadSketchEditSession. Let SketchEditController consume that shared draft. Keep CadDocumentSession, feature indices, scene object lookup and history installation in the CAD owner. Pass SketchSpace in explicitly.
- [x] Run the controller against an in-memory sketch without a CAD document. Verify input, selection, solved overlay, undo and cleanup. No user-visible change in this commit.

[SketchDraft](../src/editor/SketchDraft.hx) owns the editor and releases its picking resources on close. The controller receives a placement provider and refresh callback. [SketchSceneTests](../tests/src/tests/SketchSceneTests.hx) exercises the controller without a document. [CadPlateWorkflowTests](../tests/src/tests/CadPlateWorkflowTests.hx) covers CAD publication, rejected Apply and draft recovery.

### 2. Prove the boundary with one HXON dimension

- [x] Open the lug through the shared controller. Edit Reach, undo locally, Apply, undo at project level, redo, save and reopen. Repeat with a formula, a stale revision and a failed regeneration.
- [x] Route the dimension label and keyboard through the same command path. Keep inspector changes outside a draft revision-safe. Remove the replaced HXON dimension input path when this works. Avoid a second live editor during migration.

[HxonSketchDraft](../src/HxonSketchDraft.hx) checks the selected sketch and base revision before publication. The viewport uses the existing sketch controller, overlay and Apply and Cancel commands. [HxonDocumentSessionTests](../tests/src/app/HxonDocumentSessionTests.hx) covers multi-dimension drafts, local and project history, unit conversion, stale and formula guards, and recovery after failed regeneration.

### 3. Publish complete drafts and retire parallel tools

- [x] Generalize HxonProfileInsert, HxonProfileDelete and HxonSketchMove into source mapping and validation for a complete draft. Reuse std.document and std.schema transactions. Stage mixed structure and literal edits privately, re-resolving IDs after structural changes. Publish once. Insert then delete must produce no source change or history entry.
- [x] Move guide creation, anchor relocation, contour selection and deletion previews into shared commands. Preserve fixed anchors, driving dimensions, shared endpoints, midpoint and point-on-curve bindings. Keep the existing CAD editor's ordinary selection and deletion available where valid.
- [x] Run one mixed session with a guide, attached hole, move and dimension change. Compare solved points, hole position, volume and source after reopen. Repeat with centimetres, multiple sketches and a transformed CAD object. Verify cancel, exact undo and redo, rejected deletion and formula protection.
- [x] Switch HXON to the shared panel. Delete PartSketch's gesture state, hierarchy tool buttons, drawPartProfile, movePartSketch and separate sketch painting and key handling. Keep hierarchy target selection and HXON diagnostics. Verify desktop pointer capture, Escape, label hit testing and rendering.

[HxonSketchPatch](../../cadkit/haxe/src/cadkit/parametric/HxonSketchPatch.hx)
compares the opening and final snapshots. It maps temporary IDs together, stages
structural changes, then resolves literal edits against the updated source.
The owner checks regenerated points and radii before installing history.
The HXON tool set currently covers Select, Line, Arc, Rectangle, Circle, Dimension, Guide, Move,
Trim, Extend, Split, Fillet, Chamfer, Mirror, Offset, Linear pattern, Circular
pattern and Remove contour. Ordinary CAD selection and deletion remain available.

### 4. Open existing constraints and tools incrementally

- [x] Exercise the existing constraint commands, symbols, remaining degrees of freedom and conflict repair against both owners. Enable a command for HXON once its complete output survives Apply and reopen. Track missing schema coverage separately.
- [x] Test an open chain, close it, Apply, and reopen. Check unsupported tools through panel, shortcuts and paste. Add new authoring features only through the shared path.

The shared panel and command dispatcher use the same availability checks. HXON
supports coincident (including point on curve), horizontal, vertical, auto,
parallel, perpendicular, tangent, equal, midpoint, fix, collinear, concentric
and symmetry about a line or point. The solver panel
shows degrees of freedom, constraints and suggested repairs. Automatic repairs
may remove only constraints created in the current HXON draft. Explicit contour
removal still requires confirmation.

[HxonDocumentSessionTests](../tests/src/app/HxonDocumentSessionTests.hx) exercises
a failed open chain, closure, typed length, paired relationships, undo, save
and reopen. [SketchSceneTests](../tests/src/tests/SketchSceneTests.hx) exercises
symbols, degrees of freedom and undoable conflict repair in both draft modes.

### Remaining HXON coverage

- [x] Extend the [schema](../../cadkit/schemas/parametric.schema.hxon), reader
  and writer together for angle, collinear, concentric and symmetric constraints.
  HXON stores angular quantities with units. CadKit uses radians and the editor
  displays degrees. Line and arc dimensions refer to construction lines by ID.
- [x] Support authoring arcs after testing direction, tangent chains and the
  arc tool's numeric fields. Existing arc blocks remain readable.
- [x] Support every Dimension tool mode and persist reference flags. The stored
  quantity on a reference is the creation value. Display the solved measurement.
- [x] Persist construction flags on lines, circles and arcs. Preserve unrelated
  source fields and reject changes to formula-driven flags.
- [x] Enable the draft-local CadKit clipboard. Paste remaps internal references
  and leaves fixed anchors behind. Verify the copied relationships after Apply.
- [x] Enable Fully define through the shared solver. Verify a pasted center
  reaches zero degrees of freedom despite unrelated redundant constraints,
  survives Apply and reopens with its dimensions.
- [x] Persist Trim, Extend and Fillet through the same patch. Check endpoint
  references, circle-to-arc conversion, comments, expression guards and
  tangency on reopen. Check the regenerated solid volume to catch reversed arcs.
- [x] Reopen a chamfer, mirrored hole and rounded offset together. Verify
  both setbacks, symmetry, equal radii and volume. Offset measures from the
  chosen chain and shares endpoint IDs between adjacent lines and arcs.
- [x] Persist pattern point relationships using translated and rotated
  constraints. Verify a pitch edit after reopening, a shared pivot, and
  line and arc splits that preserve the extrusion.
- [x] Persist pattern identity and ordered entity and constraint IDs in
  CadKit documents, editor drafts and HXON. The shared Sketch panel edits
  count, step dimensions, angle and pivot. Regeneration uses the existing
  solver links. Retain surviving IDs and refuse removal of referenced copies.
  Keep older ungrouped relationships intact without inferring membership.
- [x] Highlight related curves while preserving individual selection. Support
  explicit group selection, deleting copies and dissolving links at the solved
  pose. Persist ownership of generated guides and pivots, and retain helpers
  that other geometry still uses.
- [ ] In Haxeon’s shared schema writer, shorten converted literals when the
  shorter text evaluates to exactly the same quantity. For example, a −60°
  edit can currently serialize as `-59.99999999999999deg`.

### Reproducing the preview

HXON files store authored coordinates and constraints. An underconstrained sketch
can settle into different positions if a previous solution is used as the
starting point. HXON drafts solve each accepted edit from authored coordinates,
as reopening the source does. CAD retains its previous-solution behavior.
The final geometry comparison still guards publication. Regression cases cover
a clockwise sweep edit and a tangent chain with an inferred horizontal edge.

## Pattern editing

CadKit computes the same placements for tool previews, field previews and
committed copies. The viewport transforms cached seed curves. Preview state
stays outside the draft and history. The inspector and removal commands use
the same dependency query, with the retained count determining which copies
are safe to keep.

## Completion standard

A given sketch has one active editor, one gesture handler, one command path and one history destination at a time. Both owners pass the same interaction tests. Document-specific tests cover only ownership, compatibility, validation, recovery and publication. A new consumer supplies its sketch context and acceptance rules without adding viewport branches. Retire migration scaffolding once both owners pass.

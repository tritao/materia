# One sketch editor for Materia

Proposed migration • 2026-12-22 • [Authoring ownership](../../componentkit/ADR-002-project-and-feature-authoring.md)

## Decision to make

Use **Edit sketch → work in a draft → Apply or Cancel** for every sketch. Start with the existing CAD editor. An HXD part should open that editor with a different source of geometry and a different way to publish the result. A new constraint or drawing tool should need one interaction implementation.

The original HXD workflow regenerated the part and entered project history after each gesture. In the shared workflow a gesture enters draft history. Apply regenerates the part and creates one project edit for the whole session. Users can draw an open chain, fix a conflict or temporarily remove an edge without breaking a downstream extrusion. Show the pending state and Apply and Cancel controls throughout. Keep current behavior until the replacement passes the migration checks.

## Where the paths diverge

| Concern | Existing CAD path | HXD part path | Destination |
|---|---|---|---|
| Draft and tools | [CadSketchEditSession](../src/CadSketchEditSession.hx) creates a SketchEditor | [PartSketch](../src/PartSketch.hx) creates another and manages extra modes | One active draft and [SketchEditor](../../cadkit/haxe/src/cadkit/sketch/edit/SketchEditor.hx) |
| Commands and input | [SketchEditController](../src/editor/SketchEditController.hx), [SketchCommands](../src/editor/SketchCommands.hx), [SketchPanel](../src/editor/SketchPanel.hx) | HierarchyPanel buttons and separate viewport branches | One controller, command set, panel, picker and overlay |
| Publication | [EditorScene.applySelectedSketchEdit](../src/EditorScene.hx) adds or replaces a feature | [HxdPartProject](../src/HxdPartProject.hx) installs staged source snapshots | One Apply command delegated to the owning document |
| Recovery | SketchDraftCodec stores a draft in a scene | Part files store accepted source | Keep recovery separate from accepted authoring data |

Both paths already use CadKit's ConstrainedSketch, solver and geometry. Keep those. Preserve standalone CAD and code-generated parts. Each feature has exactly one owner. For an HXD part the file owns the feature, and a regenerated CadKit feature is derived. Never update both independently. No Haxeon API changes or project format conversion are required.

## Boundaries

- **CadKit** owns the sketch model, tools, selection, inference, constraints, drag solving, diagnostics and draft undo. Move useful behavior from the prototype here when it is generic. Keep syntax and file operations outside the solver.
- **Materia** owns one active editing session, viewport input and drawing, the command registry, panel, focus, shortcuts and project history. Separate the selected sketch and its read-only annotations from an active draft. Merely opening a part must leave project undo available.
- **Document owners** open a draft and accept a candidate. Start with two concrete owners and extract only the boundary they actually share. Opening supplies a stable target, base revision, authored sketch, SketchSpace, and supported edits including field locks. Applying receives the original and final authored snapshots plus the base revision. It returns success or actionable diagnostics. The owner stages regeneration before publication. Keep the existing CAD new-feature path and HXD existing-feature path distinct inside their owners.
- **HXD mapping** belongs with [HxdSketch](../../cadkit/haxe/src/cadkit/parametric/HxdSketch.hx). Translate changes to authored IDs, fields and relationships into lossless HXD edits. Allocate persistent IDs once for new draft objects and remap their references together. Preserve unrelated source, comments, units, formulas and unchanged seeds. Validate edits against the owning schema even when invoked by a shortcut. Never serialize a solved sketch wholesale.

## One editing lifecycle

1. Open from the feature tree or part hierarchy. Resolve identity and placement once, including CAD object transforms and HXD model units. Reject a stale or unavailable target.
2. Route all pointer and keyboard events through the shared controller. A preview is disposable. A completed gesture is one draft undo step. Escape cancels the gesture first. Draft undo never falls through to project undo.
3. Allow temporary invalidity and display diagnostics. Disable unsupported operations with a reason. Check representability again at Apply. Where a feature requires a closed profile, enforce that at publication. Keep explicit fixed-anchor relocation, formula locks and dependency warnings.
4. Apply against the original revision. Validate the candidate, regenerate downstream features and compare the reopened solution with the intended geometry. Publish geometry and source together through the existing project history. A failure keeps the draft editable and the accepted source, geometry and history unchanged.
5. Cancel discards the draft and releases capture, caches and native resources. A dirty draft needs Apply, Discard or Stay before switching targets or closing. Save must offer to apply first or return to editing. Preserve existing scene draft recovery and dirty tracking. Never silently write an unfinished draft into a part file.

## Migration order and exit checks

### 1. Extract the existing draft boundary

- [x] Add characterization tests for CAD new and existing features, local undo, Cancel, failed Apply, scene draft restore and project undo. Keep the HXD gesture tests running.
- [x] Split the editor and draft lifetime out of CadSketchEditSession. Let SketchEditController consume that shared draft. Keep CadDocumentSession, feature indices, scene object lookup and history installation in the CAD owner. Pass SketchSpace in explicitly.
- [x] Run the controller against an in-memory sketch without a CAD document. Verify input, selection, solved overlay, undo and cleanup. No user-visible change in this commit.

[SketchDraft](../src/editor/SketchDraft.hx) owns the editor and releases its picking resources on close. The controller receives a placement provider and refresh callback. [SketchSceneTests](../tests/src/tests/SketchSceneTests.hx) exercises the controller without a document. [CadPlateWorkflowTests](../tests/src/tests/CadPlateWorkflowTests.hx) covers CAD publication, rejected Apply and draft recovery.

### 2. Prove the boundary with one HXD dimension

- [x] Open the lug through the shared controller. Edit Reach, undo locally, Apply, undo at project level, redo, save and reopen. Repeat with a formula, a stale revision and a failed regeneration.
- [x] Route the dimension label and keyboard through the same command path. Keep inspector changes outside a draft revision-safe. Remove the replaced HXD dimension input path when this works. Avoid a second live editor during migration.

[HxdDimensionDraft](../src/HxdDimensionDraft.hx) maps changed literal distances and radii to one HXD edit. The viewport uses the existing sketch controller, overlay and Apply and Cancel commands. [HxdDocumentSessionTests](../tests/src/app/HxdDocumentSessionTests.hx) covers multi-dimension drafts, local and project history, unit conversion, stale and formula guards, and recovery after failed regeneration. Drawing, movement and deletion still publish per gesture until phase 3.

### 3. Publish complete drafts and retire parallel tools

- [ ] Generalize HxdProfileInsert, HxdProfileDelete and HxdSketchMove into source mapping and validation for a complete draft. Reuse std.document and std.schema transactions. Stage mixed structure and literal edits privately, re-resolving IDs after structural changes. Publish once. Insert then delete must produce no source change or history entry.
- [ ] Move guide creation, anchor relocation, contour selection and deletion previews into shared commands. Preserve fixed anchors, driving dimensions, shared endpoints, midpoint and point-on-curve bindings. Keep the existing CAD editor's ordinary selection and deletion available where valid.
- [ ] Run one mixed session with a guide, attached hole, move and dimension change. Compare solved points, hole position, volume and source after reopen. Repeat with centimetres, multiple sketches and a transformed CAD object. Verify cancel, exact undo and redo, rejected deletion and formula protection.
- [ ] Switch HXD to the shared panel. Delete PartSketch's gesture state, hierarchy tool buttons, drawPartProfile, movePartSketch and separate sketch painting and key handling. Keep hierarchy target selection and HXD diagnostics. Verify desktop pointer capture, Escape, label hit testing and rendering.

### 4. Open existing constraints and tools incrementally

- [ ] Exercise the existing constraint commands, symbols, remaining degrees of freedom and conflict repair against both owners. Enable a command for HXD once its complete output survives Apply and reopen. Track missing schema coverage separately.
- [ ] Test an open chain, close it, Apply, and reopen. Check unsupported tools through panel, shortcuts and paste. Add new authoring features only through the shared path.

## Completion standard

A given sketch has one active editor, one gesture handler, one command path and one history destination at a time. Both owners pass the same interaction tests. Document-specific tests cover only ownership, compatibility, validation, recovery and publication. A new consumer supplies its sketch context and acceptance rules without adding viewport branches. Retire migration scaffolding once both owners pass.

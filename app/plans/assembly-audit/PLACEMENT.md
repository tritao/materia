# Assembly placement review

25 December 2026 · Reviewed against `ec9b80613` alongside the linked-part freedom and parent-picking changes. This note records the engineering decisions after an independent Claude Fable 5.2 source review. It builds on [the assembly audit](README.md) and [the integration review](WAVE3.md).

The review covered the mechanical editor, assembly authoring and the boundary with CAD and project data. It did not audit the entire Haxeon, AEC, robotics or simulation stack. The recommendations below have different levels of evidence and are not a migration commitment.

## Ownership

Keep a single editing authority for any given design. Keep the existing package boundaries. The main risk is implementing each new assembly feature twice.

| Concern | Current owner | Decision |
|---|---|---|
| Source, typed components and links | Haxeon, ComponentKit, ProjectKit | Preserve expressions, comments, identity and link provenance. |
| Linked mechanical parts | MachineKit authoring, `RecipeDocument` and `AxisDriver` | Author new linked-part mate edits in HXON through `RecipeProject.apply`. |
| Generated projects | `ProjectAssemblyMates` and CadKit's `AssemblyMateSolver` | Preserve connector and overlay round trips. Keep this path available for generated projects. |
| Evaluated assembly | `RecipeProjection`, MachineKit's `AssemblyView` and ProjectKit records | Use it for reads and revision checks. Never write evaluated occurrences back as a second design. |
| Editor | Materia sessions, Inspector, viewport and SceneKit | Own the gesture, display and history. Keep mechanical rules in MachineKit. |
| Buildings | ArchKit, BIMKit and generators | Retain building intent. Share placed pieces only when a consumer needs them. |

## What changes now

Fable recommended a single freedom contract. The two paths answer different questions. A generated assembly has a solver report for the system and a list of movable parts. For a linked part, the Inspector describes motion left by its own directed mates relative to its parents. A placement formula can disable an arrow even if no mate constrains that coordinate. A tilted cylinder can allow one slide whose direction differs from the world coordinate used to control it.

Use `RecipeDocument.placementDriver` for direct placement and `PlacementFreedom`. The latter reports free motions, handles and declared joint motion separately. Keep this query beside the editable source. `AssemblyViewOccurrence.directed` does not identify placement expressions or distinguish an unlocked cylinder twist from a fixed one. Feeding the flattened view into the general solver would lose those semantics.

Parent-face picking reuses the viewport pick lifecycle and `RecipeDocument.editFace(SetParent)`. The support must match the existing axis and side. Preserve the gap, child, ID and one-step undo. Leave the generated overlay untouched.

## Recommended sequence

1. **Verify preview and commit parity.** Compare the pending and accepted pose, twist, offset, end choices and enabled controls on a tilted bore and a face-plus-cylinder fixture. Include cancel, undo and stale revisions. Document intentional differences such as suppressing rotation while a pending face alignment must remain valid. Share the motion calculation used by `RecipeHandles.updatePreview` and `PlacementInterference.move` before extending it to dependent parts.
2. **Keep one solved recipe for pending cylinder edits.** See the insertion changes below. Measure preparation cost and native object lifetime before considering any change that keeps a projection across gestures.
3. **Compare solid overlap implementations independently.** Exercise `PosedParts.commonVolume`, `InterferenceCheck.plainVolume` and FramingKit's `SolidInterference.overlap` on touching, tiny, empty, threaded and invalid solids. Extract raw volume to CadKit only if the implementations agree on geometry and resource ownership. Preserve each domain's box margins, tolerances, engagement rules and treatment of invalid results. Keep distance queries in CollisionKit separate.
4. **Consider session extraction last.** If changes repeatedly miss cleanup on undo, refresh, tab switch or disposal, group recipe drafts and reports behind one lifecycle in `ProjectDocumentSession`. Avoid mirroring the complete generated-project controller merely for symmetry.

Before migrating any generated overlay, prove lossless behavior for existing connector definitions, general planar, parallel and perpendicular mates, saved joints and regeneration. A new assembly package or universal graph has no demonstrated consumer here.

## Follow-up after the consolidation pass

An independent Fable 5.2 review of `385b3c6e4` examined whether the two assembly paths should eventually share an authoring model. The recommendation here supersedes the proposed conversion in [the early consolidation plan](../ASSEMBLY_CONSOLIDATION.md).

### Keep two editing contracts

A linked recipe records how a part is placed. A generated project records configuration and user additions to a generated mechanism. Preserve both contracts while their observable semantics differ. Share data at the point where a consumer can use it without guessing the author's intent.

| Question | Linked mechanical recipe | Generated project |
|---|---|---|
| What gets edited? | HXON fields and relations via `RecipeProject.apply` | Generator inputs, overlay connectors, mates and joints, initial state and dependent-joint choices via `ProjectPersistence.projectSaveData` |
| What moves? | A directed rule supplies each owned coordinate. A drag edits a source parameter. | A geometric constraint can rotate or move parts together. A drag can change the live configuration independently of the saved initial pose. |
| What can fail? | Duplicate coordinate writers, cycles, missing support, unresolved travel | Missing geometry witnesses, invalid mechanisms, numerical conflicts or singularities |
| What identifies a part? | Authored ID and occurrence path in an accepted revision | Generated occurrence ID and face descriptors used to reframe connectors after regeneration |

[AssemblyConvergenceTests](../../tests/src/tests/AssemblyConvergenceTests.hx) supplies the deciding examples. A tilted child can lose its required flat support in a directed face mate. A general planar mate can level that child. Zero twist and omitted twist are different instructions on a cylinder. Agreement on a single starting pose cannot justify replacing either solver. Keep `AssemblyContract.resolve` concerned with document routing. Keep generated mechanisms usable with live jogs, dependent joints and couplings.

Reuse ProjectKit records for evaluation, CadKit joint conversion and the shared viewport picking lifecycle. Avoid adding a second editable copy of an assembly. Require a real consumer and a round-trip fixture before adding another shared contract. `ProjectDocumentSession.assemblyAuthority()` derives the editing contract from the active session. Commands and face picking use that decision. A suspended generated assembly has no editing authority. Test command enablement and invocation together when adding operations.

### Consolidation implemented

- A placement gesture now produces a SpatialKit rigid transform in world millimetres. Recipe previews, joint previews and moving-part interference checks convert that value at their respective boundaries. A pending insertion uses the same slide calculation for tilted travel. The committed recipe is evaluated independently.
- CadKit's `Part.intersectionVolume` owns the temporary solid intersection. FramingKit retains its absolute volume cutoff. MachineKit retains engagement allowances and its own tolerance. Live preview still uses an unkeyed shape boolean so a drag does not record an operation per pose.
- [PartInsertion](../../src/PartInsertion.hx) keeps the last successfully solved cylinder recipe. It disposes the temporary projection after each solve. A drag updates the displayed pose. The next mate edit or commit reconciles the travel axis with that pose and any added or released face constraint. Releasing the cylinder keeps the displayed pose, including tilt. Commit checks the linked parts on disk and publishes the candidate in one undo step.
- [DesignProjectTests](../../tests/src/tests/DesignProjectTests.hx) covers travel through a twist edit and commit, releasing a face constraint before changing twist, rejected edits, tilted insertion and undo.
- During a linked placement drag, `AssemblyRelations.usedBy` selects the group preview when a part has dependents. After 100 ms of stillness, the editor evaluates the same recipe proposal used for commit. It compares world placements, checks every pair involving a moving occurrence once, and sends detached transforms to the viewport. The temporary projection is disposed before the editor returns. An invalid proposal gives an incomplete check. Standalone placement and insertion retain their direct previews.
- Group evaluation runs on the editor thread. Measure pauses on large linked assemblies before increasing the sampling rate.
- Joint controls and placement handles use the same sampling, reporting and cleanup in `RecipeHandles`. [JointControlTests](../../tests/src/tests/JointControlTests.hx) exercises both slides and turns against a stationary obstacle, then compares preview volumes with the accepted assembly.

### Rigid followers

A linked part can declare its reference frame with `parent` on its existing placement. The editor converts the child’s current world pose into the chosen parent frame on attach, or into world coordinates on detach. The recipe remains the source of truth. The inspector and handles edit literal placement fields in the authored frame through `editablePlacementValue` and `setEditablePlacement`. The world placement API rejects attached parts to keep world-space mate operations separate. A rigid follower has zero free motion even when its authored offsets are editable.

The handles use the solved parent plane for translation, snap projection and yaw. The yaw axis passes through the child origin. `DesignProjectTests.mountedHandles` exercises a tilted parent, preview and commit, undo, cancellation and a saved inspector edit beside a formula.

MachineKit resolves parent chains in dependency order after solving mates and joints. Each rigid link contributes the same local transform to CAD and the fixed joint in the published assembly. Separate part definitions can therefore move together. Cycles, missing or suppressed endpoints and competing mate drivers fail before publication. Nested placement-only assemblies resolve their local chains before composing the enclosing transform.


In a pattern with `space = "seed"`, each active slot has a constant transform relative to the seed. The CAD placement uses `seed × step`. The published assembly represents that same transform as a fixed joint from the seed to the copy. A suppressed slot creates neither an occurrence nor a joint. The source pattern remains the only editable definition.

Legacy patterns use `step × seed` in world coordinates. This generally gives a different result when the seed rotates. Keep the restriction on world patterns and on face or concentric mates measured from a jointed parent. Each new follower type must agree across the published assembly and a recipe rebuild.

[JointControlTests](../../tests/src/tests/JointControlTests.hx) compares runtime poses with rebuilt linear and circular patterns at intermediate joint values and both limits. The viewport cases compare interference volumes and a point away from each moving part’s axis before and after commit.


### Recovering saved joints after generator changes

The [pin and plate regression](../../tests/src/app/MatesAndPressBrakeProjectTests.hx) simulates a lost component by changing a connector reference in a temporary saved scene. The original loader fell back to the generator definition. Validation of the saved dependent-joint choice then failed before state decoding could check the missing coordinate.

- On open, if the generator still supplies an assembly but the overlay containing joints fails to resolve, [ProjectPersistence](../../src/ProjectPersistence.hx) displays the generator pose and reports the problem. Joint editing pauses. Saving retains the original overlay, initial state and dependent choices together.
- [ProjectAssemblyController](../../src/ProjectAssemblyController.hx) checks the suspended joint coordinates and dependent choices against the saved joints and the generator. The ordinary state codec checks the remaining state. Unknown coordinates still fail validation.
- A failed refresh leaves the accepted scene and its history in place. Restoring the connector reference in the re-saved fixture and reopening recovers the joint, its dependent choice and its initial angle of 0.35 radians. The live jog to 0.8 radians stays transient.
- A separate face test supplies an empty set of plate faces, checks the diagnostic and retained mate, then restores the faces in a different order. Missing descriptor data skips geometric matching, so omitting the plate entry would exercise a different path.

### Resume point for nested assembly editing

Direct linked parts preserve their world pose when mounted or detached (`8ceeab2ca`). Handles and the inspector edit their parent-local offsets (`2e61febf1`). The 11 selected host test groups passed. A desktop check of tilted-axis Ctrl snapping and the refusal of G/P alignment on mounted parts is still open.

Resume with a rotated linked assembly inside another rotated assembly. Use [NestedAssemblyTests](../../tests/src/tests/NestedAssemblyTests.hx) and [the mounted handle fixture](../../tests/src/tests/DesignProjectTests.hx) to compare preview, committed CAD pose and published state. Edit the enclosing occurrence in its owning document. Verify one undo, save and reopen, formula protection and unchanged child source. Keep flattened descendants read-only. Reuse the authored frame API and gizmo rather than adding a second placement model.

The [provider work](../../../core/componentkit/ROADMAP.md#consolidation-implementation-plan) can proceed independently. Keep the lug pair working without requiring a catalog selection.

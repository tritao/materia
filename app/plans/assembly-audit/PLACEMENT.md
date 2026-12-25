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
2. **Reduce draft state where those tests show duplication.** `PartInsertion.authored` reconstructs source from pending fields, while `solve` reads a temporary projection back into those fields. Prefer a single candidate recipe for discrete mate edits. Keep pointer motion lightweight. Measure preparation cost and native object lifetime before retaining a projection across gestures. A full rebuild for every pointer event would be a regression.
3. **Compare solid overlap implementations independently.** Exercise `PosedParts.commonVolume`, `InterferenceCheck.plainVolume` and FramingKit's `SolidInterference.overlap` on touching, tiny, empty, threaded and invalid solids. Extract raw volume to CadKit only if the implementations agree on geometry and resource ownership. Preserve each domain's box margins, tolerances, engagement rules and treatment of invalid results. Keep distance queries in CollisionKit separate.
4. **Consider session extraction last.** If changes repeatedly miss cleanup on undo, refresh, tab switch or disposal, group recipe drafts and reports behind one lifecycle in `ProjectDocumentSession`. Avoid mirroring the complete generated-project controller merely for symmetry.

Before migrating any generated overlay, prove lossless behavior for existing connector definitions, general planar, parallel and perpendicular mates, saved joints and regeneration. A new assembly package or universal graph has no demonstrated consumer here.

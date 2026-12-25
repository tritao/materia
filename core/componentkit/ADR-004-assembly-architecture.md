# ADR 004 — Shared assembly evaluation and editing boundaries

**Status** — Design finalized after [independent review](PROVIDER_REVIEW.md). Implementation remains open. Extends [ADR 003](ADR-003-component-providers.md) and follows the [placement review](../../app/plans/assembly-audit/PLACEMENT.md). The [earlier consolidation study](../../app/plans/ASSEMBLY_CONSOLIDATION.md) records superseded conversion proposals.

## Decision

Give each authored value one owner and each engineering operation one implementation. Share the evaluated structure across consumers. Keep distinct authoring contracts where they preserve different intent.

| Layer | Responsibility |
| --- | --- |
| Authored source | Linked recipes own directed placement rules, expressions, identities and patterns. A generated project owns generator inputs and a separate overlay of user additions and saved configuration. |
| Evaluation | Resolve dependencies, apply domain checks and project the accepted configuration. Keep a mapping from generated occurrences to their source. |
| Published structure | Reuse ProjectKit's [AssemblyDefinition](../projectkit/src/materia/assembly/AssemblyDefinition.hx) and state records. Only fixed followers and declared joints can be replayed as relationships. |
| Runtime | Use CadKit's [AssemblyState](../cadkit/haxe/src/cadkit/modeling/AssemblyState.hx) for mutable poses and joint coordinates. Live motion does not overwrite the saved initial configuration. |
| Editor | Route an edit to its owner, preview a candidate, publish atomically and record one undo step. Render diagnostics from the owning operation. |

The evaluated view is derived. In `AssemblyView.publish`, `initialPose` records the authored pose. Read solved poses from the matching state record. A directed mate may affect that state without appearing as a runtime relationship. Never serialize the view as editable source. For a static export, use the solved poses and disclose lost relationships.

Preserve omission separately from explicit zero for placement, twist and offset. A zero can own a coordinate that a mate would otherwise drive. An explicit HXON `null` and removal of an override also have distinct meanings. Keep expression ownership in the source and generated overlay reconciliation keyed by occurrence identity and user edits.

Flattening a hierarchy or expanding a pattern must never create a second editable copy.

## Which operations to share

- Rigid attachments and seed-relative copies have constant local transforms. Use the same composition rule in CAD and the published fixed joint. Seed patterns use `seed × step`, world patterns use `step × seed`. Test nested instances at both joint limits so that parent-local and world poses cannot be confused. A new follower must pass runtime versus rebuild tests before publication.
- Directed mates assign particular coordinates. General geometric mates can move several bodies together. Keep their solvers and diagnostics distinct where those semantics differ. A placement rule alone does not grant simulated motion.
- Use the same proposed edit for settled preview and commit. A cheap pointer preview is acceptable when parity tests compare poses and interference with the accepted revision. Failures must clear stale results and preserve accepted state.
- Reuse CadKit's solid intersection. MachineKit retains engagement rules and BOM policy. Share broader pair selection or reporting only when another consumer demonstrates compatible tolerances, missing-geometry handling and resource ownership.

## Migration and retirement

Start with [RecipeDocument](../../manufacturing/machinekit/authoring/src/RecipeDocument.hx), [RecipeAssembly](../../manufacturing/machinekit/authoring/src/RecipeAssembly.hx) and [AssemblyView](../../manufacturing/machinekit/authoring/src/AssemblyView.hx). Trace one linked-only assembly and one mixed machine. Move an operation behind a smaller dependency boundary when that lets a real consumer drop a dependency. Keep the public editing entry point where useful and delete its superseded implementation.

The target is a linked-only assembly that can be authored without MachineKit and a published mechanism that can move without regenerating solids. Verify these separately. A new AssemblyKit package, universal solver and forced conversion of generated projects are outside this decision.

For each extraction, record the old and new owner, the caller that benefits, the path removed and the regression fixture. Any temporary adapter needs a named removal condition. If no duplication or dependency disappears, defer the extraction.

[MotorMountEdit](../../manufacturing/machinekit/authoring/src/MotorMountEdit.hx) now owns motor seat queries and fastener placement. The active editor projection holds the helper so that undo history only retains the source revisions. RecipeAssembly constructs a MachineAssembly for generated members and supplies the published definition and optional engagement lookup to AssemblyView. Linked-only documents skip the mechanical graph.

The authoring package still imports MachineKit. The linked-only editor fixture runs with an empty registry. CadKit subgraphs bypass mechanical recipe lookup, including during BOM collection. Consider a separate package only when a second consumer needs these assembly operations and cannot take the MachineKit dependency.

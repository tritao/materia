# Haxeon and Materia authoring boundaries

Phase 4 design proposal, 2026-12-22. [ADR 001](ADR-001-component-authoring.md) remains the authority for component configuration.

**Start with a shared inspector in Materia using Haxeon's existing property controls.** Keep one source snapshot and one history owner per project. Extract the UI adapter into an optional Haxeon package after a second consumer exercises the same interface. The inspector can ship on the pinned SDK while the SDK migration is tested separately.

## Ownership audit

| Capability | Existing implementation | Decision |
| --- | --- | --- |
| Syntax, expressions, schema and binding | Materia's [HXD snapshot](../hxd/README.md) tracks upstream source with local packaging and a JSON adapter. Upstream adds HxdDocument, HxdPath and HxdSession. | Keep changes upstream. Replace the snapshot once the SDK passes the migration checks below. |
| Field inspection | Upstream [HxdSession](https://github.com/tritao/haxeon/blob/cc060ce63207158965a93890dc5eba253bdc8723/packages/schema/src/HxdSession.hx) exposes authored and unset rows, raw expressions, evaluated values, units and driving targets. [ComponentContract](src/ComponentContract.hx) adds inheritance, reset eligibility and catalog hints. | Reuse the generic facts. Let ComponentKit determine the effective field owner and permitted actions. If needed, extract inspector queries from HxdSession so hosts can query a binding without starting another history. |
| Type assignment, users and forks | [TypeFamily](src/TypeFamily.hx) and [TypeIndex](src/TypeIndex.hx) assume literal type IDs and named root-level definitions. | Keep these conventions in ComponentKit. Beartooth's procedural nodes use pathId and versioned generators. A second consumer of property controls does not establish a second consumer of type inheritance. |
| Controls and drafts | Haxeon already supplies PropertyDescriptor, PropertyInspector, structured editors, an editor registry and validation. [OpeningDraft](../app/src/OpeningDraft.hx) also computes domain impact. | Reuse the controls. Keep the candidate plan, CAD projection, impact preview and publication in the host. |
| History | HxdSession owns bounded history and drag previews. [RecipeProject](../app/src/RecipeProject.hx) stages CAD and BOM before installation. [ProjectEditCoordinator](../app/src/ProjectEditCoordinator.hx) compensates partial compound failures. | Use HxdSession directly for standalone documents. Materia owns project history. Passing zero to HxdSession selects its default history size. Its change hook runs after publication, so it cannot veto a failed CAD build. Evaluate compound compensation separately against UI EditHistory. |
| Diagnostics and navigation | [ComponentDiagnostic](src/ComponentDiagnostic.hx) carries severity, subject and byte offset. The experimental HxdCodeIndex mixes tokens, colors and architectural reference names. | Share token spans and navigation primitives upstream. Convert UTF-8 bytes to editor code points at the adapter. Keep wall, room, connector and catalog knowledge in their domains. Test a non-ASCII label before the edited field. |

## Current integration

[ComponentInspector](../app/src/ComponentInspector.hx) builds Haxeon descriptors for a snapshot of a parameter. Studio commits a scalar or an explicit override through the architecture session. The opening library still owns its multi-field preview. Material references keep their project and catalog pickers.

[RecipeInspector](../app/src/RecipeInspector.hx) is a headless project adapter. Create one per selection, rebuild rows after staging, then call Apply or Cancel. A rejected Apply leaves the staged edits available for correction. The preview follows current expression dependencies, so it can identify screws driven by a plate before regenerating geometry. It does not predict changes to mates or validation rules.

[ComponentContract.patch](src/ComponentContract.hx) accepts a map of field names to literals or removals. An absent key leaves its assignment untouched. A null map entry removes the assignment and Value.Nil authors an explicit null. The host validates the complete candidate before publication.

## Proposed inspector API

The following is a design sketch for the UI adapter. Core ComponentKit has no UI dependency. Reuse Haxeon's property types and keep each host's native value conversion at its boundary.

```haxe
enum FieldIntent {
  SetLiteral(value:PropertyValue);
  PinCurrent;
  Reset;
  SetNull;
}

interface InspectorDraft {
  function rows():Array<PropertyDescriptor>;
  function actions(fieldId:String):Array<FieldIntent>;
  function stage(fieldId:String, intent:FieldIntent):PropertyEditResult;
  function apply():PropertyEditResult;
  function cancel():Void;
}
```

- Open a draft for one stable selection and base revision. Key rows by target identity and field name. Keep the revision on the draft so a stale Apply fails even after an undo. Never resolve by display label.
- Map resolved value, units, bounds and options into descriptors. Show origin, fallback and driver links alongside the row. Display an authored formula read-only with a jump to its source. Handle missing, explicit null, zero and mixed selection separately. Offer SetNull only for nullable fields.
- A descriptor's external committer stages SetLiteral. The actions list contains only available explicit actions. [PropertyBinding.apply](https://github.com/tritao/haxeon/blob/cc060ce63207158965a93890dc5eba253bdc8723/packages/ui/src/properties/PropertyBinding.hx) short-circuits equal values before calling the committer. PinCurrent must call stage directly. Reset removes the assignment, even when the displayed value stays equal. Preserve ordinary equality filtering for other editors.
- Hold only pending intents. Validate the entire candidate once on Apply, prepare derived outputs, then publish one history entry. Cancel releases previews. A rejected candidate keeps its draft diagnostics and the previous source, CAD and history cursor. Use ComponentContract.patch for mixed set and reset drafts.
- Use [OpeningTypes](../archkit/src/OpeningTypes.hx) and [RecipeDocument](../machinekit/authoring/src/RecipeDocument.hx) for the first two adapters. Keep full regeneration off the keystroke path. The [benchmark](../machinekit/tests/authoring-scale/README.md#cad-document-generation) measures the cost.

### Acceptance cases

| Consumer | Required behavior |
| --- | --- |
| Studio windows | Show inherited 1600 mm on #d1 and authored 1600 mm on #d2. Pin #d1, change #e3, then reset #d1. Verify users, wall cuts and one undo per Apply. |
| Motor mount | Show the formula inherited by screw #c3 from #a3. Edit #a2 thickness, preview the affected screws, reject incompatible hardware and verify BOM, rollback and replay. |
| Beartooth | [BtRecipeEditor](https://github.com/tritao/beartooth/blob/bab305fe17813de57665ee209c0331832c889ad2/libs/document-procedural/src/beartooth/document/procedural/BtRecipeEditor.hx) supplies fields, choices, expressions and canonical values. Route asset/left width in metres through its session revision. Keep asset/right's quoted expression protected. Preserve pathId on rename. Exercise vector, record, list and exclusive minimum validation before sharing the adapter. |

## SDK migration and evidence

Audited Materia e0140e291 with SDK 01d8e1717, upstream Haxeon cc060ce63 and Beartooth bab305fe. No dependency pins changed.

1. Run [the compatibility probe](compatibility/check.sh) from Materia with prepared sibling checkouts. It generates disposable TOML manifests and copies fixtures. Pass Haxeon and Beartooth paths as the first and second arguments to override the defaults.
2. On a migration branch, update the compiler and package manifests together. Map the std.document, std.expression and std.schema imports to the haxeon-document, haxeon-expression and haxeon-schema packages. ComponentKit still imports haxe.ds.ReadOnlyArray and needs Haxe compatibility enabled in its own manifest. Convert that dependency before dropping compatibility.
3. Switch both ArchKit and ComponentKit to one SDK package graph. Compare the local LegacyJson adapter with upstream typed decoding using saved files. Preserve custom block paths, units, contextual defaults and incremental projections. Keep the snapshot available for rollback until host and wasm32 ArchKit tests, ComponentKit, BIM adapters, mechanical authoring, reopen and editor history tests pass on the new pin.
4. Remove the snapshot and JSON shim only after those checks pass. Measure the same fixtures again. Restore the previous pin and manifests together if a gate fails.

### Checks run

- Pinned ComponentKit passed 4 tests. Upstream document, expression and schema passed 14, 10 and 27 tests respectively.
- The [cross-check](compatibility/Fixtures.hx) passed 8 tests including the four ComponentKit tests. It parses the real building schema, edits both Materia fixtures, preserves comments and quoted formulas in Beartooth's boxes.bt, and exercises an equal-value pin through HxdSession undo and redo with ComponentContract. This checks syntax and a small typed binding. It does not certify the full app on a new SDK.
- Beartooth's procedural runtime suite remains blocked. Its checkout had SDK 2cbaf6ec9, lacked packages/document, and the SDK remote rejected the recorded pin bc164acff3e82b3a27eb232916e7d77f6c5d588c. Its manifests also require the older haxeon-document-schema API. Restore a compatible SDK and run `haxeon/scripts/haxeon run --project libs/document-procedural/tests/haxeon.json` in Beartooth before treating its adapter as verified. Parsing one .bt fixture does not establish schema or evaluator compatibility.

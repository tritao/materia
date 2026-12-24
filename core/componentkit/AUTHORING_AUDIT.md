# Studio window and MotorPlate authoring audit

> Historical baseline. [ADR 001](ADR-001-component-authoring.md) supersedes the proposed read-only adapter strategy.

Phase 1 of the [shared component roadmap](ROADMAP.md). This records current behavior and the boundary for a first read-only inspector. The two fixtures run independently. Neither domain depends on the other.

**Phase 1 recommendation** — Share a view of parameter information. Keep HXON and CadKit responsible for resolving their own instances. Both already preserve an explicit override equal to its default. A comparison of the two numbers cannot tell the editor whether Reset is available.

## What changes when the user edits a type?

| Question | Studio window | MotorPlate |
| --- | --- | --- |
| What defines the inputs? | The `windowType` block in [building.schema.hxon](../archkit/schemas/building.schema.hxon) and its matching instance fields | [MotorPlate.recipeType()](../machinekit/haxe/src/machinekit/assembly/MotorPlate.hx) and [ComponentType.parameters()](../machinekit/haxe/src/machinekit/component/ComponentType.hx) |
| What is the shared configuration? | A named HXON block, Studio `#e3` | A CadKit definition created from recipe `machinekit.assembly.motor-plate`. Many definitions can use that recipe. |
| Where does a local value live? | An authored field on a window block such as East `#d4` | An entry in the [InstanceElement](../cadkit/haxe/src/cadkit/parametric/InstanceElement.hx) override map |
| How do we read it? | Inspect the field and its expression, then resolve the model path. A missing field on a typed instance can depend on a type field that itself uses a schema default. | Inspect `overrideNames()`, the definition input and its `editedByUser` marker. Read `resolvedValue()` for the effective CAD value. A recipe's defaults can differ from this definition's defaults. |
| How do we edit it? | [OpeningTypes.configure](../archkit/src/OpeningTypes.hx) validates a candidate plan. Reset removes the local field. Formula edits belong in HXON. | [Definition.setUserEditedDefault](../cadkit/haxe/src/cadkit/parametric/Definition.hx) changes a definition. Instance setters and `removeOverride` change a single occurrence. The generator's recipe defaults stay fixed. |
| How is it saved? | Save the HXON source and load it with [Plan.load](../archkit/src/Plan.hx). Keep formulas, omitted fields and IDs. | [DocumentCodec](../cadkit/haxe/src/cadkit/parametric/DocumentCodec.hx) stores the definition, inputs and occurrences. [MachineKitRecipes.decode](../machinekit/haxe/src/machinekit/document/MachineKitRecipes.hx) registers evaluators and reopens the CAD document. |
| What identifies the result? | HXON IDs identify types and windows. A geometry key may also depend on wall depth. | Recipe ID selects a generator, definition ID shares configuration, occurrence ID selects a placement, and the recipe's BOM key groups parts. |

### Studio window

[Frame studies](../archkit/examples/frame-types.hxon) has a 240 mm wall with three Studio windows. West inherits every shared setting. Middle sets its finish to white. East sets its mullion count to one. The following table covers all 18 shared fields. Lengths are whole millimetres after HXON unit conversion. A required field has no schema default.

| Field | Schema default | Studio value | Effect or constraint |
| --- | --- | --- | --- |
| `width` | required | 1800 | Positive, must fit between wall limits and other openings |
| `height` | required | 1400 | Positive, head plus lintel must fit the storey |
| `sill` | required | 850 | Height above floor, at least the sill thickness |
| `mullions` | 0 | 2 | Integer 0–6, vertical divisions must leave clear glazing |
| `transoms` | 0 | 1 | Integer 0–6, horizontal divisions must leave clear glazing |
| `operation` | fixed | fixed | Fixed, sliding, casement or tilt-and-turn. Affects sash geometry and pane count. |
| `frameWidth` | 0 | 55 | Zero requests automatic sizing. Clear dimensions depend on operation and divisions. |
| `frameDepth` | 0 | 90 | Zero uses the smaller of 90 mm and the wall depth. |
| `framePosition` | centre | custom | Centre, exterior, interior or custom |
| `setback` | 0 | 40 | Exterior offset for custom positioning. Offset plus depth must fit the wall. |
| `frameFinish` | aluminium | black | Aluminium, white, black or timber. A linked frame material takes colour precedence. |
| `lintelHeight` | 0 | 0 | Zero disables the lintel |
| `lintelBearing` | 0 | 0 | Extra length at each end of an active lintel |
| `sillThickness` | 0 | 0 | Extends the cut below the opening |
| `sillProjection` | 0 | 0 | Projection of an active sill beyond the wall |
| `frameMaterial` | empty | empty | Project or catalog link for the frame |
| `panelMaterial` | empty | empty | Project or catalog link for glazing |
| `trimMaterial` | empty | empty | Project or catalog link for lintel and sill |

The instance owns `type`, `along`, `hinge`, `openingMode`, `openPercent`, `steelReinforced`, `mark`, `tagNumber`, `tagX` and `tagY`. The ID and label also belong to the occurrence. Open percentage runs from 0 to 100. Handing and tilt mode only affect applicable operations.

[TypeFamily.inherited](src/TypeFamily.hx) supplies a path expression for omitted shared fields. For example, after resetting East's width, `window.id_d4.width` depends on `windowType.id_e3.width`. A local expression can also depend on a shared field. Inspect the syntax before treating a dependency as inheritance.

[Construction](../archkit/src/Construction.hx) converts bound data into [Opening](../bimkit/core/src/Opening.hx) values. The specification checks frame and sash constraints. [Building](../bimkit/core/src/Building.hx) checks the host and neighbouring openings. [Materialize](../bimkit/geometry/src/Materialize.hx) uses [OpeningDefinition](../bimkit/geometry/src/OpeningDefinition.hx) to create the cutter, frame, trim and infill. [GeometryIndex](../bimkit/geometry/src/GeometryIndex.hx) separates geometry changes from appearance changes.

**Metadata gap.** The schema declares strings for operation, position and finish. The [editor choices](../app/src/OpeningFields.hx) and domain checks supply the allowed values. A schema-only adapter cannot infer those choices, automatic sizing, host-specific bounds or the reason a formula is read-only. Report unavailable metadata explicitly. Do not copy the valid options into a third list.

### MotorPlate

The fixture uses the default catalog stepper. The [recipe](../machinekit/haxe/src/machinekit/assembly/MotorPlate.hx) declares seven inputs. The settled type adds editable material. [MachineKitDocuments.define](../machinekit/haxe/src/machinekit/document/MachineKitDocuments.hx) also adds CAD detail and any tool-specific inputs. Keep their purposes distinct.

| Field | Recipe default | Kind and interpretation |
| --- | --- | --- |
| `motor` | 17HS19-1684S1 | Choice assembled from stepper and servo catalogs. Determines flange, pilot and bolt pattern. |
| `thickness` | 6 mm | Length, strictly positive at construction. Bolt faces move with thickness. |
| `margin` | 10 mm | Nonnegative length added on both sides of the flange face |
| `profileSystem` | None | Choice of None, TSLOT-30-SLOT8 or TSLOT-40-SLOT8 |
| `railSpacing` | 0 mm | Zero with no profile. Otherwise positive and aligned to the profile grid. |
| `alongPitch` | 0 mm | Zero with no profile. Otherwise positive with adequate separation and edge clearance. |
| `profileHoleDiameter` | 0 mm | Zero with no profile. Otherwise positive, with clearance from pilot and motor holes. |
| `material` | aluminium 6061 | Editable material choice derived from the default part. Other recipes may lock material. |
| `detail` | preview (CAD default) | CAD display choice of preview or envelope. Exclude from the recipe input list. |

[ComponentParameter](../machinekit/haxe/src/machinekit/component/ComponentParameter.hx) validates individual values. [ComponentRecipeSupport.resolve](../machinekit/haxe/src/machinekit/component/ComponentRecipeSupport.hx) fills omitted inputs. Its result has no record of which defaults the caller explicitly supplied. For a saved CAD instance, get that evidence from CadKit. A standalone resolved recipe can only report the effective values.

**Validation gap.** The declared minimum for a length is zero. MotorPlate requires positive thickness. A rail spacing of 30 mm passes individual resolution but construction rejects it when the profile is None. A shared control can show the declared minimum. The generator must still validate the complete combination.

The plate records a box with a pilot bore and mounting holes. The motor connector stays at local Z = 0. Bolt connectors sit at Z = thickness. [MachineKitRecipes](../machinekit/haxe/src/machinekit/document/MachineKitRecipes.hx) evaluates the body and connectors from resolved inputs. [MachineKitDocuments.bom](../machinekit/haxe/src/machinekit/document/MachineKitDocuments.hx) groups the reconstructed components. An assembly has an additional [machine codec](../machinekit/haxe/src/machinekit/assembly/MachineAssemblyCodec.hx) for member recipes and relationships. The fixture covers the CAD document path. Assembly mates and project regeneration remain Phase 4 work.

### Values that look alike in a control

| Case | What the adapter must retain |
| --- | --- |
| Missing field versus local value equal to its default | Field or override presence. Both systems preserve this distinction across a shared edit. |
| Formula versus literal | HXON expression kind, displayed result and edit restriction. Do not replace a formula with the displayed number. |
| Optional unset versus zero | [ComponentValues.get](../machinekit/haxe/src/machinekit/component/ComponentValues.hx) distinguishes `Unset` and `Number(0)`. The convenience method `optionalNumber()` returns null for both. Preserve the raw value. |
| Choice versus catalog designation | MotorPlate uses a choice even though its labels come from catalogs. A true `CatalogDesignation` carries a [CatalogIndex](../machinekit/haxe/src/machinekit/catalog/CatalogIndex.hx) with provenance. The CAD bridge presents both as tokens. Consult the recipe before offering catalog metadata. |
| Stored zero versus derived geometry | Window frame depth zero requests automatic sizing. A plate with no profile requires zero rail spacing. Keep the authored value separate from the computed result. |
| Material reference versus material specification | ArchKit resolves project or catalog references. MachineKit supplies material choices or derives a locked material. Let each host resolve and validate them. |

## Executable evidence

Run from the Materia root with the usual Haxeon toolchain. The plate fixture needs the native CadKit environment.

```sh
haxeon/scripts/haxeon test --project archkit/tests
haxeon/scripts/haxeon test --target wasm32 --project archkit/tests
haxeon/scripts/haxeon run --project machinekit/tests/authoring
```

- [Studio tests](../archkit/tests/src/StudioAuthoringTests.hx) pin East at 1800 mm, change the type to 1600 mm, update divisions and finish, reopen, then reset East. They check pane counts and layout keys, formula preservation, invalid counts and an impossible setback/depth combination. These are model checks and do not tessellate a window.
- [MotorPlate fixture](../machinekit/tests/authoring/src/MotorPlateAuthoring.hx) creates two plates, pins one at 6 mm and sets the definition to 8 mm. It verifies solid volume, datums, recipe metadata, BOM grouping, user-edited defaults, reopen, reset and undo. Separate checks exercise optional and catalog inputs absent from the plate.

## Original experiment proposal

Build two read-only adapters. Start with Studio width, mullions and finish, plus plate thickness, motor and profile system. For each field expose the stable key, value kind, unit, effective value, known defaults, source, editability and available choices. Distinguish an unknown source from an inherited value. Include bounds only where the host declares them.

Require the HXON source and encoded CAD document to remain unchanged during inspection. Compare geometry and BOM identity before and after. Keep the tests in the consuming packages so ComponentKit stays independent of geometry, desktop UI and native libraries. Defer a shared writer and a portable file format until the two adapters demonstrate what can be represented faithfully.

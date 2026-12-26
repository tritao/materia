# Mechanical component authoring prototype

This optional package binds MachineKit recipes to HXON types and occurrences. Use this package for generated hardware, inherited recipe parameters and fixed mates. ProjectKit’s [structural assembly contract](../../../core/projectkit/schemas/assembly.schema.hxon) also uses `.assembly.hxon`. The two contracts have different loaders, chosen by their [content](../../../core/projectkit/README.md#assembly-authoring-contracts). See the [assembly consolidation plan](../../../app/plans/ASSEMBLY_CONSOLIDATION.md). The desktop loader accepts registered recipes and project-scoped part references. The [example](../tests/authoring/motor-plates.hxon) is a test fixture for the [component authoring decision](../../../core/componentkit/ADR-001-component-authoring.md).

```haxe
final binding = RecipeContract.compile(MotorPlate.recipeType()).unwrap();
final initial = RecipeDocument.load(binding,source).unwrap();
final pinned = initial.edit("c2",["thickness" => Number(6,"length")]).unwrap();
final changed = pinned.edit("a1",["thickness" => Number(8,"length")]).unwrap();
final cad = changed.project().unwrap();
defer cad.close();
```

The host supplies the recipe. A source document cannot request arbitrary generator execution. For a single recipe, the `components` root label identifies the recipe and `version` must match its generator version. Definition and occurrence blocks require persistent hexadecimal IDs. Each occurrence must reference a local type by literal ID.

[RecipeContract](src/RecipeContract.hx) builds the runtime schema from the recipe's settled parameters. Catalog designations retain their identity and choices. Optional HXON `null` maps to MachineKit `Unset`. A number equal to zero stays numeric. The prototype supports scalar, count, Boolean, text, choice, catalog, millimetre length and degree angle inputs, including single-level optional forms. Unsupported unit or type combinations fail contract compilation. Recipe fields must use HXON identifiers and leave `type` available for the reference.

[RecipeDocument](src/RecipeDocument.hx) validates every type and occurrence through the existing generator, including unused types. Inspect a parameter to see its resolved value and origin. Persist `document.source`. Each edit returns a candidate snapshot. Production callers must handle errors instead of unwrapping results as in the example. Keep the prior snapshot until projection succeeds.

Projection requires the registered recipe. It returns an independent CAD document with occurrence IDs stored as `machinekit.occurrence`. The caller closes it. Editing a generated CAD document never rewrites the source. Each projection creates a fresh CAD document. For assemblies, a validated snapshot holds its graph until the first projection attempt. The writer consumes that graph even if the export fails. Retries, further projections and history replay build a new graph from the snapshot. An unprojected candidate retains its graph until projected or discarded.

## Fixed assemblies

The [plate stack](../tests/authoring/plate-stack.hxon) uses the same component declarations as the standalone fixture. Adding a placement or a fixed mate selects the assembly writer. Give each block a persistent hexadecimal ID.

- A `placement` names a root occurrence in `member`. The optional lengths `x`, `y`, `z` and angles `roll`, `pitch`, `yaw` default to zero. Rotation applies about X, then Y, then Z before translation.
- A `fixedMate` identifies `parent` and `child` occurrences and their named `parentConnector` and `childConnector`. A driven child takes its pose from one mate. Explicit child placements, duplicate drivers, cycles and missing endpoints fail validation.
- `snapshot.makeUnique("c2","a2","Independent")` copies the shared type into a new type and reassigns just the selected member. Expressions and local overrides survive. The member ID and mate endpoints stay the same.

[RecipeAssembly](src/RecipeAssembly.hx) passes the graph to MachineKit's solver and assembly document writer. The exported CAD instances carry solved poses and the joint relationships can be read back through MachineKit. Persist the HXON source to retain type inheritance. Recipe-to-recipe connections currently support fixed mates. Linked CAD parts also support [face and concentric mates](../../../app/README.md#persistent-face-mates), evaluated by [AxisDriver](src/AxisDriver.hx) after the machine instances have been placed. A concentric mate with a set twist and free travel can be declared a [prismatic joint](../../../app/README.md#making-a-concentric-mate-a-prismatic-joint), and one with a set offset and free twist a [revolute joint](../../../app/README.md#making-a-concentric-mate-a-revolute-joint).

[RigidPlacement](src/RigidPlacement.hx) reads placement blocks for both top-level and nested assemblies. It rejects duplicate placements and orders parent links before children. Nested assemblies compose local frames during expansion. In the active assembly, followers wait until their parents have solved poses.

For a linear or circular pattern, call `PatternEdit.requiresSeedSpace(source, seed)` to choose the initial coordinate space. A joint or a parent placement makes the copies follow the seed. In that case the pattern must use `space = "seed"`. For other seeds the author can choose either world or seed coordinates. Both preview and commit evaluate the step in the chosen space.

Use `cadkit.parametric.PlacementFrames.fromAssemblyFrame(frame)` in place of the removed `MachineKitDocuments.placement(frame)`. Connector frames and linked parts now use the same conversion. Supply a finite frame with a unit quaternion. The conversion validates it through ProjectKit.

## Linked CAD parts

A host can restrict recipe selection with `RecipeDocument.loadRegistered(document, parts, registry)`. The loader snapshots the registry entries for that revision. Adding hardware must use the same selection, even if the host later expands the registry. Reload to pick up new entries. Omitting the registry keeps the existing built-in lookup. CAD definitions use the selected member types for evaluation, connector queries and assembly reconstruction.

On reopen, pass the host registry to `MachineKitRecipes.decode(text, registry)`. Bindings live in memory. The file carries recipe IDs and never installs a provider. For binary CAD data, use the configuration callback on `DocumentCodec.decodeBytes` to call `MachineKitRecipes.bind(document, type)` before definitions load. A conflicting binding in the same document fails. Generated projects opened without an explicit registry retain document-local placeholders for unknown recipes.

Standalone assembly encoding never registers a provider. `MachineAssembly.decode(text)` uses `MachineKitComponents.defaultRegistry()`. For a custom family, pass the host selection explicitly to `MachineAssembly.decode(text, registry)` or `MachineAssembly.fromDescription(record, registry)`. This also applies to end effectors. Code that relied on encoding before decoding must now supply the selection. The former `ComponentRegistry.recordBuiltin`, `setFallback` and `fallback` hooks have been removed. The saved format is unchanged.

See the [supplier package](../../../app/tests/provider-fixture/src/Shim.hx) and [host integration test](../../../app/tests/src/tests/ProviderIsolationTests.hx). The package depends only on MachineKit, CadKit and ProjectKit. The host chooses the implementation and exercises the same HXON authoring and CAD APIs used by built-ins.

For an assembly from ProjectKit, pass the saved source map to `RecipeDocument.loadRegistered(item.document, item.parts)`. The host supplies the document IDs and text. MachineKit performs no path lookup. Each referenced millimetre part becomes one CadKit feature graph definition, shared by its occurrences. The existing `placement` block positions each occurrence. Linked parts have no recipe connectors or purchase data, so they cannot participate in fixed mates and do not contribute to the purchase BOM. See the [lug pair](../../../app/examples/lug-pair.assembly.hxon).

## Project CAD families

The [spacer project](../tests/authoring/spacer.project.hxon) uses [one CAD part](../tests/authoring/spacer.part.hxon) for [two occurrences](../tests/authoring/spacer-pair.assembly.hxon). Its host explicitly publishes a mechanical component with a thickness input and a fixed base connector. The part formula keeps width equal to twice the thickness.

```haxe
final manifest = Files.canonical(path).unwrap();
final files = ProjectFiles.open(manifest).unwrap();
final item = files.byId("b1") ?? throw new Exception("Missing spacer");
final spacer = ProjectPartFamily.bind(item.link.id, item.document.source,
  ["thickness" => "a1"],
  [{name: "base", role: Face, frame: AssemblyFrames.rearward(0, 0, 0)}],
  manifest.toString()).unwrap();
final registry = new ComponentRegistry();
registry.register(spacer);
```

Pass this registry to the project’s editor session. The assembly refers to `project:b1` at version 1. The input map names persistent `param` block IDs inside the part. The assembly stores type values and occurrence overrides. Baking geometry applies all exposed values to a separate HXON snapshot. The part file keeps its defaults and formulas. See [ProjectFamilyTests](../../../app/tests/src/tests/ProjectFamilyTests.hx) for the full setup.

This first adapter supports millimetre documents, an explicit material library ID, literal length inputs and fixed part-local connector frames. A project family participates in MachineKit’s BOM. An ordinary `linkedPart` still works without any registration. The default desktop host binds declared project families through this adapter. An explicit host registry retains sole control over its approved types.

Pass the canonical manifest path to authorize refresh for that project. Omitting it freezes the approved source. ProjectKit resolves `project:<id>` declarations through the manifest and tracks the files behind variants. Saving a template in Materia refreshes clean dependent assemblies using their saved type values and occurrence overrides. A successful refresh starts a new history. A dirty tab or an invalid template keeps the previous geometry and a pending refresh. Save or undo pending edits, or repair the template and retry. Connector frames stay fixed at their approved locations. External file changes require reopening the project. The [desktop Inspector](../../../app/README.md#publishing-and-inserting-a-cad-family) can publish and insert families. The project declaration supplies data to the existing adapter and cannot load code.

## Mixed recipes

The [motor mount](../tests/authoring/motor-mount.hxon) attaches a plate to a NEMA 17 motor and seats four M3 screws. The host chooses the generators once when compiling the contract.

```haxe
final binding = RecipeContract.compileAssembly([
  "motor" => NemaStepper.namedRecipeType(),
  "plate" => MotorPlate.recipeType(),
  "screw" => SocketHeadCapScrew.recipeType()
]).unwrap();
final mount = RecipeDocument.load(binding,source).unwrap();
final thicker = mount.edit("a2",["thickness" => Number(8,"length")]).unwrap();
```

An `assembly` root has a display label and format version 1. Each used alias has one declaration, such as `recipe "motor" "machinekit.motion.nema-stepper" #b1 { version = 1 }`. These declarations pin generator identity and version. The host supplies the matching registered generator. An alias introduces an occurrence block and a type block, such as `motor` and `motorType`. References to a different family's type fail validation.

One schema and evaluator resolve the whole assembly. Use `mount.family("c1")` for the recipe and parameter contract of a particular member. The plate reads `motor.id_c1.model`. Screw length follows `plate.id_c2.thickness + 4mm`, so the 6 mm and 8 mm plates use 10 mm and 12 mm screws respectively. The 4 mm engagement belongs to this fixture. A fixed mate constrains connector frames. MachineKit also checks the nominal fit of the directly mounted parts.

## Assembly validation

[AssemblyValidation](../haxe/src/machinekit/assembly/AssemblyValidation.hx) solves the candidate first. An unsolvable graph stops validation. On a solved assembly the built-in checks run first, followed by any additional rules in registration order. Each rule reads the assembly and returns MachineKit diagnostics. A throwing rule produces an error and later rules still run. Warnings are reported without blocking publication.

Supply a validation policy when compiling a contract. The policy copies the list of rules. Rules must treat the assembly as read-only and use stable inputs for the lifetime of the contract.

```haxe
final validation = new machinekit.assembly.AssemblyValidation([assembly -> {
  final out = new machinekit.assembly.Diagnostics();
  for (part in assembly.components()) if (part.id == "c2" && part.component.values().number("thickness") > 8)
    out.error("shop.stock",part.id,"Only stock up to 8 mm is available");
  return out;
}]);
final contract = RecipeContract.compileAssembly(recipes,validation);
```

The example rule applies to the motor mount fixture. A host can also run `validation.check(assembly)` on a directly constructed MachineKit assembly. Single-recipe documents without placements or mates use the standalone part path.

## Motor mount editing

Construct [MotorMountEdit](src/MotorMountEdit.hx) once for each active RecipeDocument revision. Calls to `screwSeats`, `boltSeats`, `throughBolted`, `placeScrew` and `placeBoltStack` have moved from the document to this helper. The HXON format is unchanged.

```haxe
final mounts = new machinekit.authoring.MotorMountEdit(source);
final seats = mounts.screwSeats("c2").unwrap();
final candidate = mounts.placeScrew("c2", "bolt1", "M3", 10).unwrap();
```

The helper keeps querying the original revision after an edit. Create a fresh helper when accepting a candidate, undoing or redoing.

## Motor mount validation

[MotorMountChecks](../haxe/src/machinekit/assembly/MotorMountChecks.hx) runs on the solved assembly before an HXON candidate can be published. Direct MachineKit callers can use `MotorMountChecks.check(assembly)` to obtain the same diagnostics. The checks apply to a motor mounted directly on a MotorPlate and screws seated on that plate's motor bolt holes. They accept either mate direction and allow empty holes during construction.

The checker compares the motor's mounting pattern and pilot against the plate. It checks seat occupancy, head placement, thread compatibility, shank clearance, minimum engagement and remaining tip clearance. It rejects a direct screw into a drilled flange. Through bolts with nuts, spacers, rail mounts, collision analysis and strength qualification are outside this check.

## Structural copy (prototype)

[RecipeStructureCopy](src/RecipeStructureCopy.hx) maps an accepted recipe assembly to ProjectKit's definition and state plus domain bindings. Call it explicitly. It reads the document and writes nothing.

```haxe
final copy = RecipeStructureCopy.of(recipeDocument).unwrap();
for (check in copy.report) if (!check.ok) trace(check.name + ": " + check.detail);
```

- `header` and `blocks` keep aliases, type references, explicit overrides, link IDs and mates, with formulas as source text. An absent field is still inherited.
- `references` maps each block ID and authored reference to an occurrence, component, joint, binding or project document.
- `report` rebuilds the recipe from the bindings and compares blocks, resolved parameters, definition, evaluated poses and purchase quantities. Check `equivalent()` before relying on a copy.

The copy has no file format or version. Face and concentric mates have no structural equivalent, so `definition` alone is an evaluated snapshot. Comments and layout stay only in the original, which remains the editable owner.

## Diagnostics

Pass an optional final array to `RecipeDocument.load`, `edit`, `reset`, `makeUnique`, `family`, `inspect`, `values` or `project`. Each call appends [diagnostics](../../../core/componentkit/src/ComponentDiagnostic.hx) to that array. Existing callers can still use the string in `Err`. Assembly warnings appear only in the array. Parse and schema failures can be document-wide. Literal type references are checked before evaluating dependent defaults so errors identify the offending member.

```haxe
final issues:Array<componentkit.ComponentDiagnostic> = [];
final candidate = mount.edit("c3",["size" => Text("M4")],issues);
// The example's tapped M3 flange rejects this edit with mount.thread on c3.
```

From the Materia root, run `haxeon/scripts/haxeon run --project machinekit/tests/authoring` with the native CadKit environment configured.

## Verification

The [native fixture](../tests/authoring/src/MotorPlateAuthoring.hx) exercises the prototype and the existing CAD-only workflow separately.

- A type pin equal to the generator default survives save and reopen. A local pin survives a later type edit. Removing the local pin restores inheritance.
- A formula stays intact through unrelated edits. A literal control cannot reset a formula.
- A profile mounting pattern that fails with the original margin succeeds when the margin and hole pattern change together.
- Editing a generated CAD copy cannot change the authored snapshot. Regeneration restores the original values and BOM grouping. Motor and bolt connectors are checked against the selected thickness.
- A hex flange bolt retains catalog metadata. A parallel gripper finger distinguishes absent, explicitly null and zero inputs.
- The stack test saves HXON and a CAD export, closes the documents, deletes the export and reloads HXON with a fresh contract. It checks joint identity, connector coincidence, rotated placement, geometry and BOM grouping, and solves the reconstructed CAD assembly independently.
- The [mixed assembly test](../tests/authoring/src/MotorMountAuthoring.hx) compares all six occurrences with direct MachineKit construction before and after a thickness edit and a motor catalog change. It reports load, projection, edit and regeneration times for this small fixture.
- [Motor mount validation](../tests/authoring/src/MotorMountValidation.hx) compares direct and HXON checks at the engagement and tip limits and exercises connector, pitch, pattern and catalog mismatches.
- [Validation pipeline tests](../tests/authoring/src/ValidationPipeline.hx) cover isolated host rules, warnings, exceptions, error ordering and diagnostic IDs.

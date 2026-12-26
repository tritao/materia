# Shared component authoring

For linked parts and generated machines, see the [current placement decisions](../../app/plans/assembly-audit/PLACEMENT.md).

**Status** — Phase 3 baseline complete. Phase 4 is in progress. Verified single and mixed mechanical recipes and a window type across three wall depths. [ADR 001](ADR-001-component-authoring.md) supersedes the earlier plan for two permanent authoring engines behind a common inspector.

## Decision

Use one HXON-backed component authoring model for adopted project components. The domain owns the recipe and engineering rules. ComponentKit owns shared fields and overrides. The editor publishes accepted source changes. Geometry can be rebuilt from that source. Standalone CAD retains its own feature documents and history.

## Existing responsibilities

| Owner | Source of truth and extension point |
| --- | --- |
| Haxeon | HXON documents, schema contracts, expressions and dependency evaluation. Preserve authored expressions when displaying resolved values. |
| ComponentKit | [TypeFamily](src/TypeFamily.hx) implements shared HXON properties, assignment, overrides and detachment. [TypeIndex](src/TypeIndex.hx) finds definitions and their users. |
| ArchKit and BIMKit | [OpeningTypes](../../aec/archkit/src/OpeningTypes.hx) binds door and window types to HXON. [Opening](../../aec/bimkit/core/src/Opening.hx) checks the specification and its fit in a wall. [OpeningDefinition](../../aec/bimkit/geometry/src/OpeningDefinition.hx) generates the CAD definition. |
| MachineKit | [ComponentType](../../manufacturing/machinekit/haxe/src/machinekit/component/ComponentType.hx) declares a recipe, resolves values and builds a part. [ComponentFamily](../../manufacturing/machinekit/haxe/src/machinekit/component/ComponentFamily.hx) groups manufacturing alternatives under an engineering interface. |
| CadKit | [Definition](../cadkit/haxe/src/cadkit/parametric/Definition.hx) and [InstanceElement](../cadkit/haxe/src/cadkit/parametric/InstanceElement.hx) represent reusable geometry and its instances. [MachineKitRecipes](../../manufacturing/machinekit/haxe/src/machinekit/document/MachineKitRecipes.hx) already connects mechanical recipes to CadKit evaluation, connectors and document reconciliation. |
| ProjectKit and MachineKit | [AssemblyDefinition](../projectkit/src/materia/assembly/AssemblyDefinition.hx) stores shared component data, occurrences, nested assemblies and relationships. [MachineAssemblyCodec](../../manufacturing/machinekit/haxe/src/machinekit/assembly/MachineAssemblyCodec.hx) handles mechanical reconstruction. |
| MaterialKit and domain adapters | Share material identities and properties. Each domain controls whether a material can be changed, including process-locked mechanical variants. |
| Materia app | Own draft validation, impact previews, grouped controls and one-step Apply. |

## Identities to preserve

- A **recipe** describes how to build a component. A **type** names a reusable configuration. An **occurrence** identifies a particular use with its own placement and permitted local settings.
- A **manufacturing variant** specifies an engineering alternative. An HXON override changes an authored property. Changing one can have different consequences for validation, purchasing and the bill of materials.
- A **CAD definition** can depend on host geometry. Two windows can share an authored type while requiring different geometry for different wall depths. Geometry reuse must never decide which instances receive a type edit.
- A **BOM key** groups parts according to the recipe's purchasing or manufacturing rules. Keep this identity independent of user labels, occurrence IDs and geometry cache keys.

## Milestones

### 1. Compare two real components

[Phase 1 findings and executable baselines](AUTHORING_AUDIT.md)

Use the Studio window in [Frame studies](../../aec/archkit/examples/frame-types.hxon) and the existing [MotorPlate](../../manufacturing/machinekit/haxe/src/machinekit/assembly/MotorPlate.hx) recipe, `machinekit.assembly.motor-plate`. Choose a supported catalog motor so the plate has a rebuildable recipe.

- [x] Trace each input from its authoring source through validation, geometry, save and reopen. Record who owns the default, the authored value and the resolved value.
- [x] Compare window width, mullion count and finish with plate thickness, motor choice and profile settings. Inventory units, bounds, choices, edit permissions, expressions and diagnostics.
- [x] Check the existing [mechanical input types](../../manufacturing/machinekit/haxe/src/machinekit/component/ComponentParameterType.hx) for distinctions the sample misses, especially optional values and catalog designations. Preserve the difference between unset, zero, an inherited value and an explicit value equal to its default.
- [x] Capture baseline tests using the existing APIs. List any missing metadata and domain-specific rules before proposing shared interfaces.

**Exit criterion** — A field-by-field comparison and executable fixtures establish what both editors can safely display. No file migration or new parameter resolver is required.

### 2. Establish the canonical component model

- [x] Consume the pinned Haxeon [document](../../haxeon/packages/document/), [schema](../../haxeon/packages/schema/) and [expression](../../haxeon/packages/expression/) packages.
- [x] Add a [shared parameter contract](src/ComponentContract.hx) with field origin, expression protection, typed values, bounds, choices and reset rules.
- [x] Route shared opening edits through the contract and source opening choices from ArchKit.
- [x] Compile a mechanical recipe contract in a [separate package](../../manufacturing/machinekit/authoring/README.md). Keep native CAD dependencies out of ComponentKit.
- [x] Exercise Studio and the two-plate example headlessly. Verify equal-value pins, formula protection, save and reopen, connector locations and BOM grouping.
- [ ] Port the desktop transaction hosts and replay tests. Check rejected candidates, failed replay, disposal, connectors, volumes and BOM grouping.

**Exit criterion** — Both hosts can restore the source and all derived results from a single accepted snapshot without using CAD undo to reconstruct project intent.

### 3. Prove the two domains in a project

- [x] Rebuild the [fixed plate assembly](../../manufacturing/machinekit/tests/authoring/plate-stack.hxon) from HXON after deleting the CAD export. Verify occurrence identity, rotated placement, named connectors, mate relationships, make-unique behavior and project undo/redo.
- [x] Exercise [one Studio type](../../aec/archkit/examples/window-hosts.hxon) in 150, 250 and 400 mm walls. [ArchKit tests](../../aec/archkit/tests/src/WindowHostTests.hx) check schedule grouping, inheritance, local pins and fit.
- [ ] Restore desktop checks of sills, wall cuts and window geometry through rollback, undo and reopening.
- [x] Exercise [mixed recipes and catalog changes](../../manufacturing/machinekit/tests/authoring/motor-mount.hxon). Measure load, edit and regeneration on the six-part motor mount. Verify shared screw updates in one project history entry.
- [x] [Benchmark generated motor mounts](../../manufacturing/machinekit/tests/authoring-scale/README.md) through 4,096 occurrences and 3,410 mates. Compare local and shared edits at 100 and 1,000 occurrences.
- [x] Compare the motor mount against direct MachineKit construction for material, part number, BOM key, volume, connector positions and quantities.
- [x] Compare [direct and HXON rejection](../../manufacturing/machinekit/tests/authoring/src/MotorMountValidation.hx) for direct motor mounts. Verify incompatible hardware leaves the accepted projection and redo history intact.
- [x] Run [composable MachineKit rules](../../manufacturing/machinekit/haxe/src/machinekit/assembly/AssemblyValidation.hx) before publication. Report structured authoring errors and nonblocking warnings through ComponentKit.

**Scale follow-up** — The [profile](../../manufacturing/machinekit/tests/authoring-scale/README.md#default-pose-profiling) identified two JSON copies per default solve. Removing them let the 4,096-part fixture complete without changing transport limits. The first projection now [reuses the validated assembly](../../manufacturing/machinekit/tests/authoring-scale/README.md#reusing-the-validated-assembly). After [fastener](../../manufacturing/machinekit/tests/authoring-scale/README.md#fastener-construction-and-clearance-checks) and [CAD writer](../../manufacturing/machinekit/tests/authoring-scale/README.md#cad-document-generation) optimizations, a shared edit took a median 890 ms at 1,000 parts and 4.52 s in a 4,096-part run. Keep full regeneration off the keystroke path. The 10,000-part fixture exceeds ProjectKit occurrence and joint bounds.

### 4. Build the unified editor

Follow the [consolidation audit and inspector proposal](CONSOLIDATION.md). Materia owns the adapter while the two project hosts exercise it.

- [ ] Share scalar and override controls across Studio windows and motor mounts. Preserve equal-value pins, formula protection and project-owned history.
- [ ] Stage mixed sets and resets with RecipeInspector. Preview member dependencies from the accepted expression graph. Validate and regenerate on Apply.
- [ ] Mount the recipe controls in a desktop panel. Show the difference between parameter dependencies and placement changes. Keep the existing opening library preview.

- [ ] Present origin, fallback, unit, choices, constraints and expression restrictions from the shared contract.
- [ ] Reuse draft controls, affected-instance previews and cancel/apply behavior. Keep the domain-specific visual previews.
- [ ] Exercise authoring from Haxeon and HXON without maintaining an additional editable value store.

### Project and CAD authoring

See [ADR 002](ADR-002-project-and-feature-authoring.md) for ownership and persistent references.

- [x] Migrate generator projects to the [shared HXON manifest](../projectkit/authoring/README.md) and check their typed metadata without executing project code.
- [x] Bind a [constrained lug](../cadkit/examples/lug.part.hxon) through the existing [part schema](../cadkit/schemas/parametric.schema.hxon). Use CadKit’s sketch solver for the profile and extrusion.
- [x] Exercise dimension input through [HxonDocumentSession](../../app/src/HxonDocumentSession.hx), including display units, stale edits, formula protection, undo and redo.
- [x] Connect [desktop part editing](../../app/README.md#editing-a-part-in-hxon) to the session. Stage geometry before publication and share project undo across viewport dimensions and inspector edits.
- [x] Select a solved constrained sketch and insert independent circles or rectangles with stable HXON IDs and driving dimensions.
- [x] Support construction guides, shared endpoints, midpoint and curve references, and previewed contour deletion with dependency checks.
- [x] Preview constrained point and guide moves, preserve formula fields and verify the saved solution before publishing.
- [x] [Unify sketch editing](../../app/plans/SKETCH_UNIFICATION.md) around one CadKit draft, Materia controller and Apply workflow before expanding HXON constraint authoring.
- [ ] Port the flange and selection repair cases to the shared schema. Test missing and ambiguous references after reopening.
- [ ] Share a manifest snapshot across preflight, variant selection and generation. Verify approval and changed-source rejection for direct opens, saved scenes and variant changes.

### 5. Migrate existing consumers

- [ ] Import explicit overrides, user-edited defaults and occurrence identities from existing projects. Surface ambiguity, including resets that legacy regeneration cannot distinguish.
- [ ] Test rollback and compatibility. Retire reconciliation and duplicate project undo only for migrated workflows. Preserve standalone CAD.

### 6. Design portable libraries

- [ ] Specify library identity, recipe versions, material references, conflict handling and migrations.
- [ ] Exercise import, upgrade and rollback across two projects before choosing a public file convention.

## Consolidation implementation plan

[ADR 006](ADR-006-component-model.md) sets the end state for this plan. Steps 8 and 9 continue. Its four-component prototype comes before further work on step 10, whose current adapter is temporary.

[ADR 003](ADR-003-component-providers.md) and [ADR 004](ADR-004-assembly-architecture.md) incorporate the [review](PROVIDER_REVIEW.md). Steps 7a and 7b have a host-level regression fixture. Use current exact version pins. Library conventions and migrations can wait.

[ProviderIsolationTests](../../app/tests/src/tests/ProviderIsolationTests.hx) exercises the HXON → CAD → assembly path with two host selections for the same recipe ID. Document projection collects live types while traversing members. The [separate supplier package](../../app/tests/provider-fixture/src/Shim.hx) exercises recorded and procedural geometry, mass, overrides, reset and standalone decoding. Encoding no longer populates the default catalog. Runtime caches scope procedural shapes and mass calculations to the supplied type. Recorded solids retain content-based reuse.

[ProviderEditorTests](../../app/tests/src/tests/ProviderEditorTests.hx) exercises the supplier through the host inspector, including staged edits, cancellation, Apply, undo, redo, save and reopen. A missing provider at launch or in a new tab can be supplied by the host and retried. Live reload uses the new host’s selection and rereads linked dependencies from the manifest. Version upgrade and rollback, and the second domain remain open.

Step 8 is in progress. FastenerInspector and ProjectDocumentSession share one MotorMountEdit per active projection. RecipeDocument no longer owns seat caches or fastener edits. [FastenerPlacementTests](../../app/tests/src/tests/FastenerPlacementTests.hx) checks occupancy across revisions and undo, and [FastenerStackTests](../../app/tests/src/tests/FastenerStackTests.hx) covers through bolts. RecipeAssembly skips machine construction for linked-only assemblies and owns the allowance lookup previously built in AssemblyView. [AssemblyViewTests](../../app/tests/src/tests/AssemblyViewTests.hx) covers linked, generated and mixed assemblies. [InterferenceTests](../../app/tests/src/tests/InterferenceTests.hx) checks hardware allowances.

[LinkedCatalogTests](../../app/tests/src/tests/LinkedCatalogTests.hx) exercises the lug pair with an empty host registry. Run `--only LinkedCatalogTests` in a fresh process to catch initialization of the shared mechanical catalog. The test inserts a third lug with a concentric mate, checks undo and redo, then compares occurrence IDs, poses and the saved mate after reopening. MachineKitRecipes skips the default catalog lookup for CadKit subgraphs during BOM collection. Build-time separation remains open.

Step 9 has begun. [RigidPlacement](../../manufacturing/machinekit/authoring/src/RigidPlacement.hx) replaces separate placement loops in RecipeAssembly and NestedAssembly. [NestedAssemblyTests](../../app/tests/src/tests/NestedAssemblyTests.hx) checks both duplicate diagnostics and parent-relative poses. MachineKit connector evaluation now uses CadKit’s PlacementFrames conversion, removing the separate quaternion conversion in MachineKitDocuments. [ProviderIsolationTests](../../app/tests/src/tests/ProviderIsolationTests.hx) checks world connector orientation and position for both provider implementations after text and binary round trips.

The editor, pattern preview and assembly builder share the moving-seed rule in [OccurrencePattern](../../manufacturing/machinekit/authoring/src/OccurrencePattern.hx). [PatternEditorTests](../../app/tests/src/tests/PatternEditorTests.hx) compares preview boxes with committed CAD vertices for tilted rings in both coordinate spaces. [JointControlTests](../../app/tests/src/tests/JointControlTests.hx) compares runtime and rebuilt poses at both joint limits, including a pattern on an attached follower. [AssemblyViewTests](../../app/tests/src/tests/AssemblyViewTests.hx) checks published connector frames against CAD. [FastenerStackTests](../../app/tests/src/tests/FastenerStackTests.hx) exercises the servo mount with through bolts and checks purchased quantities after reopening.

Step 10 has a host-approved [project part adapter](../../manufacturing/machinekit/authoring/src/ProjectPartFamily.hx). [ProjectFamilyTests](../../app/tests/src/tests/ProjectFamilyTests.hx) exercises the [spacer project](../../manufacturing/machinekit/tests/authoring/spacer.project.hxon) through the existing registry, type and override editor, history and CAD projection. Length inputs bind to literal parameter IDs. The part owns derived formulas and the host supplies fixed local connectors. Ordinary links retain the [catalog-free path](../../app/tests/src/tests/LinkedCatalogTests.hx). ProjectKit tracks family templates and variant layers. Hosts can authorize refresh for a specific manifest. The editor uses its existing dependent-tab refresh and retry path, with regression coverage for failed rebinds and dirty tabs. The [part inspector](../../app/src/editor/FamilyPublishPanel.hx) publishes lengths and a fixed base connector in the project manifest. [ProjectFamilyTests](../../app/tests/src/tests/ProjectFamilyTests.hx) covers persistence, explicit host restrictions, insertion into a mixed assembly, undo, overrides and reopening. The temporary session registry is gone. Hardware and project families share [RecipeInsert](../../manufacturing/machinekit/authoring/src/RecipeInsert.hx) for declarations, type reuse and occurrences. Changing a published interface in the UI and positioning before insertion remain open.

| Step | Evidence required before moving on | What to retire |
| --- | --- | --- |
| 7a. Bind recipes once | Compare the servo mount and a separate test family through validation, CAD definition and evaluation. Reject alias and version conflicts. | Default lookups in `recipeDefinition` and evaluator-driven `component`. |
| 7b. Isolate project selection | Open two projects with the same recipe ID and different implementations in both orders. Compare geometry, connectors and codec round trips after reopen. | Global identity checks after scoped dispatch passes, permanent stand-ins and implicit codec fallback after callers migrate. |
| 8. Separate linked assembly editing | Isolate mechanical helpers, allowances and assembly construction. Open, place, constrain, save and reopen the lug pair without importing mechanical catalogs. Compare IDs, poses and undo. | Mechanical dependencies and copied edit rules in the linked-only path. |
| 9. Adopt the shared path in MachineKit | Exercise the servo mount, mixed hardware, rigid follower and pattern fixtures. Compare connector identity, BOM, motion limits and preview against commit. | Duplicate placement or validation logic displaced by shared operations. |
| 10. Author a reusable CAD family | Bind a project part with parameters and connectors. Verify a plain document reference still works without publishing a family. | Any prototype inspector or override store that duplicates ComponentKit. |
| 11. Verify external provider parity | Install a test family through host configuration without editing Materia. Exercise missing-provider recovery, upgrade and rollback. | Any test-only registration shortcut or hardcoded family name. |
| 12. Validate a second domain | Try a cabinetry fitting or architectural opening. Record the operations truly shared and the domain rules retained. | Temporary adapters whose consumers now use the shared contract. |

For every change, name the implementation or dependency removed, the consumer that benefits, and the test that protects the behavior. Record a removal condition for any temporary bridge. Defer work that cannot answer those questions.

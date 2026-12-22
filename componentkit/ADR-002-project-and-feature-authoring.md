# ADR 002 · Project manifests and CAD feature authoring

**Status** — Proposed. The [manifest reader](../projectkit/authoring/README.md) is a working experiment. Desktop routing is implemented for CAD previews. The [part pilot](../cadkit/authoring/README.md) covers boxes, sketch extrusions and ordered through holes. Cross-document references and multi-file publication remain proposals. [ADR 001](ADR-001-component-authoring.md) governs component configuration.

## Ownership

One authored value has one authority. The extension identifies the syntax. The root block selects the domain contract.

| Source | Owns | Existing implementation to reuse |
| --- | --- | --- |
| Project manifest | Document membership, relative locations, variants and generator entrypoints | [ProjectVariants](../app/src/ProjectVariants.hx), [MateriaProjectRunner](../app/src/MateriaProjectRunner.hx) |
| Building or mechanical HXD | Domain configuration, component types, occurrences and authored relationships | [ComponentContract](src/ComponentContract.hx), [RecipeDocument](../machinekit/authoring/src/RecipeDocument.hx) |
| Part HXD, where adopted | Feature IDs, order, parameters, formulas, suppression and authored selections | [Feature](../cadkit/haxe/src/cadkit/parametric/Feature.hx), [DocumentCodec](../cadkit/haxe/src/cadkit/parametric/DocumentCodec.hx) |
| Haxeon generator | Procedural algorithms and generated feature construction | [MachineKitRecipes](../machinekit/haxe/src/machinekit/document/MachineKitRecipes.hx) |
| Editor project | Accepted snapshots, undo, redo, previews and publication | [ProjectEditCoordinator](../app/src/ProjectEditCoordinator.hx) |

An HXD assembly can supply inputs to a code-generated part. Editing the part changes those inputs. Editing an internal generated feature requires an explicit conversion to an independent part, with new ownership and a reference map. Standalone CadKit documents continue to own their feature histories. Keep generated B-reps, meshes, solver state and caches outside authored HXD.

## Manifest boundary

The pilot reads the linear module's two CAD preview configurations and derives the record the current JSON consumer expects. Keep its HXD fixture in tests. A real project chooses one manifest. Opening a directory with two candidates must require explicit selection.

[ProjectManifestSource](../app/src/ProjectManifestSource.hx) captures the source and decoded record for both formats. [The runner](../app/src/MateriaProjectRunner.hx) uses that snapshot for preflight, variant selection and generation. Build paths resolve relative to the manifest. The HXD reader rejects unsupported fields.

[The scene controller](../app/src/SceneDocumentController.hx) distinguishes design documents from generators before requesting approval. Direct opens and saved project references show the selected entrypoint and module without executing code. The loader checks the approved source again before generation, including background variant loads. Reopen a changed manifest to review it. This check covers the manifest itself. Approval still requires trust in the generator and its dependencies. Explicit command-line project launches retain their existing execution behavior.

## References across documents

Give each project document a stable ID independent of its path. Resolve a target using document ID, target kind and local authored ID. Include the occurrence path for assembly-specific selections. A rename or file move changes display or location only. A copy receives a new document ID and rewrites internal links in one transaction. Reject duplicate IDs, missing targets, kind mismatches and dependency cycles with the referring source location.

[PersistentReference](../cadkit/haxe/src/cadkit/parametric/PersistentReference.hx) already qualifies targets by document and kind. It requires positive numeric feature IDs. Maintain a mapping from authored HXD IDs to CadKit feature IDs for each projection. Never cast HXD IDs to numbers or persist traversal positions. [AssemblyFeatureReference](../projectkit/src/materia/assembly/AssemblyFeatureReference.hx) already pairs a member with a feature. Preserve that distinction when selecting a particular instance of a shared part.

Prefer named interfaces such as connectors, datums and feature outputs. For subshapes reuse [TopologyReference](../cadkit/haxe/src/cadkit/parametric/TopologyReference.hx) and [TopologyResolver](../cadkit/haxe/src/cadkit/parametric/TopologyResolver.hx). Preserve the author’s selection intent separately from the last successful resolution. A lost or ambiguous edge blocks publication and presents repair candidates. Never silently pick the first candidate.

## CAD pilot and acceptance tests

1. Start with one box, one named face and a dependent hole. Use a separate optional authoring package so the CAD kernel stays independent of HXD. Reuse CadKit constructors and the feature dependencies already supported by [FeatureCodec](../cadkit/haxe/src/cadkit/parametric/FeatureCodec.hx).
2. Bind HXD expressions once. Feed resolved dimensions and ordered dependencies into CadKit. Its regeneration graph handles geometry. Inspectors write through source transactions.
3. Change a dimension through source and through the inspector. Compare bounds, volume, dependency order and hole placement. Reopen with an empty cache and repeat after renaming the part and moving its file.
4. Force a missing target, an ambiguous selection and a failed operation. Keep the prior source, geometry, BOM and undo cursor. A successful multi-document edit publishes once after all affected documents validate and regenerate.
5. Test a failed save between files. Per-file atomic replacement alone cannot guarantee project consistency. Choose and test a recovery journal or versioned snapshots before enabling multi-file writes.

# ADR 001 — One owner for component configuration

**Status** — Accepted for the prototype, 2026-12-22. Migration of existing projects is a separate decision.

## Context

[The two baseline fixtures](AUTHORING_AUDIT.md) demonstrate a useful overlap. Both systems know how to give an occurrence a local value equal to its default and keep it fixed when the default changes. They store that intent in different places.

An architectural type is independent of its solids. The same Studio window can produce different CAD definitions in walls of different depths. Mechanical projects can regenerate a recipe document from code, then reconcile a saved CAD document against it. In that workflow, absence of an override is ambiguous.

A local MotorPlate experiment with [reconcileDocument](../machinekit/haxe/src/machinekit/document/MachineKitRecipes.hx) showed why ownership matters. Source supplied an 8 mm occurrence override. Resetting it yielded 6 mm. Reconciling the saved reset against regenerated source returned 8 mm without a diagnostic. In a separate check, setting the generated 6 mm definition default to 6 mm left the CAD input's user-edit marker false. The issue concerns regeneration. A normal CAD round trip preserves explicit instance overrides.

## Decision

For a component adopted into the new project authoring model, **HXD is the editable configuration**. ComponentKit owns type references, field presence, shared edits, resets and parameter inspection. The host chooses the domain contract, validates the completed candidate and publishes it. Haxeon callers use the same operations as the editor. A future in-memory construction API must avoid a textual round trip per generated part.

| Concern | Owner |
| --- | --- |
| Syntax, expressions, typed evaluation, source edits | Shared [HXD packages](../hxd/README.md) |
| Shared properties and inspection | [ComponentKit](src/ComponentContract.hx) |
| Opening declarations, host rules and schedules | ArchKit and BIMKit |
| Mechanical declarations, engineering rules, material restrictions, connector frames and BOM policy | MachineKit |
| Mapping recipe inputs to HXD and building mechanical CAD output | Optional [MachineKit authoring package](../machinekit/authoring/README.md) |
| Feature history, shapes, CAD operators and standalone part editing | CadKit |
| Assembly structure, relationships and saved state | ProjectKit and the owning domain |
| Preview, publishing and project undo | Materia editor |

ComponentKit depends on HXD only. Domain bindings depend on ComponentKit. Native geometry and editor code stay out of ComponentKit. MachineKit, CadKit and ProjectKit do not need an authoring dependency to build a standalone part.

### Precedence and identity

1. A local field wins, including a formula, an explicit zero, an allowed HXD `null`, or a value equal to the parent.
2. An omitted shared field on a typed occurrence follows the definition through an HXD dependency.
3. An omitted definition field uses the declared fallback. Required fields without a fallback cannot be reset. A type pin equal to its fallback remains an authored field.
4. Reset removes the field. Literal controls cannot replace or remove formulas. For migrated components, a generator must consume the resolved configuration. It cannot reapply its own editable overrides after evaluation.

Keep recipe ID and version, authored type ID, occurrence ID, CAD definition identity and BOM key distinct. Use the authored occurrence ID and connector name for persistent mechanical references within a document. Qualify IDs across documents and subassemblies. A geometry key may split one type or share solids across types. Never use it to identify edit targets.

### Editing and persistence

A host builds a candidate from the last accepted snapshot, resolves HXD dependencies, runs domain checks and prepares any required derived output. Only a successful candidate replaces the project state. The editor transaction records one source change. Undo and redo restore the associated source and regenerate derived output. A failed candidate leaves history, geometry, mates and BOM untouched.

[ArchitectureSession](../app/src/ArchitectureSession.hx) and the opt-in [RecipeProject](../app/src/RecipeProject.hx) use the same project edit coordinator. Each host owns its own document. The mechanical prototype stages a fresh CAD document and validates the BOM before swapping projections. History retains the two source snapshots for each edit. The [fixed assembly fixture](../machinekit/tests/authoring/plate-stack.hxd) exercises named connectors and stable mate endpoints after a type fork. The [motor mount](../machinekit/tests/authoring/motor-mount.hxd) uses one schema with a separate type family per registered recipe and expressions across families. Migration remains untested.

Standalone CAD retains its document codec, native parameters, sketches, features and undo. For adopted project components, a generated CAD document is disposable. Editing an exported copy has no effect on its HXD source. Geometry-only controls such as preview detail are outside the mechanical recipe contract.

## Alternatives considered

- A common inspector above two permanent stores improves presentation but leaves regenerated and saved edits competing for authority.
- Universal CAD definitions would tie the authored type to a geometry representation and require native CAD in workflows that currently run on WebAssembly.
- Another independent parameter graph would duplicate HXD defaults, expressions and dependency tracking.

## Migration and reversal criteria

Keep the existing mechanical project path working until the new path proves equivalent. Migrate one document at a time. Import explicit overrides, user-edited defaults and stable identities where the evidence exists. Report ambiguous resets or inferred identities to the user. Never silently guess, dual-write, or retire the legacy reader before verifying round trips.

Before production adoption, test project undo, code-generated assemblies, named connectors, make-unique behavior, catalog and optional inputs, migrations and large assembly latency. Reconsider the boundary if topology-dependent edits cannot survive regeneration or if the HXD model needs a second handwritten recipe schema. The [roadmap](ROADMAP.md) tracks those gates.

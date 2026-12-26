# ADR 003 — One extension path for built-in, external and project components

**Status** — Design finalized after [independent review](PROVIDER_REVIEW.md). Implementation remains open. Extends [ADR 001](ADR-001-component-authoring.md) and [ADR 002](ADR-002-project-and-feature-authoring.md). Existing HXON syntax and project files remain valid. [ADR 006](ADR-006-component-model.md) sets the end state and will replace the `ComponentType` rule below once its prototype passes.

## Decision

A component family supplied by MachineKit, a manufacturer or a project author uses the same public path for declaration, resolution, editing and validation. A provider supplies a definition and its supported capabilities. The provider's origin must not change how an occurrence is placed, referenced or edited.

Keep the existing distinction between a project document reference and a reusable family. A designer can link an ordinary part without first publishing a library. A reusable family can expose parameters, stable named connectors and optional engineering data. Either can supply an occurrence to the same assembly. Missing capabilities stay absent. An ordinary part acquires no purchasing or mechanical behavior merely by being linked.

## What stays authoritative

| Concern | Owner |
| --- | --- |
| Syntax, expressions, typed evaluation and source-preserving changes | Haxeon HXON |
| Type assignment, inheritance, local overrides, resets and inspection | ComponentKit |
| Document IDs, relative paths and project membership | ProjectKit |
| Approved executable recipes for a project | Host selects a ComponentRegistry instance |
| Resolved aliases and exact generator versions for an edit | MachineKit RecipeContract |
| Geometry and feature history | CadKit or the referenced CAD document |
| Domain parameters, connector meaning, engineering checks and BOM policy | Provider |
| Atomic publication, undo and redo | Editing host |

Keep ComponentKit independent of native geometry, MachineKit and the editor. Introduce a shared interface there only for behavior that independent consumers exercise. Keep executable adapters in the packages that own them.

## Source and resolution

The existing [servo mount](../../manufacturing/machinekit/tests/authoring/servo-mount.hxon) binds a local alias to a versioned recipe, then declares a type and occurrences. The [lug pair](../../app/examples/lug-pair.assembly.hxon) refers to an existing document twice. Preserve both files and their editable owners.

1. Resolve the recipe ID from the host's approved set and require its exact generatorVersion. Bind a document-local alias once. Reject ambiguous aliases, unavailable versions and conflicting identities with a diagnostic at the declaration.
2. Use that same resolution for schema binding, inspection, validation, projection and reopen. An alias, a type ID, an occurrence ID, a geometry cache key and a purchase key serve different purposes. Never substitute one for another.
3. A project family exposes declared CAD inputs and connectors through its ProjectKit document ID. Ordinary links require neither. A document cannot install, fetch or authorize a provider. Preserve unresolved source and keep the last accepted revision on failed edits.
4. Reuse the same domain operations from the GUI and Haxeon code. Preserve code-generated ownership where arbitrary procedural intent cannot be reconstructed from HXON.

## Binding and retirement order

Use the existing [ComponentRegistry](../../manufacturing/machinekit/haxe/src/machinekit/component/ComponentRegistry.hx) per project. A built-in and an external executable family both supply a MachineKit `ComponentType`. [RecipeContract](../../manufacturing/machinekit/authoring/src/RecipeContract.hx) retains the resolved types for an accepted revision. Project CAD families use the same ComponentKit field and override rules through a document adapter. Keep executable code out of ComponentKit. No new provider interface, capability registry, plugin loader or syntax is needed.

1. Pass the selected registry into `RecipeDocument.loadRegistered`. Bind aliases once. Preserve aliases referenced by expressions, the existing contract string and exact integer version pins. Report missing recipes and incompatible versions at the declaration.
2. In `MachineAssemblyDocuments.recipeDefinition`, use the member’s bound type. In [MachineKitRecipes](../../manufacturing/machinekit/haxe/src/machinekit/document/MachineKitRecipes.hx), let the evaluator supply that type to `component`. Remove both default lookups on this path. Keep the existing identity guard while downstream dispatch can select a different type.
3. Scope CadKit geometry and connector dispatch to the document’s resolved evaluators. Reject conflicting registrations before mutation until dispatch is isolated. Retire permanent project stand-ins and replace global identity guards in contract construction and export with checks against the binding once same-ID isolation passes.
4. Pass the registry through reconstruction and reopen. Remove `recordBuiltin` and implicit `fallback()` from the codec when all callers supply their selection and encode/decode order cannot change it.

## Acceptance

Run the servo mount and a separately packaged family through schema binding, overrides, formulas, geometry, connectors, undo and reopen. Test unavailable recipes, alias collisions and version mismatches without changing accepted source. Open two projects with different implementations of the same ID in both orders. Verify each retains its own geometry, connectors and reconstructed components. Preserve plain links. Defer version ranges and library conventions until explicit upgrade and rollback can be demonstrated.

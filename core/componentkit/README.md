# ComponentKit

ComponentKit provides shared type properties for HXON documents. A family
pairs a definition block with an instance block and a literal reference
field. The definition's schema fields are the shared properties. Each must
have a matching name and type in the instance schema. Other instance
fields remain local.

A host checks the family against its schema and uses `TypeFamily.inherited`
in the contextual defaults resolver. The HXON evaluator tracks references
and cycles. An authored instance field, including a formula, takes
precedence over the type. Static instance defaults apply when there is
no type.

`assign` adopts a type's values for literal properties on first assignment.
Changing the type retains overrides. Detaching materializes only inherited
values. `set` accepts scalar values or null to remove an override. The
host supplies the unit suffixes and path convention. All edits produce
candidate documents. Rebind the candidate, validate the entire model and
publish it as one undoable edit.

`TypeIndex` lists named definitions directly under the root and finds
instances at any depth, including fully overridden users. The host owns
ID allocation, deletion policies and domain validation.

The package uses the workspace's HXON snapshot under
`hxon`. It imports no ArchKit, BIM or UI classes.
See [the switch preset test](tests/src/TypeFamilyTests.hx) for a
non-architectural example and [the opening adapter](../../aec/archkit/src/OpeningTypes.hx)
for a complete integration.

Run `haxeon/scripts/haxeon test --project componentkit/tests` from the
Materia root.

## Component authoring

[ComponentContract](src/ComponentContract.hx) describes shared parameters and
reads their values from an existing validated HXON binding. Use the same
snapshot for the document and evaluator. Its path convention is
`kind.id_<hex>.<field>`. An inherited value can itself come from a formula.
`canReset` describes a local literal with a parent or a definition fallback.

Use `edit` to create a candidate and `reset` to remove a literal. HXON
`null` is a value (`Nil`), distinct from removing the field. The host must
bind and validate the entire candidate before committing it.

[ComponentDiagnostic](src/ComponentDiagnostic.hx) carries a stable code, severity,
message, persistent subject ID and optional source byte offset. An empty ID
indicates a document-wide finding. Domains define their own rules and codes.
Hosts can use the ID to select the affected member or relationship.

See [ADR 001](ADR-001-component-authoring.md), [ADR 002](ADR-002-project-and-feature-authoring.md),
the [roadmap](ROADMAP.md) and the [mechanical example](../../manufacturing/machinekit/authoring/README.md).

The [component extension path](ADR-003-component-providers.md) and
[assembly boundaries](ADR-004-assembly-architecture.md) incorporate the
[independent review](PROVIDER_REVIEW.md). The roadmap tracks implementation separately.

[ADR 006](ADR-006-component-model.md) sets the long-term component model. It is not implemented.

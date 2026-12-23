# HXD project authoring

This experimental reader validates Haxeon CAD preview manifests without file access or generator execution. The [linear module fixture](tests/linear-module.project.hxd) is a test translation of the [live TOML project](../../machinekit/examples/linear-module/materia.project.toml). The live project still uses TOML. The fixture lives under tests so the project has just one authoritative manifest.

```haxe
final manifest = ProjectManifest.parse(source).unwrap();
final record = manifest.toTable();
```

The [schema](project.schema.hxd) covers version 1, a Haxeon build manifest, named CAD preview entrypoints, cache opt-in and optional configuration or study variants. IDs are the labels of entrypoint and variant blocks. They occupy separate namespaces. The project label and variant display labels are human-readable. All field values are literals. Omitted cache settings produce no cache declaration. Enabling the cache produces the existing empty declaration.

Use `manifest.document.edit` with the current field for source-preserving replacements. Inserting a new field with `setField` requires a block with an explicit HXD ID. Reparse and validate the resulting source before accepting it. The record is a derived compatibility view. It carries no authorization to run code.

Run from the repository root with `./haxeon/scripts/haxeon test --project projectkit/authoring/tests`. The tests compare the complete normalized record against the existing project, including ordered variants and both entrypoints.

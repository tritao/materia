# Project authoring

The experimental `projectkit.authoring` package reads document projects and CAD preview generators into one typed `ProjectModel`. The two cases have different loading rules. Reading either form never compiles a project or launches code.

## Document projects

The [mixed example](../../examples.project.hxd) links the Riverside building, a MachineKit motor mount and a CadKit pivot lug. A project with only one part can be as small as this.

```hcl
project "Mechanism" {
  version = 1
  root = "c1"

  document "Pivot lug" #c1 {
    kind = "part"
    source = "parts/lug.part.hxd"
  }
}
```

Name the file `materia.project.hxd` or use another name ending in `.project.hxd`. Each link needs a unique HXD block ID. The root is the ID without the leading `#`. Keep the ID when renaming a display label or moving a file. IDs belong to the registry and are independent of IDs inside the linked design.

| Link kind | Filename ending | Required HXD root |
| --- | --- | --- |
| `building` | `.hxd` | `Building` |
| `assembly` | `.hxd` | `assembly` |
| `part` | `.part.hxd` | `part` |

Use distinct, slash-separated paths relative to the manifest directory. Absolute paths, empty segments, backslashes, colons, `.` and `..` are rejected. The loader reserves `.part.hxd` for parts and excludes project and schema files. It uses `std.fs.Root` so symlinks cannot lead outside the project. Platforms without bounded filesystem access can still parse manifest text.

## API

```haxe
import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectReader;

final model = ProjectReader.parse("materia.project.hxd", source).unwrap();
final opened = ProjectFiles.open("examples.project.hxd").unwrap();
final part = opened.byId("c1");
```

`ProjectReader.parse` is pure. It validates the manifest and resolves the root link without reading files. Use `ProjectReader.fromDocument` to validate an edited HXD syntax tree before accepting an edit. Both the [document schema](documents.schema.hxd) and the [generator schema](project.schema.hxd) require literal metadata.

`ProjectFiles.open` also reads each linked file, parses its HXD syntax and checks the declared kind. A bad link fails the entire open and identifies the document in the diagnostic. Domain kits remain responsible for engineering validation and geometry. Desktop project browsing and editing are separate work.

## Generator compatibility

Existing `.project.toml` files and the experimental [HXD generator fixture](tests/linear-module.project.hxd) produce the `Generator` case. The latter corresponds to the [linear module TOML project](../../machinekit/examples/linear-module/materia.project.toml). Use one authoritative manifest per project.

The TOML adapter retains preview entrypoints, cache input lists, recipe flags, variants, dynamic parts, motion paths and UI extension metadata. Live generator manifests can reference build files in other directories. These references remain inert strings. The caller must handle execution approval separately. The original `ProjectManifest.parse` and `toTable()` API remains available for HXD generator callers.

## Verification

Run the portable suite from the repository root.

```sh
./haxeon/scripts/haxeon test --project projectkit/authoring/tests
./haxeon/scripts/haxeon test --project projectkit/authoring/tests --target wasm32
```

# Project authoring

The experimental `projectkit.authoring` package reads document projects and CAD preview generators into one typed `ProjectModel`. The two cases have different loading rules. Reading either form never compiles a project or launches code.

## Document projects

The [mixed example](../../../examples.project.hxd) links the Riverside building, a MachineKit motor mount and a CadKit pivot lug. A project with only one part can be as small as this.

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

## Assembly dependencies

An assembly can reference a part in the same manifest with `linkedPart "Left lug" #c1 { document = "b1" }`. The literal ID identifies the manifest link. Each occurrence has a separate local ID. ProjectKit rejects missing links and targets of the wrong kind before publishing a manifest edit. `ProjectFiles.reopen` reads only the selected design and its direct part dependencies through the bounded project directory. The assembly's `LinkedDocument.parts` map holds the saved HXD source for each referenced part.

## API

```haxe
import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectReader;

final model = ProjectReader.parse("materia.project.hxd", source).unwrap();
final opened = ProjectFiles.open("examples.project.hxd").unwrap();
final part = opened.byId("c1");
```

`ProjectReader.parse` is pure. It validates the manifest and resolves the root link without reading files. Use `ProjectReader.fromDocument` to validate an edited HXD syntax tree before accepting an edit. The [shared schema](project.schema.hxd) and reader require literal metadata.

`ProjectFiles.open` also reads each linked file, parses its HXD syntax and checks the declared kind. A bad link fails the entire open and identifies the document in the diagnostic. Domain kits remain responsible for engineering validation and geometry. The [desktop browser](../../../app/README.md#browsing-a-design-project) opens the root and lets you select the other designs in separate tabs.

Use `ProjectFiles.create(path, "Workshop", "Pivot lug", "parts/lug.part.hxd")` to create a manifest around an existing design. The path must end in `.project.hxd`. The reader checks the startup link before the exclusive file creation. The result contains the validated snapshot, ready for further edits.

Pass HXD source text as the optional fifth argument to create the startup design alongside the manifest. ProjectKit validates the pair first and creates each file exclusively. If manifest creation fails, it checks that the new design still matches the template before removing it. The two creations are separate filesystem operations. A process interruption can leave the design by itself. Template selection and geometry validation belong to the application.

Use `ProjectFiles.setRoot(path, opened.source, "c1")` to change the startup document by ID. It validates the edited manifest and all linked files, checks the original source against disk, then replaces the manifest atomically. Keep the returned source for subsequent edits. The check and replacement are separate filesystem operations, so callers should coordinate concurrent writes.

Pass a `ProjectEdit` to `ProjectFiles.edit` to get an updated, validated snapshot. Use `AddLink` for a file already on disk. Use `CreateLink("Bracket", "bracket.part.hxd", templateText)` to create the file and link it in one edit. The latter uses the same exclusive design creation and rollback as template project creation. Other edits write only the manifest.

```haxe
final added = ProjectFiles.edit(path, opened.source, AddLink("Bracket", "parts/bracket.part.hxd")).unwrap();
final id = added.documents[added.documents.length - 1].link.id;
final named = ProjectFiles.edit(path, added.source, RenameLink(id, "Front bracket")).unwrap();
final removed = ProjectFiles.edit(path, named.source, RemoveLink(id)).unwrap();
```

Adding an existing file assigns a fresh ID and infers its kind from the HXD root. Renaming preserves the ID. Use `SetStartup(id)` before removing the current startup link. Reuse the returned snapshot for the next operation so stale edits are rejected.

## Generator projects

A generator declares how to build a scene. See the [linear module](../../../manufacturing/machinekit/examples/linear-module/materia.project.hxd) for variants and the [picking station](../../../manufacturing/machinekit/examples/picking-station/materia.project.hxd) for a UI extension. Rendering the linear module requires the [HG rail reference and HZMotion support models](../../../tools/suppliers/README.md#hzmotion-motor-mounts-and-screw-supports). You can inspect its manifest without downloading supplier models.

```hcl
project "Machine" {
  version = 1
  manifest = "haxeon.toml"
  defaultEntrypoint = "preview"

  entrypoint "preview" {
    module = "MachinePreview"
    function = "preview"
    cache = true
  }
}
```

`ProjectReader.parseGenerator` validates entrypoints and variants and rejects document projects. The build manifest path is relative to the project. Haxeon owns that file and its build settings. ProjectKit never runs generators or UI commands. Desktop Open asks for approval before execution.

Caching defaults to off. Enable it for deterministic generators. The runner records file reads automatically. Set `documentInput = true` for generators that accept recipe text. Only these entrypoints may set `reconcilesSavedRecipe = true`.

## Migrating older projects

Run `python3 tools/migrate-projects.py path/to/materia.project.toml` with Python 3.11 or newer. It creates a sibling `.project.hxd` file, leaves the input intact and refuses to overwrite an existing output. Review it, update stored project paths and remove the old project file. Legacy demo variants become configurations. Manual cache input lists are dropped with a warning. Keep Haxeon build manifests in TOML.

## Verification

Run the portable suite from the repository root.

```sh
./haxeon/scripts/haxeon test --project core/projectkit/authoring/tests
./haxeon/scripts/haxeon test --project core/projectkit/authoring/tests --target wasm32
```

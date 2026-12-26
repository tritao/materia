# Project authoring

The experimental `projectkit.authoring` package reads document projects and CAD preview generators into one typed `ProjectModel`. The two cases have different loading rules. Reading either form never compiles a project or launches code.

## Document projects

The [mixed example](../../../examples.project.hxon) links the Riverside building, a MachineKit motor mount and a CadKit pivot lug. A project with only one part can be as small as this.

```hcl
project "Mechanism" {
  version = 1
  root = "c1"

  document "Pivot lug" #c1 {
    kind = "part"
    source = "parts/lug.part.hxon"
  }
}
```

Name the file `materia.project.hxon` or use another name ending in `.project.hxon`. Each link needs a unique HXON block ID. The root is the ID without the leading `#`. Keep the ID when renaming a display label or moving a file. IDs belong to the registry and are independent of IDs inside the linked design.

| Link kind | Filename ending | Required HXON root |
| --- | --- | --- |
| `building` | `.hxon` | `Building` |
| `assembly` | `.hxon` | `assembly` |
| `part` | `.part.hxon` | `part` |

Use distinct, slash-separated paths relative to the manifest directory. Absolute paths, empty segments, backslashes, colons, `.` and `..` are rejected. The loader reserves `.part.hxon` for parts and excludes project and schema files. It uses `std.fs.Root` so symlinks cannot lead outside the project. Platforms without bounded filesystem access can still parse manifest text.

## Assembly dependencies

An assembly can reference a part in the same manifest with `linkedPart "Left lug" #c1 { document = "b1" }`. The literal ID identifies the manifest link. Each occurrence has a separate local ID. ProjectKit rejects missing links and targets of the wrong kind before publishing a manifest edit. `ProjectFiles.reopen` reads only the selected design and its direct part dependencies through the bounded project directory. The assembly's `LinkedDocument.parts` map holds the saved HXON source for each referenced part.

## Part families

A part link can declare the family it publishes. Each `input` maps a public length name to the hex ID of a `param` block in the part, and `base = true` asks for the fixed base connector.

```hcl
document "Plate" #c1 {
  kind = "part"
  source = "plate.part.hxon"
  family {
    base = true
    input "thickness" { param = "a1" }
  }
}
```

The reader exposes it as `ProjectLink.family`. Only parts can declare one, and each link at most one. Input names are identifiers other than `type` and `material`, and no two may bind the same parameter. This is a declaration: ProjectKit does not evaluate the parameter or register a component.

`PublishFamily(id, {inputs: ["thickness" => "a1"], base: true})` adds the block with `ProjectFiles.edit`, keeping the rest of the manifest as written. It rejects a link that already has a family and an ID that is not a `param` block of the part. Opening a project does not repeat that last check, so a later edit to the part cannot stop the project from loading; the consuming kit must check again.

## API

```haxe
import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectReader;

final model = ProjectReader.parse("materia.project.hxon", source).unwrap();
final opened = ProjectFiles.open("examples.project.hxon").unwrap();
final part = opened.byId("c1");
```

`ProjectReader.parse` is pure. It validates the manifest and resolves the root link without reading files. Use `ProjectReader.fromDocument` to validate an edited HXON syntax tree before accepting an edit. The [shared schema](project.schema.hxon) and reader require literal metadata.

`ProjectFiles.open` also reads each linked file, parses its HXON syntax and checks the declared kind. A bad link fails the entire open and identifies the document in the diagnostic. Domain kits remain responsible for engineering validation and geometry. The [desktop browser](../../../app/README.md#browsing-a-design-project) opens the root and lets you select the other designs in separate tabs.

Use `ProjectFiles.create(path, "Workshop", "Pivot lug", "parts/lug.part.hxon")` to create a manifest around an existing design. The path must end in `.project.hxon`. The reader checks the startup link before the exclusive file creation. The result contains the validated snapshot, ready for further edits.

Pass HXON source text as the optional fifth argument to create the startup design alongside the manifest. ProjectKit validates the pair first and creates each file exclusively. If manifest creation fails, it checks that the new design still matches the template before removing it. The two creations are separate filesystem operations. A process interruption can leave the design by itself. Template selection and geometry validation belong to the application.

Use `ProjectFiles.setRoot(path, opened.source, "c1")` to change the startup document by ID. It validates the edited manifest and all linked files, checks the original source against disk, then replaces the manifest atomically. Keep the returned source for subsequent edits. The check and replacement are separate filesystem operations, so callers should coordinate concurrent writes.

Pass a `ProjectEdit` to `ProjectFiles.edit` to get an updated, validated snapshot. Use `AddLink` for a file already on disk. Use `CreateLink("Bracket", "bracket.part.hxon", templateText)` to create the file and link it in one edit. The latter uses the same exclusive design creation and rollback as template project creation. Other edits write only the manifest.

```haxe
final added = ProjectFiles.edit(path, opened.source, AddLink("Bracket", "parts/bracket.part.hxon")).unwrap();
final id = added.documents[added.documents.length - 1].link.id;
final named = ProjectFiles.edit(path, added.source, RenameLink(id, "Front bracket")).unwrap();
final removed = ProjectFiles.edit(path, named.source, RemoveLink(id)).unwrap();
```

Adding an existing file assigns a fresh ID and infers its kind from the HXON root. Renaming preserves the ID. Use `SetStartup(id)` before removing the current startup link. Reuse the returned snapshot for the next operation so stale edits are rejected.

## Document variants

A variant is a small HXON file that starts from a complete document and changes blocks by ID. It works for buildings, assemblies and parts, because it only knows the file format.

```hcl
variant "Long arm" {
  base = "lug.part.hxon"
  set "41" { length = 75mm }
  replace { extrude "Body" #b1 { source = "a1" amount = 16mm } }
  add "a1" { point #15 { x = 5mm y = 5mm } }
  remove "42" {}
}
```

| Change | Effect |
| --- | --- |
| `set "id" { … }` | Assign one or more values. Other values and child blocks stay. |
| `replace { … }` | Swap whole blocks of the same kind and ID, keeping their place. |
| `add "id" { … }` | Append blocks inside the named block. |
| `remove "id" {}` | Delete the block and everything inside it. |

Changes apply in file order. A change stops with an error if its target is not in the base, so an edited base cannot silently drop part of a variant. Setting the same value twice is also an error. There are no conditions or formulas across files.

### Stacks

`base` names a complete document or another variant. `overlays` lists more variants of the same document. Both are paths relative to the variant file, without `..`.

```hcl
variant "Shop-built, Z roof" {
  base = "house.hxon"
  overlays = ["z-roof.hxon", "workshop-panels.hxon"]
  set "f9" { thickness = 150mm }
}
```

The files apply in order: the complete document, the overlays as listed, then the variant's own changes. Each file is read once, even when two overlays share a base.

- A file overrides every file it builds on. In a chain, the variant on top has the last word.
- Overlays that do not build on each other must agree. Different values for one field are an error that names both files, unless the combining variant sets that field itself. Equal changes are not a conflict.
- One overlay cannot remove or replace a block that another one edits. Make one the base of the other to give them an order.


`DocumentVariant.open(path)` returns the text of either kind of file. The result is an ordinary document whose title carries the names of the complete document and of the variant. A variant that is a design of its own, not an option, sets `title = "…"` beside `base` to replace that title. Variants built on it add their names to the new one. Pass it to the kit's own parser, which checks it like any other design. `DocumentVariant.load(path)` also gives the `layers`. Pass a parser's error to `explain`, which adds the file that the mistake is from. See the [Z purlin roof](../../../aec/framingkit/examples/housing-t2-m3-z-roof.hxon) for a house.

### Editing a variant

`revise(edited)` takes the changed text of the composed document and returns the variant with those changes in its own file. The files below never change. Comments and layout stay where the edit does not touch them. It refuses an edit that the file cannot state, such as a new title for the base. `at(path)` gives the same variant another file name in the same folder, and refuses the name of a file it builds on.

The app and the MCP server open a variant like any other document and save it this way. A linked document of a project can be a variant too. The `variant` blocks of a generator project below are unrelated. They pass options to code.

## Generator projects

A generator declares how to build a scene. See the [linear module](../../../manufacturing/machinekit/examples/linear-module/materia.project.hxon) for variants and the [picking station](../../../manufacturing/machinekit/examples/picking-station/materia.project.hxon) for a UI extension. Rendering the linear module requires the [HG rail reference and HZMotion support models](../../../tools/suppliers/README.md#hzmotion-motor-mounts-and-screw-supports). You can inspect its manifest without downloading supplier models.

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

## Verification

Run the portable suite from the repository root.

```sh
./haxeon/scripts/haxeon test --project core/projectkit/authoring/tests
./haxeon/scripts/haxeon test --project core/projectkit/authoring/tests --target wasm32
```

import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectModel;
import projectkit.authoring.ProjectModel.ProjectGenerator;
import projectkit.authoring.ProjectReader;
import projectkit.authoring.ProjectReader.ProjectSchemaInput;
import std.expression.Context;
import std.fs.Files;
import std.fs.TempDir;
import std.schema.Hxon;
import std.schema.Schema;
import std.test.Expect;

final mixed = Embed.text("../../../../../examples.project.hxon");
final generator = Embed.text("../../../../../manufacturing/machinekit/examples/linear-module/materia.project.hxon");

function build(project:ProjectModel):ProjectGenerator {
  return switch project.content {
    case Generator(data): data;
    case Documents(_, _): throw Exception("Expected a generator");
  };
}

function rejects<T>(result:Result<T, String>, fragment:String):Void {
  switch result {
    case Ok(_): throw Exception("Expected rejection: " + fragment);
    case Err(message):
      if (!message.contains(fragment)) throw Exception('Expected "$fragment" in "$message"');
  }
}

@:test function mixedProject():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("materia.project.hxon");
  Files.writeText(path, mixed).unwrap();
  for (dir in ["aec/archkit/examples", "manufacturing/machinekit/tests/authoring", "core/cadkit/examples"])
    Files.createDirectory(temp.path.join(dir)).unwrap();
  Files.writeText(temp.path.join("aec/archkit/examples/house.hxon"),
    Embed.text("../../../../../aec/archkit/examples/house.hxon")).unwrap();
  Files.writeText(temp.path.join("manufacturing/machinekit/tests/authoring/motor-mount.hxon"),
    Embed.text("../../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon")).unwrap();
  rejects(ProjectFiles.open(path), "#c1");
  final part = temp.path.join("core/cadkit/examples/lug.part.hxon");
  Files.writeText(part, 'assembly "Wrong" {}').unwrap();
  rejects(ProjectFiles.open(path), "expected one part");
  Files.writeText(part, "part {").unwrap();
  rejects(ProjectFiles.open(path), "lug.part.hxon");
  Files.writeText(part, Embed.text("../../../../cadkit/examples/lug.part.hxon")).unwrap();
  rejects(ProjectFiles.setRoot(path, mixed, "missing"), "Unknown project document");
  final updated = ProjectFiles.setRoot(path, mixed, "c1").unwrap();
  Expect.equal(updated, mixed.replace('root = #a1', 'root = #c1'));
  rejects(ProjectFiles.setRoot(path, mixed, "b1"), "manifest changed");
  Expect.equal(ProjectFiles.open(path).unwrap().source, updated);
  Expect.equal(ProjectFiles.setRoot(path, updated, "a1").unwrap(), mixed);
  rejects(ProjectFiles.edit(path, mixed, RemoveLink("a1")), "startup");
  rejects(ProjectFiles.edit(path, mixed, AddLink("Escape", "../escape.hxon")), "relative");
  rejects(ProjectFiles.edit(path, mixed, RenameLink("b1", "  ")), "Empty label");
  rejects(ProjectFiles.edit(path, mixed, AddLink("Duplicate", "core/cadkit/examples/lug.part.hxon")), "Duplicate");
  final renamed = ProjectFiles.edit(path, mixed, RenameLink("c1", 'Lug "A"')).unwrap();
  Expect.that(renamed.byId("c1")?.link?.label == 'Lug "A"');
  final removed = ProjectFiles.edit(path, renamed.source, RemoveLink("c1")).unwrap();
  Expect.that(removed.byId("c1") == null && removed.source.startsWith("// The root"));
  final added = ProjectFiles.edit(path, removed.source,
    AddLink("Pivot lug", "core/cadkit/examples/lug.part.hxon")).unwrap();
  Expect.equal(added.documents.length, 3);
  Expect.that(added.documents[2].link.id != "c1" && added.documents[2].link.kind == Part);
  rejects(ProjectFiles.edit(path, removed.source, RenameLink("a1", "Old")), "manifest changed");
  Expect.equal(Files.readText(path).unwrap(), added.source);
  Files.writeText(path, mixed).unwrap();
  final opened = ProjectFiles.open(path).unwrap();
  Expect.equal(opened.source, mixed);
  Expect.equal(opened.documents.length, 3);
  Expect.equal(opened.documents[0].document.roots[0].kind, "Building");
  Expect.equal(opened.documents[1].document.roots[0].kind, "assembly");
  Expect.equal(opened.documents[2].document.roots[0].kind, "part");
  Expect.that(opened.byId("c1") == opened.documents[2]);
  Expect.that(opened.byId("missing") == null);
  Files.writeText(part, "part {").unwrap();
  rejects(ProjectFiles.setRoot(path, mixed, "c1"), "lug.part.hxon");
  Expect.equal(ProjectFiles.reopen(path, mixed, "b1").unwrap().link.id, "b1");
  rejects(ProjectFiles.reopen(path, mixed, "c1"), "lug.part.hxon");
  rejects(ProjectFiles.reopen(path, mixed, "unknown"), "Unknown project document");
  Files.writeText(path, mixed + " ").unwrap();
  rejects(ProjectFiles.reopen(path, mixed, "b1"), "manifest changed");
}

@:test function identitySurvivesRenameAndRelocation():Void {
  final model = ProjectReader.parseHxon(mixed.replace("Riverside", "Annex").replace("aec/archkit/examples/house.hxon",
    "rooms/annex.hxon")).unwrap();
  switch model.content {
    case Documents(root, links):
      Expect.equal(root.id, "a1");
      Expect.equal(root.label, "Annex");
      Expect.equal(root.source, "rooms/annex.hxon");
      Expect.equal(links.length, 3);
    case Generator(_): throw Exception("Expected documents");
  }
}

@:test function invalidDocuments():Void {
  for (path in [
    "../other.hxon",
    "/other.hxon",
    "a/../file.hxon",
    "C:/other.hxon",
    "a//file.hxon",
    "./other.hxon",
    "a/./file.hxon"
  ]) {
    rejects(ProjectReader.parseHxon(mixed.replace("aec/archkit/examples/house.hxon", path)), "project-relative");
  }
  rejects(ProjectReader.parseHxon(mixed.replace('root = #a1', 'root = "00"')), "no block has the ID #00");
  rejects(ProjectReader.parseHxon(mixed.replace("#b1 {", "{")), "Missing document");
  rejects(ProjectReader.parseHxon(mixed.replace("#b1", "#a1")), "Duplicate");
  rejects(ProjectReader.parseHxon(mixed.replace("aec/archkit/examples/house.hxon",
    "manufacturing/machinekit/tests/authoring/motor-mount.hxon")), "Duplicate source");
  rejects(ProjectReader.parseHxon(mixed.replace("lug.part.hxon", "lug.hxon")), "invalid part");
  rejects(ProjectReader.parseHxon(mixed.replace('"part"', '"unsupported"')), "invalid unsupported filename");
  rejects(ProjectReader.parseHxon(mixed.replace('"building"', '""')), "kind");
  rejects(ProjectReader.parseHxon(mixed.replace('"building"', '"   "')), "kind");
  rejects(ProjectReader.parseHxon(mixed.replace('"building"', '"bad kind"')), "invalid kind");
  rejects(ProjectReader.parseHxon(mixed.replace("version = 1", "version = 2")), "version");
  rejects(ProjectReader.parseHxon(mixed.replace("version = 1", "version = run()")), "literal");
  rejects(ProjectReader.parseHxon(mixed.replace("version = 1", 'version = 1 manifest = "other"')), "manifest");
  rejects(ProjectReader.parse("file.hxon", mixed), ".project.hxon");
}

@:test function requiresHxon():Void {
  Expect.that(ProjectReader.parse("file.project.hxon", 'format = "materia.project"').isErr());
  rejects(ProjectReader.parse("file.project.toml", generator), ".project.hxon");
}

@:test function generatorMetadataOnly():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("materia.project.hxon");
  final recipe = Embed.text("../../../../../manufacturing/machinekit/examples/materia.project.hxon");
  Files.writeText(path, recipe).unwrap();
  rejects(ProjectFiles.setRoot(path, recipe, "a1"), "Expected a document project");
  final opened = ProjectFiles.open(path).unwrap();
  final entry = build(opened.model).entrypoints[0];
  Expect.that(entry.documentInput && entry.reconcilesSavedRecipe && opened.documents.length == 0);
  final uiManifest = 'project "Virtual picking station" {\n'
    + '  version = 1\n'
    + '  manifest = "haxeon.toml"\n'
    + '  defaultEntrypoint = "station"\n'
    + '  uiExtension {\n'
    + '    kind = "haxeon-command"\n'
    + '    protocol = "materia.project-ui.v1"\n'
    + '    manifest = "haxeon.toml"\n'
    + '    command = "ui-extension"\n'
    + '  }\n'
    + '  entrypoint "station" { module = "PickingStationPreview" function = "station" cache = true }\n'
    + '}\n';
  final ui = build(ProjectReader.parse("work.project.hxon", uiManifest).unwrap());
  Expect.that(ui.uiExtension?.command == "ui-extension");
  rejects(ProjectReader.parse(path.toString(), recipe.replace("documentInput = true", "documentInput = false")),
    "requires documentInput");
  rejects(ProjectReader.parse(path.toString(), recipe.replace("cache = true", "cache = 1")), "cache");
  rejects(ProjectReader.parse(path.toString(),
    generator.replace('defaultVariant = "standard"', 'defaultVariant = "unknown"')), "defaultVariant");
}

@:test function generatorOptions():Void {
  final frame = Embed.text("../../../../../manufacturing/machinekit/examples/extrusion-frame/materia.project.hxon");
  final entry = build(ProjectReader.parse("frame.project.hxon", frame).unwrap()).entrypoints[0];
  Expect.that(entry.cache);
  final project = ProjectReader.parseGenerator(generator).unwrap();
  Expect.equal(project.variants[0].kind, "configuration");
  final extra = generator.replace("version = 1", 'version = 1\ndynamicParts = ["base"]\nrobotMotions = "motion.json"');
  final animated = build(ProjectReader.parse("robot.project.hxon", extra).unwrap());
  Expect.equal(animated.dynamicParts[0], "base");
  Expect.that(animated.robotMotions == "motion.json");
  rejects(ProjectReader.parse("bad.project.hxon", generator.replace("version = 1", 'version = 1\nroot = "a1"')),
    "no block has the ID #a1");
}

@:test function rootSelectionAndGeneratorSeparation():Void {
  rejects(ProjectReader.parseHxon(mixed.replace('root = #a1', '')), "Missing root");
  rejects(ProjectReader.parseHxon(mixed.replace('root = #a1', 'root = #a1 entrypoint "build" {}')), "entrypoint");
  rejects(ProjectReader.parseHxon(mixed.replace('root = #a1', 'root = #a1 defaultEntrypoint = "preview"')),
    "defaultEntrypoint");
  final rootChanged = ProjectReader.parseHxon(mixed.replace('root = #a1', 'root = #c1')).unwrap();
  switch rootChanged.content {
    case Documents(root, _): Expect.equal(root.id, "c1");
    case Generator(_): throw Exception("Expected documents");
  }
}

@:test function createProject():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("New.project.hxon");
  final part = temp.path.join("lug.part.hxon");
  Files.writeText(part, 'part "Lug" {}').unwrap();
  rejects(ProjectFiles.create(path, "New", "Outside", "../lug.part.hxon"), "relative");
  rejects(ProjectFiles.create(path, "New", "Missing", "missing.hxon"), "missing.hxon");
  final created = ProjectFiles.create(path, 'Studio "A"', "Pivot", "lug.part.hxon").unwrap();
  final opened = ProjectFiles.open(path).unwrap();
  Expect.equal(opened.model.name, 'Studio "A"');
  Expect.equal(opened.documents.length, 1);
  Expect.that(opened.documents[0].link.kind == Part);
  Expect.equal(opened.documents[0].link.id, created.documents[0].link.id);
  Expect.that(ProjectFiles.create(path, "Other", "Part", "lug.part.hxon").isErr());
  Expect.equal(Files.readText(path).unwrap(), created.source);
  Expect.equal(Files.readText(part).unwrap(), 'part "Lug" {}');
}

@:test function templateProject():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("Studio.project.hxon");
  final source = "Studio.part.hxon";
  final part = temp.path.join(source);
  final template = 'part "Plate" {}';
  rejects(ProjectFiles.create(path, "Studio", "Plate", "../escape.hxon", template), "relative");
  rejects(ProjectFiles.create(path, "Studio", "Plate", source, "Building {}"), "invalid building");
  Expect.that(Files.metadata(path).isErr() && Files.metadata(part).isErr());
  Files.writeText(path, "existing manifest").unwrap();
  Expect.that(ProjectFiles.create(path, "Studio", "Plate", source, template).isErr());
  Expect.equal(Files.readText(path).unwrap(), "existing manifest");
  Expect.that(Files.metadata(part).isErr());
  Files.remove(path).unwrap();
  final created = ProjectFiles.create(path, "Studio", "Plate", source, template).unwrap();
  Expect.equal(ProjectFiles.open(path).unwrap().source, created.source);
  final other = temp.path.join("Other.project.hxon");
  Expect.that(ProjectFiles.create(other, "Other", "Part", source, 'part "Different" {}').isErr());
  Expect.equal(Files.readText(part).unwrap(), template);
  Expect.that(Files.metadata(other).isErr());
}

@:test function createLinkedDesign():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("Studio.project.hxon");
  final created = ProjectFiles.create(path, "Studio", "Plan", "plan.hxon", "Building {}").unwrap();
  final original = "// Studio designs\n" + created.source;
  Files.writeText(path, original).unwrap();
  final source = "lug.part.hxon";
  final part = temp.path.join(source);
  final text = 'part "Lug" {}';
  final change = projectkit.authoring.ProjectEdit.CreateLink("Lug", source, text);
  rejects(ProjectFiles.edit(path, created.source, change), "manifest changed");
  rejects(ProjectFiles.edit(path, original, CreateLink("Escape", "../lug.part.hxon", text)), "relative");
  rejects(ProjectFiles.edit(path, original, CreateLink("Wrong", source, "Building {}")), "invalid building");
  Expect.that(Files.metadata(part).isErr());
  Files.writeText(part, "existing").unwrap();
  Expect.that(ProjectFiles.edit(path, original, change).isErr());
  Expect.equal(Files.readText(path).unwrap(), original);
  Expect.equal(Files.readText(part).unwrap(), "existing");
  Files.remove(part).unwrap();
  final updated = ProjectFiles.edit(path, original, change).unwrap();
  Expect.that(updated.source.startsWith("// Studio designs"));
  Expect.equal(Files.readText(part).unwrap(), text);
  final reopened = ProjectFiles.open(path).unwrap();
  Expect.equal(reopened.documents.length, 2);
  Expect.equal(reopened.documents[0].link.id, created.documents[0].link.id);
  Expect.equal(reopened.documents[1].link.id, updated.documents[1].link.id);
  rejects(ProjectFiles.edit(path, updated.source, change), "Duplicate");
}

@:test function assemblyPartReferences():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("Studio.project.hxon");
  final part = ProjectFiles.create(path, "Studio", "Lug", "lug.part.hxon", 'part "Lug" {}').unwrap();
  final id = part.documents[0].link.id;
  final assembly = 'assembly "Frame" { version = 1 linkedPart "One" #10 { document = "$id" } }';
  final added = ProjectFiles.edit(path, part.source, CreateLink("Frame", "frame.hxon", assembly)).unwrap();
  final frame = added.documents[1].link.id;
  final current = ProjectFiles.setRoot(path, added.source, frame).unwrap();
  rejects(ProjectFiles.edit(path, current, RemoveLink(id)), "unknown document");
  Expect.equal(Files.readText(path).unwrap(), current);
  final renamed = ProjectFiles.edit(path, current, RenameLink(id, "Pivot")).unwrap();
  Expect.that(renamed.documents[1].parts.get(id) == 'part "Lug" {}');
  Files.writeText(temp.path.join("lug.part.hxon"), 'part "Edited" {}').unwrap();
  Expect.that(ProjectFiles.reopen(path, renamed.source, frame).unwrap().parts.get(id) == 'part "Edited" {}');
  Files.writeText(temp.path.join("frame.hxon"), assembly.replace(id, frame)).unwrap();
  rejects(ProjectFiles.open(path), "expected a part");
  Files.writeText(temp.path.join("frame.hxon"), assembly.replace(id, "../escape")).unwrap();
  rejects(ProjectFiles.open(path), "unknown document");
}

@:test function linkedVariant():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("Studio.project.hxon");
  final base = temp.path.join("lug.part.hxon");
  final wide = temp.path.join("wide.part.hxon");
  Files.writeText(base, 'part "Lug" { hole "Pin" #a1 { width = 4mm } }').unwrap();
  Files.writeText(wide, 'variant "Wide" { base = "lug.part.hxon" set "a1" { width = 9mm } }').unwrap();
  final created = ProjectFiles.create(path, "Studio", "Wide lug", "wide.part.hxon").unwrap();
  final item = ProjectFiles.open(path).unwrap().documents[0];
  Expect.that(item.link.kind == Part);
  Expect.equal(item.document.byId("a1")?.field("width")?.text() ?? "", "9mm");
  Expect.equal(item.variant?.summary() ?? "", "Lug + Wide");
  Expect.equal([for (layer in item.variant?.layers ?? []) layer.path].join(","), '$base,$wide');
  Files.remove(base).unwrap();
  rejects(ProjectFiles.reopen(path, created.source, item.link.id), "lug.part.hxon");
}

@:test function projectFamilyDependencies():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("Studio.project.hxon");
  final base = temp.path.join("base.part.hxon");
  Files.writeText(base, 'part "Plate" { param "Thickness" #a1 { value = 5mm } }').unwrap();
  final part = ProjectFiles.create(path, "Studio", "Plate", "plate.part.hxon",
    'variant "Thick" { base = "base.part.hxon" set "a1" { value = 9mm } }').unwrap();
  final id = part.documents[0].link.id;
  final assembly =
    'assembly "Frame" {
    version = 1
    recipe "plate" "project:$id" #10 { version = 1 }
    recipe "other" "vendor.part" #11 { version = 1 }
  }';
  final added = ProjectFiles.edit(path, part.source, CreateLink("Frame", "frame.hxon", assembly)).unwrap();
  final frame = added.documents[1].link.id;
  final current = ProjectFiles.setRoot(path, added.source, frame).unwrap();
  final staged = ProjectFiles.reopen(path, current, frame).unwrap();
  Expect.that(staged.parts.get(id)?.contains("9mm") == true);
  Expect.that((staged.partLayers.get(id)?.layers ?? []).exists(layer -> layer.path == base.toString()));
  rejects(ProjectFiles.edit(path, current, RemoveLink(id)), "unknown document");
  Expect.equal(Files.readText(path).unwrap(), current);
  Files.writeText(temp.path.join("frame.hxon"), assembly.replace("project:" + id, "project:" + frame)).unwrap();
  rejects(ProjectFiles.open(path), "expected a part");
}

@:test function legacyFamilyBackwardsCompatibility():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("Studio.project.hxon");
  final part = temp.path.join("plate.part.hxon");
  final text = 'part "Plate" { param "Thickness" #a1 { value = 5mm } param "Width" #b2 { value = 9mm } }';
  Files.writeText(part, text).unwrap();
  final manifestSource = '// Studio designs\nproject "Studio" {\n  version = 1\n  root = #c1\n'
    + '  document "Plate" #c1 {\n    kind = "part"\n    source = "plate.part.hxon"\n    family {\n'
    + '      base = true\n      input "thickness" { param = "a1" }\n      input "width" { param = "b2" }\n'
    + '    }\n  }\n}\n';
  Files.writeText(path, manifestSource).unwrap();
  final opened = ProjectFiles.open(path).unwrap();
  final family = opened.documents[0].link.family;
  if (family == null) throw Exception("Expected a legacy family");
  Expect.that(family.base);
  Expect.equal(family.inputs.get("thickness") ?? "", "a1");
  Expect.equal(family.inputs.get("width") ?? "", "b2");
  final renamed = ProjectFiles.edit(path, opened.source, RenameLink("c1", "Base plate")).unwrap();
  Expect.that(renamed.source.startsWith("// Studio designs"));
  Expect.that(renamed.documents[0].link.family?.base == true);
  Files.writeText(part, 'part "Plate" {}').unwrap();
  Expect.that(ProjectFiles.open(path).isOk());
}

@:test function familyDeclarations():Void {
  function manifest(body:String, ?kind:String = "part"):String {
    final source = kind == "part" ? "a.part.hxon" : "a.hxon";
    return 'project "P" { version = 1 root = #c1 document "A" #c1 { kind = "$kind" source = "$source" $body } '
      + 'document "B" #c2 { kind = "part" source = "b.part.hxon" family {} } }';
  }
  switch ProjectReader.parseHxon(manifest('family { input "t" { param = "a1" } }')).unwrap().content {
    case Documents(root, links):
      final declared = root.family;
      if (declared == null) throw Exception("Expected a family");
      Expect.that(!declared.base && declared.inputs.get("t") == "a1");
      Expect.that(links[1].family?.base == false);
    case Generator(_): throw Exception("Expected documents");
  }
  rejects(ProjectReader.parseHxon(manifest('family {}', "assembly")), "only a part");
  rejects(ProjectReader.parseHxon(manifest('family {} family {}')), "duplicate family");
  rejects(ProjectReader.parseHxon(manifest('family { input "t" { param = "a1" } input "t" { param = "a2" } }')),
    "Duplicate input");
  rejects(ProjectReader.parseHxon(manifest('family { input "t" { param = "a1" } input "u" { param = "a1" } }')),
    "Duplicate binding");
  rejects(ProjectReader.parseHxon(manifest('family { input "1t" { param = "a1" } }')), "Invalid input");
  rejects(ProjectReader.parseHxon(manifest('family { input "t" { param = "xy" } }')), "Invalid parameter ID");
  rejects(ProjectReader.parseHxon(manifest('family { input "t" {} }')), "param");
  rejects(ProjectReader.parseHxon(manifest('family { base = run() }')), "literal");
  rejects(ProjectReader.parseHxon(manifest('input "t" { param = "a1" }')), "Unexpected input");
}

@:test function projectSchemaHasZeroDriftFromStructs():Void {
  final derived = ProjectReader.schema();
  final exported = Schema.exportHxon(derived);
  final checkedIn = Embed.text("../../project.schema.hxon");
  Expect.equal(exported, checkedIn);
  final reparsed = Schema.parse(checkedIn).unwrap();
  Expect.equal(reparsed.root, "project");
  Expect.equal(derived.kinds().join(","), reparsed.kinds().join(","));
  for (kind in derived.kinds()) {
    final a = derived.rule(kind);
    final b = reparsed.rule(kind);
    Expect.that(a != null && b != null, kind);
    if (a == null || b == null) continue;
    Expect.equal(a.labels, b.labels);
    Expect.equal(a.children.join(","), b.children.join(","));
    for (name => field in a.fields) {
      final other = b.fields.get(name);
      Expect.that(other != null, '$kind.$name');
      if (other == null) continue;
      Expect.equal(field.type, other.type);
      Expect.equal(field.required, other.required);
      Expect.equal(field.values?.join(",") ?? "", other.values?.join(",") ?? "");
      Expect.equal(field.description ?? "", other.description ?? "");
    }
  }
}

@:test function projectStructBindAndInheritedDefaults():Void {
  // Direct Hxon.bind<ProjectSchemaInput> decodes both document and generator manifests (including renamed `function`).
  final docBound = Hxon.bind<ProjectSchemaInput>(mixed, ProjectReader.schema(), Context(),
    b -> b.kind == "document" ? 'document.id_${b.id ?? "x"}' : b.kind).unwrap();
  Expect.equal(docBound.value.version, 1);
  Expect.equal(docBound.value.root ?? "", "a1");
  Expect.equal(docBound.value.document.length, 3);
  Expect.equal(docBound.value.document[0].header.id ?? "", "a1");

  final genBound = Hxon.bind<ProjectSchemaInput>(generator, ProjectReader.schema(), Context(),
    b -> b.kind == "project" || b.kind == "uiExtension" ? b.kind : '${b.kind}.${b.labels[0]}').unwrap();
  Expect.equal(genBound.value.version, 1);
  Expect.equal(genBound.value.entrypoint.length, 2);
  Expect.equal(genBound.value.entrypoint[1].method, "hobberY");
  Expect.equal(genBound.value.variant.length, 2);

  // Inherited `defaults family { base = true }` flows through Hxon.bindDocument.
  final withDefaults =
    'project "Defaults" {
  defaults family { base = true }
  version = 1
  root = #c1
  document "Plate" #c1 {
    kind = "part"
    source = "plate.part.hxon"
    family { input "t" { param = "a1" } }
  }
}';
  switch ProjectReader.parseHxon(withDefaults).unwrap().content {
    case Documents(root, _):
      Expect.that(root.family?.base == true);
      Expect.equal(root.family?.inputs?.get("t") ?? "", "a1");
    case Generator(_): throw Exception("Expected documents");
  }

  // Whitespace-only entries in dynamicParts are rejected.
  rejects(ProjectReader.parse("robot.project.hxon",
    generator.replace("version = 1", 'version = 1\ndynamicParts = ["  "]')), "Invalid string in dynamicParts");
}

@:test function openDocumentKindsAndDeclarativeVariants():Void {
  final source =
    'project "Desktop CNC Router" {
  version = 1
  root = #a1
  defaultVariant = "mount-plate"

  document "CNC Router" #a1 { kind = "assembly" source = "cnc-router.assembly.hxon" }
  document "Mount Plate" #p1 { kind = "part" source = "parts/mount-plate.part.hxon" }
  document "Mount Plate Job" #j1 { kind = "machining-job" source = "jobs/mount-plate.job.hxon" }
  document "Shop Site" #s1 { kind = "site" source = "site/shop.site.hxon" }
  document "Safety Policy" #pol1 { kind = "policy" source = "policies/safety.policy.hxon" }

  variant "mount-plate" {
    label = "NEMA 23 Mount Plate"
    root = #a1
    documents = [#j1, #pol1]
    summary = "Router configured with mount plate machining job and safety policy."
  }

  variant "site-study" {
    label = "Shop Floor Study"
    kind = "study"
    documents = [#s1]
    summary = "Inherits project root with shop floor site overlay."
  }
}';
  final model = ProjectReader.parse("materia.project.hxon", source).unwrap();
  Expect.equal(model.defaultVariant ?? "", "mount-plate");
  Expect.equal(model.variants.length, 2);
  switch model.content {
    case Documents(root, links):
      Expect.equal(root.id, "a1");
      Expect.equal(root.kindName, "assembly");
      Expect.equal(links.length, 5);
      Expect.that(links[2].kind == null && links[2].kindName == "machining-job");
      Expect.that(links[3].kind == null && links[3].kindName == "site");
      Expect.that(links[4].kind == null && links[4].kindName == "policy");
    case Generator(_): throw Exception("Expected documents");
  }

  // Default variant resolution
  final defResolved = model.resolveVariant().unwrap();
  Expect.equal(defResolved.variant?.id ?? "", "mount-plate");
  Expect.equal(defResolved.root.id, "a1");
  Expect.equal(defResolved.attachments.length, 2);
  Expect.equal(defResolved.attachments[0].id, "j1");
  Expect.equal(defResolved.attachments[1].id, "pol1");

  // Explicit variant inheriting project root
  final studyResolved = model.resolveVariant("site-study").unwrap();
  Expect.equal(studyResolved.variant?.kind ?? "", "study");
  Expect.equal(studyResolved.root.id, "a1");
  Expect.equal(studyResolved.attachments.length, 1);
  Expect.equal(studyResolved.attachments[0].kindName, "site");

  // Unknown variant rejected cleanly
  rejects(model.resolveVariant("missing"), "Unknown variant");

  // Reject dangling #doc refs, duplicate refs, unknown defaultVariant, and legacy entrypoint on document project
  rejects(ProjectReader.parseHxon(source.replace("documents = [#j1, #pol1]", "documents = [#missing]")),
    "No block has the ID #missing");
  rejects(ProjectReader.parseHxon(source.replace("root = #a1\n    documents", "root = #missing\n    documents")),
    "No block has the ID #missing");
  rejects(ProjectReader.parseHxon(source.replace("documents = [#j1, #pol1]", "documents = [#j1, #j1]")),
    "duplicate document #j1");
  rejects(ProjectReader.parseHxon(source.replace('defaultVariant = "mount-plate"', 'defaultVariant = "unknown"')),
    "Unknown defaultVariant");
  rejects(ProjectReader.parseHxon(source.replace('root = #a1\n    documents', 'entrypoint = "build"\n    documents')),
    "entrypoint is only valid in a generator project");
  rejects(ProjectReader.parseHxon(generator.replace('entrypoint = "standard"', 'documents = ["a1"]')),
    "no block has the ID #a1");

  // Staging open document kinds via ProjectFiles.open works cleanly
  scoped var temp = TempDir.create().unwrap();
  final projPath = temp.path.join("materia.project.hxon");
  Files.writeText(projPath,
    'project "Open" {\n  version = 1\n  root = #a1\n  document "Asm" #a1 { kind = "assembly" source = "a.assembly.hxon" }\n  document "Job" #j1 { kind = "machining-job" source = "job.job.hxon" }\n  variant "v1" { label = "V1" root = #a1 documents = [#j1] summary = "Test" }\n}\n')
    .unwrap();
  Files.writeText(temp.path.join("a.assembly.hxon"), 'assembly "Asm" {}').unwrap();
  Files.writeText(temp.path.join("job.job.hxon"), 'machiningJob "Job" { version = 1 }').unwrap();
  final opened = ProjectFiles.open(projPath).unwrap();
  Expect.equal(opened.documents.length, 2);
  final j1 = opened.byId("j1");
  Expect.that(j1 != null);
  if (j1 != null) {
    Expect.equal(j1.link.kindName, "machining-job");
    Expect.equal(j1.document.roots[0].kind, "machiningJob");
  }
}

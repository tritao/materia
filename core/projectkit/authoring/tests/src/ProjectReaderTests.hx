import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectModel;
import projectkit.authoring.ProjectModel.ProjectGenerator;
import projectkit.authoring.ProjectReader;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;

final mixed = Embed.text("../../../../../examples.project.hxd");
final generator = Embed.text("../../../../../manufacturing/machinekit/examples/linear-module/materia.project.hxd");

function build(project:ProjectModel):ProjectGenerator {
  return switch project.content {
    case Generator(data): data;
    case Documents(_, _): throw new Exception("Expected a generator");
  };
}

function rejects<T>(result:Result<T, String>, fragment:String):Void {
  switch result {
    case Ok(_): throw new Exception("Expected rejection: " + fragment);
    case Err(message):
      if (!message.contains(fragment)) throw new Exception('Expected "$fragment" in "$message"');
  }
}

@:test function mixedProject():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("materia.project.hxd");
  Files.writeText(path, mixed).unwrap();
  for (dir in ["aec/archkit/examples", "manufacturing/machinekit/tests/authoring", "core/cadkit/examples"])
    Files.createDirectory(temp.path.join(dir)).unwrap();
  Files.writeText(temp.path.join("aec/archkit/examples/house.hxd"),
    Embed.text("../../../../../aec/archkit/examples/house.hxd")).unwrap();
  Files.writeText(temp.path.join("manufacturing/machinekit/tests/authoring/motor-mount.hxd"),
    Embed.text("../../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxd")).unwrap();
  rejects(ProjectFiles.open(path), "#c1");
  final part = temp.path.join("core/cadkit/examples/lug.part.hxd");
  Files.writeText(part, 'assembly "Wrong" {}').unwrap();
  rejects(ProjectFiles.open(path), "expected one part");
  Files.writeText(part, "part {").unwrap();
  rejects(ProjectFiles.open(path), "lug.part.hxd");
  Files.writeText(part, Embed.text("../../../../cadkit/examples/lug.part.hxd")).unwrap();
  rejects(ProjectFiles.setRoot(path, mixed, "missing"), "Unknown project document");
  final updated = ProjectFiles.setRoot(path, mixed, "c1").unwrap();
  Expect.equal(updated, mixed.replace('root = "a1"', 'root = "c1"'));
  rejects(ProjectFiles.setRoot(path, mixed, "b1"), "manifest changed");
  Expect.equal(ProjectFiles.open(path).unwrap().source, updated);
  Expect.equal(ProjectFiles.setRoot(path, updated, "a1").unwrap(), mixed);
  rejects(ProjectFiles.edit(path, mixed, RemoveLink("a1")), "startup");
  rejects(ProjectFiles.edit(path, mixed, AddLink("Escape", "../escape.hxd")), "relative");
  rejects(ProjectFiles.edit(path, mixed, RenameLink("b1", "  ")), "Empty label");
  rejects(ProjectFiles.edit(path, mixed, AddLink("Duplicate", "core/cadkit/examples/lug.part.hxd")), "Duplicate");
  final renamed = ProjectFiles.edit(path, mixed, RenameLink("c1", 'Lug "A"')).unwrap();
  Expect.that(renamed.byId("c1")?.link?.label == 'Lug "A"');
  final removed = ProjectFiles.edit(path, renamed.source, RemoveLink("c1")).unwrap();
  Expect.that(removed.byId("c1") == null && removed.source.startsWith("// The root"));
  final added = ProjectFiles.edit(path, removed.source,
    AddLink("Pivot lug", "core/cadkit/examples/lug.part.hxd")).unwrap();
  Expect.equal(added.documents.length, 3);
  Expect.that(added.documents[2].link.id != "c1" && added.documents[2].link.kind.match(Part));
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
  rejects(ProjectFiles.setRoot(path, mixed, "c1"), "lug.part.hxd");
  Expect.equal(ProjectFiles.reopen(path, mixed, "b1").unwrap().link.id, "b1");
  rejects(ProjectFiles.reopen(path, mixed, "c1"), "lug.part.hxd");
  rejects(ProjectFiles.reopen(path, mixed, "unknown"), "Unknown project document");
  Files.writeText(path, mixed + " ").unwrap();
  rejects(ProjectFiles.reopen(path, mixed, "b1"), "manifest changed");
}

@:test function identitySurvivesRenameAndRelocation():Void {
  final model = ProjectReader.parseHxd(mixed.replace("Riverside", "Annex").replace("aec/archkit/examples/house.hxd",
    "rooms/annex.hxd")).unwrap();
  switch model.content {
    case Documents(root, links):
      Expect.equal(root.id, "a1");
      Expect.equal(root.label, "Annex");
      Expect.equal(root.source, "rooms/annex.hxd");
      Expect.equal(links.length, 3);
    case Generator(_): throw new Exception("Expected documents");
  }
}

@:test function invalidDocuments():Void {
  for (path in [
    "../other.hxd",
    "/other.hxd",
    "a/../file.hxd",
    "C:/other.hxd",
    "a//file.hxd",
    "./other.hxd",
    "a/./file.hxd"
  ])
    rejects(ProjectReader.parseHxd(mixed.replace("aec/archkit/examples/house.hxd", path)), "project-relative");
  rejects(ProjectReader.parseHxd(mixed.replace('root = "a1"', 'root = "00"')), "Unknown root");
  rejects(ProjectReader.parseHxd(mixed.replace("#a1", "")), "Missing document");
  rejects(ProjectReader.parseHxd(mixed.replace("#b1", "#a1")), "Duplicate");
  rejects(ProjectReader.parseHxd(mixed.replace("aec/archkit/examples/house.hxd",
    "manufacturing/machinekit/tests/authoring/motor-mount.hxd")), "Duplicate source");
  rejects(ProjectReader.parseHxd(mixed.replace("lug.part.hxd", "lug.hxd")), "invalid part");
  rejects(ProjectReader.parseHxd(mixed.replace('"part"', '"unsupported"')), "unknown kind");
  rejects(ProjectReader.parseHxd(mixed.replace("version = 1", "version = 2")), "version");
  rejects(ProjectReader.parseHxd(mixed.replace("version = 1", "version = run()")), "literal");
  rejects(ProjectReader.parseHxd(mixed.replace("version = 1", 'version = 1 manifest = "other"')), "manifest");
  rejects(ProjectReader.parse("file.hxd", mixed), ".project.hxd");
}

@:test function requiresHxd():Void {
  Expect.that(ProjectReader.parse("file.project.hxd", 'format = "materia.project"').isErr());
  rejects(ProjectReader.parse("file.project.toml", generator), ".project.hxd");
}

@:test function generatorMetadataOnly():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("materia.project.hxd");
  final recipe = Embed.text("../../../../../manufacturing/machinekit/examples/materia.project.hxd");
  Files.writeText(path, recipe).unwrap();
  rejects(ProjectFiles.setRoot(path, recipe, "a1"), "Expected a document project");
  final opened = ProjectFiles.open(path).unwrap();
  final entry = build(opened.model).entrypoints[0];
  Expect.that(entry.documentInput && entry.reconcilesSavedRecipe && opened.documents.length == 0);
  final ui = build(ProjectReader.parse("work.project.hxd",
    Embed.text("../../../../../manufacturing/machinekit/examples/picking-station/materia.project.hxd")).unwrap());
  Expect.that(ui.uiExtension?.command == "ui-extension");
  rejects(ProjectReader.parse(path.toString(), recipe.replace("documentInput = true", "documentInput = false")),
    "requires documentInput");
  rejects(ProjectReader.parse(path.toString(), recipe.replace("cache = true", "cache = 1")), "cache");
  rejects(ProjectReader.parse(path.toString(),
    generator.replace('defaultVariant = "standard"', 'defaultVariant = "unknown"')), "defaultVariant");
}

@:test function generatorOptions():Void {
  final frame = Embed.text("../../../../../manufacturing/machinekit/examples/extrusion-frame/materia.project.hxd");
  final entry = build(ProjectReader.parse("frame.project.hxd", frame).unwrap()).entrypoints[0];
  Expect.that(entry.cache);
  final project = ProjectReader.parseGenerator(generator).unwrap();
  Expect.equal(project.variants[0].kind, "configuration");
  final extra = generator.replace("version = 1", 'version = 1\ndynamicParts = ["base"]\nrobotMotions = "motion.json"');
  final animated = build(ProjectReader.parse("robot.project.hxd", extra).unwrap());
  Expect.equal(animated.dynamicParts[0], "base");
  Expect.that(animated.robotMotions == "motion.json");
  rejects(ProjectReader.parse("bad.project.hxd", generator.replace("version = 1", 'version = 1\nroot = "a1"')),
    "manifest");
}

@:test function rootSelectionAndGeneratorSeparation():Void {
  rejects(ProjectReader.parseHxd(mixed.replace('root = "a1"', '')), "Missing root");
  rejects(ProjectReader.parseHxd(mixed.replace('root = "a1"', 'root = "a1" entrypoint "build" {}')), "entrypoint");
  rejects(ProjectReader.parseHxd(mixed.replace('root = "a1"', 'root = "a1" defaultEntrypoint = "preview"')),
    "defaultEntrypoint");
  final rootChanged = ProjectReader.parseHxd(mixed.replace('root = "a1"', 'root = "c1"')).unwrap();
  switch rootChanged.content {
    case Documents(root, _): Expect.equal(root.id, "c1");
    case Generator(_): throw new Exception("Expected documents");
  }
}

@:test function createProject():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("New.project.hxd");
  final part = temp.path.join("lug.part.hxd");
  Files.writeText(part, 'part "Lug" {}').unwrap();
  rejects(ProjectFiles.create(path, "New", "Outside", "../lug.part.hxd"), "relative");
  rejects(ProjectFiles.create(path, "New", "Missing", "missing.hxd"), "missing.hxd");
  final created = ProjectFiles.create(path, 'Studio "A"', "Pivot", "lug.part.hxd").unwrap();
  final opened = ProjectFiles.open(path).unwrap();
  Expect.equal(opened.model.name, 'Studio "A"');
  Expect.equal(opened.documents.length, 1);
  Expect.that(opened.documents[0].link.kind.match(Part));
  Expect.equal(opened.documents[0].link.id, created.documents[0].link.id);
  Expect.that(ProjectFiles.create(path, "Other", "Part", "lug.part.hxd").isErr());
  Expect.equal(Files.readText(path).unwrap(), created.source);
  Expect.equal(Files.readText(part).unwrap(), 'part "Lug" {}');
}

@:test function templateProject():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("Studio.project.hxd");
  final source = "Studio.part.hxd";
  final part = temp.path.join(source);
  final template = 'part "Plate" {}';
  rejects(ProjectFiles.create(path, "Studio", "Plate", "../escape.hxd", template), "relative");
  rejects(ProjectFiles.create(path, "Studio", "Plate", source, "Building {}"), "invalid building");
  Expect.that(Files.metadata(path).isErr() && Files.metadata(part).isErr());
  Files.writeText(path, "existing manifest").unwrap();
  Expect.that(ProjectFiles.create(path, "Studio", "Plate", source, template).isErr());
  Expect.equal(Files.readText(path).unwrap(), "existing manifest");
  Expect.that(Files.metadata(part).isErr());
  Files.remove(path).unwrap();
  final created = ProjectFiles.create(path, "Studio", "Plate", source, template).unwrap();
  Expect.equal(ProjectFiles.open(path).unwrap().source, created.source);
  final other = temp.path.join("Other.project.hxd");
  Expect.that(ProjectFiles.create(other, "Other", "Part", source, 'part "Different" {}').isErr());
  Expect.equal(Files.readText(part).unwrap(), template);
  Expect.that(Files.metadata(other).isErr());
}

@:test function createLinkedDesign():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("Studio.project.hxd");
  final created = ProjectFiles.create(path, "Studio", "Plan", "plan.hxd", "Building {}").unwrap();
  final original = "// Studio designs\n" + created.source;
  Files.writeText(path, original).unwrap();
  final source = "lug.part.hxd";
  final part = temp.path.join(source);
  final text = 'part "Lug" {}';
  final change = projectkit.authoring.ProjectEdit.CreateLink("Lug", source, text);
  rejects(ProjectFiles.edit(path, created.source, change), "manifest changed");
  rejects(ProjectFiles.edit(path, original, CreateLink("Escape", "../lug.part.hxd", text)), "relative");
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
  final path = temp.path.join("Studio.project.hxd");
  final part = ProjectFiles.create(path, "Studio", "Lug", "lug.part.hxd", 'part "Lug" {}').unwrap();
  final id = part.documents[0].link.id;
  final assembly = 'assembly "Frame" { version = 1 linkedPart "One" #10 { document = "$id" } }';
  final added = ProjectFiles.edit(path, part.source, CreateLink("Frame", "frame.hxd", assembly)).unwrap();
  final frame = added.documents[1].link.id;
  final current = ProjectFiles.setRoot(path, added.source, frame).unwrap();
  rejects(ProjectFiles.edit(path, current, RemoveLink(id)), "unknown document");
  Expect.equal(Files.readText(path).unwrap(), current);
  final renamed = ProjectFiles.edit(path, current, RenameLink(id, "Pivot")).unwrap();
  Expect.that(renamed.documents[1].parts.get(id) == 'part "Lug" {}');
  Files.writeText(temp.path.join("lug.part.hxd"), 'part "Edited" {}').unwrap();
  Expect.that(ProjectFiles.reopen(path, renamed.source, frame).unwrap().parts.get(id) == 'part "Edited" {}');
  Files.writeText(temp.path.join("frame.hxd"), assembly.replace(id, frame)).unwrap();
  rejects(ProjectFiles.open(path), "expected a part");
  Files.writeText(temp.path.join("frame.hxd"), assembly.replace(id, "../escape")).unwrap();
  rejects(ProjectFiles.open(path), "unknown document");
}

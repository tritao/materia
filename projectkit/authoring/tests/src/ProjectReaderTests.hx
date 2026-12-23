import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectModel;
import projectkit.authoring.ProjectModel.ProjectGenerator;
import projectkit.authoring.ProjectReader;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;

final mixed = Embed.text("../../../../examples.project.hxd");
final generator = Embed.text("../linear-module.project.hxd");
final legacy = Embed.text("../../../../machinekit/examples/linear-module/materia.project.toml");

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
  for (dir in ["archkit/examples", "machinekit/tests/authoring", "cadkit/examples"])
    Files.createDirectory(temp.path.join(dir)).unwrap();
  Files.writeText(temp.path.join("archkit/examples/house.hxd"),
    Embed.text("../../../../archkit/examples/house.hxd")).unwrap();
  Files.writeText(temp.path.join("machinekit/tests/authoring/motor-mount.hxd"),
    Embed.text("../../../../machinekit/tests/authoring/motor-mount.hxd")).unwrap();
  rejects(ProjectFiles.open(path), "#c1");
  final part = temp.path.join("cadkit/examples/lug.part.hxd");
  Files.writeText(part, 'assembly "Wrong" {}').unwrap();
  rejects(ProjectFiles.open(path), "expected one part");
  Files.writeText(part, "part {").unwrap();
  rejects(ProjectFiles.open(path), "lug.part.hxd");
  Files.writeText(part, Embed.text("../../../../cadkit/examples/lug.part.hxd")).unwrap();
  final opened = ProjectFiles.open(path).unwrap();
  Expect.equal(opened.source, mixed);
  Expect.equal(opened.documents.length, 3);
  Expect.equal(opened.documents[0].document.roots[0].kind, "Building");
  Expect.equal(opened.documents[1].document.roots[0].kind, "assembly");
  Expect.equal(opened.documents[2].document.roots[0].kind, "part");
  Expect.that(opened.byId("c1") == opened.documents[2]);
  Expect.that(opened.byId("missing") == null);
}

@:test function identitySurvivesRenameAndRelocation():Void {
  final model = ProjectReader.parseHxd(mixed.replace("Riverside", "Annex").replace("archkit/examples/house.hxd",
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
    rejects(ProjectReader.parseHxd(mixed.replace("archkit/examples/house.hxd", path)), "project-relative");
  rejects(ProjectReader.parseHxd(mixed.replace('root = "a1"', 'root = "00"')), "Unknown root");
  rejects(ProjectReader.parseHxd(mixed.replace("#a1", "")), "Missing document");
  rejects(ProjectReader.parseHxd(mixed.replace("#b1", "#a1")), "Duplicate");
  rejects(ProjectReader.parseHxd(mixed.replace("archkit/examples/house.hxd",
    "machinekit/tests/authoring/motor-mount.hxd")), "Duplicate source");
  rejects(ProjectReader.parseHxd(mixed.replace("lug.part.hxd", "lug.hxd")), "invalid part");
  rejects(ProjectReader.parseHxd(mixed.replace('"part"', '"unsupported"')), "unknown kind");
  rejects(ProjectReader.parseHxd(mixed.replace("version = 1", "version = 2")), "version");
  rejects(ProjectReader.parseHxd(mixed.replace("version = 1", "version = run()")), "literal");
  rejects(ProjectReader.parseHxd(mixed.replace("version = 1", 'version = 1 manifest = "other"')), "manifest");
  rejects(ProjectReader.parse("file.hxd", mixed), ".project.hxd");
}

@:test function equivalentGenerators():Void {
  final a = build(ProjectReader.parse("linear.project.hxd", generator).unwrap());
  final b = build(ProjectReader.parse("linear.project.toml", legacy).unwrap());
  Expect.equal(a.manifest, b.manifest);
  Expect.equal(a.defaultVariant, b.defaultVariant);
  Expect.equal(a.defaultEntrypoint, b.defaultEntrypoint);
  Expect.equal(a.entrypoints.length, 2);
  Expect.equal(a.entrypoints[1].method, b.entrypoints[1].method);
  Expect.equal(a.variants[1].entrypoint, b.variants[1].entrypoint);
  Expect.that(a.entrypoints[0].cacheInputs != null && b.entrypoints[0].cacheInputs != null);
}

@:test function generatorMetadataOnly():Void {
  scoped var temp = TempDir.create().unwrap();
  final path = temp.path.join("materia.project.toml");
  final recipe = Embed.text("../../../../machinekit/examples/materia.project.toml");
  Files.writeText(path, recipe).unwrap();
  final opened = ProjectFiles.open(path).unwrap();
  final entry = build(opened.model).entrypoints[0];
  Expect.that(entry.documentInput && entry.reconcilesSavedRecipe && opened.documents.length == 0);
  final ui = build(ProjectReader.parse("work.project.toml",
    Embed.text("../../../../machinekit/examples/picking-station/materia.project.toml")).unwrap());
  Expect.that(ui.uiExtension?.command == "ui-extension");
  rejects(ProjectReader.parse(path.toString(), recipe.replace("documentInput = true", "documentInput = false")),
    "requires documentInput");
  rejects(ProjectReader.parse(path.toString(), recipe.replace("cache = {}", "cache = false")), "cache table");
  rejects(ProjectReader.parse(path.toString(),
    legacy.replace('defaultVariant = "standard"', 'defaultVariant = "unknown"')), "defaultVariant");
}

@:test function compatibilityFields():Void {
  final frame = Embed.text("../../../../machinekit/examples/extrusion-frame/materia.project.toml");
  final entry = build(ProjectReader.parse("frame.project.toml", frame).unwrap()).entrypoints[0];
  final inputs = entry.cacheInputs ?? throw new Exception("Missing cache inputs");
  Expect.equal(inputs.length, 2);
  Expect.equal(inputs[0], "ExtrusionFrame.hx");
  final variants = legacy.replace('kind = "configuration"', 'kind = "demo"');
  final project = build(ProjectReader.parse("variants.project.toml", variants).unwrap());
  Expect.equal(project.variants[0].kind, "configuration");
  final extra = legacy.replace("version = 1", 'version = 1\ndynamicParts = ["base"]\nrobotMotions = "motion.json"');
  final animated = build(ProjectReader.parse("robot.project.toml", extra).unwrap());
  Expect.equal(animated.dynamicParts[0], "base");
  Expect.that(animated.robotMotions == "motion.json");
  rejects(ProjectReader.parse("bad.project.toml", legacy.replace("version = 1", 'version = 1\nroot = "a1"')),
    ".project.hxd");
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

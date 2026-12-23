import projectkit.authoring.ProjectManifest;
import std.test.Expect;
import std.toml.Toml;

final fixture = Embed.text("../linear-module.project.hxd");

@:test function matchesLinearModule():Void {
  final expected =
    Toml.parse(Embed.text("../../../../../manufacturing/machinekit/examples/linear-module/materia.project.toml"))
    .unwrap();
  final manifest = ProjectManifest.parse(fixture).unwrap();
  Expect.equal(manifest.document.source, fixture);
  Expect.equal(Toml.stringify(manifest.toTable()), Toml.stringify(expected));
}

@:test function invalidLinks():Void {
  for (source in [
    fixture.replace('defaultVariant = "standard"', 'defaultVariant = "missing"'),
    fixture.replace('defaultEntrypoint = "standard"', 'defaultEntrypoint = "missing"'),
    fixture.replace('entrypoint = "hobber-y"', 'entrypoint = "missing"'),
    fixture.replace('variant "hobber-y"', 'variant "standard"'),
    fixture.replace('entrypoint "hobber-y"', 'entrypoint "standard"'),
    fixture.replace("version = 1", "version = 2"),
    fixture.replace('cache = true', 'cache = dangerous()'),
    fixture.replace('cache = true', 'extra = true'),
    fixture.replace('project "Screw linear module v2"', 'project')
  ]) Expect.that(ProjectManifest.parse(source).isErr());
}

@:test function noImplicitCacheOrVariants():Void {
  final source =
    'project "Fixture" {
    version = 1
    manifest = "haxeon.toml"
    defaultEntrypoint = "preview"
    entrypoint "preview" { module = "parts.Preview" function = "build" }
  }';
  final record = ProjectManifest.parse(source).unwrap().toTable();
  Expect.that(!record.has("variants") && !record.has("defaultVariant"));
  Expect.that(record.table("entrypoints")?.table("preview")?.has("cache") == false);
  Expect.that(ProjectManifest.parse(source.replace("parts.Preview", "parts..Preview")).isErr());
  Expect.that(ProjectManifest.parse(source.replace('"build"', '"build()"')).isErr());
}

@:test function sourceEditPreservesLinksAndComments():Void {
  final source = '// Workshop study\n' + fixture;
  final original = ProjectManifest.parse(source).unwrap();
  final variant = original.document.roots[0].children.find(b -> b.kind == "variant" && b.labels[0] == "hobber-y")
    ?? throw new Exception("Missing fixture variant");
  final label = variant.field("label") ?? throw new Exception("Missing fixture label");
  final next = original.document.edit([{field: label, text: '"Extended"'}]).unwrap();
  final updated = ProjectManifest.parse(next.source).unwrap();
  Expect.equal(updated.document.source, source.replace('"Hobber Y v2 (30 mm)"', '"Extended"'));
  final variants = updated.toTable().array("variants") ?? throw new Exception("Missing variants");
  Expect.that(switch variants[1] {
    case Table(t): t.string("entrypoint") == "hobber-y";
    default: false;
  });
  Expect.equal(original.document.source, source);
}

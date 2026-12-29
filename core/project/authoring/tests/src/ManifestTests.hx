import materia.project.authoring.ProjectReader;
import std.document.Document;
import std.test.Expect;

final fixture = Embed.text("../../../../../manufacturing/machinekit/examples/linear-module/materia.project.hxon");

@:test function matchesLinearModule():Void {
  final manifest = ProjectReader.parseGenerator(fixture).unwrap();
  Expect.equal(manifest.entrypoints.length, 2);
  Expect.equal(manifest.entrypoints[1].method, "hobberY");
  Expect.equal(manifest.defaultEntrypoint, "standard");
  Expect.that(manifest.defaultVariant == "standard" && manifest.entrypoints[0].cache);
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
  ]) {
    Expect.that(ProjectReader.parseGenerator(source).isErr());
  }
}

@:test function noImplicitCacheOrVariants():Void {
  final source =
    'project "Fixture" {
    version = 1
    manifest = "haxeon.toml"
    defaultEntrypoint = "preview"
    entrypoint "preview" { module = "parts.Preview" function = "build" }
  }';
  final record = ProjectReader.parseGenerator(source).unwrap();
  Expect.that(record.variants.length == 0 && record.defaultVariant == null);
  Expect.that(!record.entrypoints[0].cache);
  Expect.that(ProjectReader.parseGenerator(source.replace("parts.Preview", "parts..Preview")).isErr());
  Expect.that(ProjectReader.parseGenerator(source.replace('"build"', '"build()"')).isErr());
}

@:test function sourceEditPreservesLinksAndComments():Void {
  final source = '// Workshop study\n' + fixture;
  final original = Document.parse(source).unwrap();
  final variant = original.roots[0].children.find(b -> b.kind == "variant" && b.labels[0] == "hobber-y")
    ?? throw Exception("Missing fixture variant");
  final label = variant.field("label") ?? throw Exception("Missing fixture label");
  final next = original.edit([{field: label, text: '"Extended"'}]).unwrap();
  final updated = ProjectReader.parseGenerator(next.source).unwrap();
  Expect.equal(next.source, source.replace('"Hobber Y v2 (30 mm)"', '"Extended"'));
  Expect.equal(updated.variants[1].entrypoint ?? "", "hobber-y");
  Expect.equal(original.source, source);
}

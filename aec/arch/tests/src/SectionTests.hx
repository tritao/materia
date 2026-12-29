import materia.arch.NamedSection;
import materia.arch.Plan;
import std.test.Expect;

function sectionModel():Plan return Plan.load(Embed.text("../../examples/framing.hxon")).unwrap();

@:test function sectionLifecycle():Void {
  final base = sectionModel();
  final saved = NamedSection.save(base, null, "East", false, -250).unwrap();
  final id = NamedSection.list(saved)[2].id;
  final next = NamedSection.save(saved, id, 'West "side"', true, 1200).unwrap();
  final reopened = Plan.load(next.binding.document.source).unwrap();
  final item = NamedSection.find(reopened, id);
  Expect.that(item != null && item.name == 'West "side"' && item.alongX && item.offset == 1200);
  Expect.that(NamedSection.save(next, id, "South row", true, 1200).isErr());
  Expect.that(NamedSection.save(next, null, " ", true, 1200).isErr());
  Expect.that(NamedSection.remove(next, "c1").isErr());
  Expect.equal(NamedSection.list(NamedSection.remove(next, id).unwrap()).length, 2);
  Expect.equal(NamedSection.list(base).length, 2);
}

@:test function sectionFormulas():Void {
  final base = sectionModel();
  final renamed = NamedSection.save(base, "d2", "Middle", false, 5000).unwrap();
  Expect.that(renamed.binding.document.source.contains("offset = column.id_c2.x"));
  Expect.that(NamedSection.save(renamed, "d2", "Other", false, 2000).isErr());
  final moved = renamed.setLength("c2", "x", 5500).unwrap();
  Expect.equal(NamedSection.list(moved)[1].offset, 5500);
  final source = base.binding.document.source;
  Expect.that(Plan.load(source.replace('plane = "xz"', 'plane = "xy"')).isErr());
  Expect.that(Plan.load(source.replace('offset = column.id_c1.y', 'offset = 0.1mm')).isErr());
  Expect.that(Plan.load(source.replace('section "Centre"', 'section "South row"')).isErr());
}

@:test function sectionMarkers():Void {
  final model = sectionModel();
  final updated = NamedSection.save(model, "d1", "A & B", true, 500).unwrap();
  final svg = materia.arch.Preview.svg(updated);
  Expect.equal(svg.split('id="section-').length - 1, 4);
  Expect.that(svg.contains("A &amp; B"));
  final moved = materia.arch.RoomResize.move(updated, "a0", East, 11000).unwrap();
  Expect.equal(NamedSection.list(moved).length, 2);
  Expect.equal(materia.arch.Preview.svg(moved),
    materia.arch.Preview.svg(Plan.load(moved.binding.document.source).unwrap()));
}

import materia.arch.Authoring;
import materia.arch.OpeningArray;
import materia.arch.OpeningSpec;
import materia.arch.Plan;
import std.test.Expect;

@:test function balancedOpeningGaps():Void {
  Expect.equal(OpeningArray.layout(6000, [1500, 1500, 1500]).unwrap().join(","), "375,2250,4125");
  Expect.equal(OpeningArray.layout(6001, [1200, 900, 1200]).unwrap().join(","), "675,2551,4126");
  Expect.that(OpeningArray.layout(2000, [1200, 1200]).isErr());
  Expect.that(OpeningArray.layout(2000, [900]).isErr());
}

@:test function typedOpeningArray():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final wall = base.levels[0].walls.find(w -> w.owner == "a2" && w.face == "north");
  if (wall == null) throw Exception("Missing north wall");
  final window = OpeningSpec.resolve(base, false, "e5").unwrap();
  Expect.that(Authoring.openingArray(base, "c3", window, 3).isErr());
  Expect.that(Authoring.openingArray(base, wall.id, window, 5).isErr());
  final plan = Authoring.openingArray(base, wall.id, window, 3).unwrap();
  final opened = Plan.load(plan.binding.document.source).unwrap();
  final ids = opened.binding.value.level[0].openingArray[0].members;
  Expect.equal(ids.length, 3);
  for (id in ids) {
    final block = opened.binding.document.byId(id) ?? throw Exception("Missing member");
    Expect.equal(materia.arch.OpeningTypes.typeId(block), "e5");
    Expect.that(block.field("width") == null);
  }
  final wider = opened.setLength("a2", "width", 7000).unwrap();
  final resized = wider.setLength("e5", "width", 1400).unwrap();
  final host = resized.levels[0].walls.find(w -> w.openings.exists(o -> o.id == ids[0]));
  if (host == null) throw Exception("Lost array");
  Expect.equal([for (cut in host.openings) cut.along].join(","), "700,2800,4900");
  Expect.that(resized.setLength(ids[0], "along", 710).isErr());
  Expect.that(Authoring.remove(resized, ids[0]).isErr());
  Expect.that(Plan.load(resized.binding.document.source.replace("along = 700mm", "along = 710mm")).isErr());
  final mixed = materia.arch.OpeningTypes.overrideDimension(resized, ids[1], "width", 1000).unwrap();
  final mixedHost = mixed.levels[0].walls.find(w -> w.id == host.id) ?? throw Exception("Lost array host");
  Expect.equal([for (cut in mixedHost.openings) cut.along].join(","), "800,3000,4800");
  Expect.that(materia.arch.DimensionLock.pin(resized, 0, ids[0], "offset", true).isErr());
  Expect.that(resized.setLength("a2", "width", 4100).isErr());
  final free = OpeningArray.release(resized, ids[1]).unwrap();
  Expect.that(free.setLength(ids[0], "along", 710).isOk());
  Expect.that(OpeningArray.find(free, ids[2]) == null);
}

@:test function independentDoorArray():Void {
  final base = Authoring.wall(Authoring.template("Empty").unwrap(), "10", {x: 0, y: 0, ex: 0, ey: 6000}, "e0").unwrap();
  final plan = Authoring.openingArray(base, base.levels[0].walls[0].id, OpeningSpec.individual(true), 3).unwrap();
  final wall = plan.levels[0].walls[0];
  Expect.equal(wall.openings.length, 3);
  final copy = Authoring.storey(plan, "10", true).unwrap();
  final ids = copy.binding.value.level[1].openingArray[0].members;
  Expect.that(!ids.contains(wall.openings[0].id));
  final moved = materia.arch.WallEdit.resize(plan, wall.id, false, 1000).unwrap();
  Expect.equal(moved.levels[0].walls[0].openings[0].along, 575);
  Expect.that(materia.arch.WallEdit.resize(plan, wall.id, true, 2400).isErr());
}

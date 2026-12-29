import materia.arch.Authoring;
import materia.arch.OpeningAlignment;
import materia.arch.Plan;
import std.test.Expect;

function alignedOpeningOffset(plan:Plan, id:String):Int {
  for (level in plan.levels) {
    for (wall in level.walls) {
      for (cut in wall.openings) {
        if (cut.id == id) return cut.along;
      }
    }
  }
  throw Exception("Missing opening " + id);
}

@:test function alignedOpeningCoordinates():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final linked = OpeningAlignment.link(base, "d6", "d4").unwrap();
  Expect.equal(alignedOpeningOffset(linked, "d6"), 5750);
  Expect.equal(alignedOpeningOffset(base, "d6"), 6000);
  final reopened = Plan.load(linked.binding.document.source).unwrap();
  final moved = reopened.setLength("d4", "along", 1300).unwrap();
  Expect.equal(alignedOpeningOffset(moved, "d6"), 6050);
  final resized = moved.setLength("d4", "width", 2800).unwrap();
  Expect.equal(alignedOpeningOffset(resized, "d6"), 5950);
  final start = OpeningAlignment.link(resized, "d6", "d4", "start").unwrap();
  Expect.equal(alignedOpeningOffset(start, "d6"), 5300);
  final end = OpeningAlignment.link(start, "d6", "d4", "end").unwrap();
  Expect.equal(alignedOpeningOffset(end, "d6"), 6600);
  Expect.that(end.setLength("d6", "along", 7000).isErr());
  Expect.that(Authoring.remove(end, "d4").isErr());
  Expect.that(materia.arch.DimensionLock.pin(end, 1, "d6", "offset", true).isErr());
  final free = OpeningAlignment.unlink(end, "d6").unwrap();
  Expect.equal(alignedOpeningOffset(free, "d6"), 6600);
  Expect.equal(alignedOpeningOffset(free.setLength("d4", "along", 1000).unwrap(), "d6"), 6600);
}

@:test function openingLinkGuards():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  Expect.that(OpeningAlignment.link(base, "d5", "d6").isErr());
  Expect.that(OpeningAlignment.link(base, "d5", "d3").isErr());
  Expect.that(OpeningAlignment.link(base, "d2", "d6").isErr());
  Expect.that(OpeningAlignment.link(base, "d6", "d4", "diagonal").isErr());
  final link = OpeningAlignment.link(base, "d2", "d5").unwrap();
  Expect.that(OpeningAlignment.link(link, "d5", "d2").isErr());
  Expect.that(link.setLength("d5", "along", 800).isErr());
  Expect.that(Plan.load(link.binding.document.source.replace('along = 2m type = "e5"', 'along = 2100mm type = "e5"')
    .replace('window "West" #d5 { along = 2100mm', 'window "West" #d5 { along = 2m')).isErr());
  final odd = base.setLength("d4", "width", 2999).unwrap();
  Expect.that(OpeningAlignment.link(odd, "d6", "d4").isErr());
  Expect.that(OpeningAlignment.link(odd, "d6", "d4", "start").isOk());
  final driven = Plan.load(base.binding.document.source.replace('along = 6m type = "e5"',
    'along = 5m + 1m type = "e5"')).unwrap();
  Expect.that(OpeningAlignment.link(driven, "d6", "d4").isErr());
}

@:test function verticalOpeningChain():Void {
  final source = Embed.text("../../examples/empty.hxon");
  final first = Authoring.wall(Plan.load(source).unwrap(), "10", {x: 500, y: 6000, ex: 500, ey: 0}, "e0").unwrap();
  final one = Authoring.opening(first, first.levels[0].walls[0].id, "door", 1000, 900, 2100).unwrap();
  final two = Authoring.storey(one, "10", true).unwrap();
  final top = Authoring.storey(two, two.levels[1].id, true).unwrap();
  final ids = [for (l in top.levels) l.walls[0].openings[0].id];
  final linked = OpeningAlignment.link(OpeningAlignment.link(top, ids[0], ids[1]).unwrap(), ids[1], ids[2]).unwrap();
  final moved = linked.setLength(ids[2], "along", 2150).unwrap();
  for (id in ids) Expect.equal(alignedOpeningOffset(moved, id), 2150);
  Expect.that(OpeningAlignment.link(moved, ids[2], ids[0]).isErr());
  final wider = moved.setLength(ids[1], "width", 1100).unwrap();
  Expect.equal(alignedOpeningOffset(wider, ids[0]), 2150);
  Expect.equal(alignedOpeningOffset(wider, ids[1]), 2050);
  final copy = Authoring.storey(wider, wider.levels[0].id, true).unwrap();
  final copied = copy.levels[3].walls[0].openings[0].id;
  Expect.equal(OpeningAlignment.find(copy, copied)?.driver ?? "", ids[1]);
}

@:test function alignedOpeningArrayDriver():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final host = base.levels[0].walls.find(w -> w.owner == "a2" && w.face == "north");
  if (host == null) throw Exception("Missing host");
  final spec = materia.arch.OpeningSpec.resolve(base, false, "e5").unwrap();
  final array = Authoring.openingArray(base, host.id, spec, 3).unwrap();
  final driver = array.binding.value.level[0].openingArray[0].members[1];
  Expect.that(OpeningAlignment.link(array, driver, "d6").isErr());
  final linked = OpeningAlignment.link(array, "d6", driver).unwrap();
  Expect.equal(alignedOpeningOffset(linked, "d6"), 6250);
  final expanded = materia.arch.RoomResize.move(linked, "a2", East, 11000).unwrap();
  Expect.equal(alignedOpeningOffset(expanded, driver), 2750);
  Expect.equal(alignedOpeningOffset(expanded, "d6"), 6750);
  Expect.that(Plan.load(expanded.binding.document.source).isOk());
}

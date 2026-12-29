import materia.arch.DimensionLock;
import materia.arch.Plan;
import materia.arch.WallEdit;
import std.test.Expect;

@:test function persistentOpeningOffsets():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final start = DimensionLock.pin(base, 0, "a7", "offset", true).unwrap();
  final end = DimensionLock.pin(start, 0, "a8", "end", true).unwrap();
  final shorter = WallEdit.move(end, "a2", 4600).unwrap();
  final cuts = shorter.levels[0].walls[0].openings;
  Expect.equal(cuts[0].along, 1100);
  Expect.equal(cuts[1].along, 2200);
  Expect.that(WallEdit.move(end, "a2", 4300).isErr());
  Expect.equal(end.levels[0].walls[0].openings[1].along, 3600);
  final expanded = WallEdit.move(end, "a6", -200).unwrap();
  Expect.equal(expanded.levels[0].walls[0].openings[0].along, 1100);
  Expect.equal(expanded.levels[0].walls[0].openings[1].along, 3800);
  Expect.that(end.setLength("a8", "along", 3300).isErr());
  final conflict = DimensionLock.pin(end, 0, "a8", "centreOffset", true).unwrap();
  Expect.that(WallEdit.move(conflict, "a2", 6200).isErr());
}

@:test function midpointFollowsHost():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final locked = DimensionLock.pin(base, 0, "a9", "centred", true).unwrap();
  final longer = WallEdit.move(locked, "a3", 3400).unwrap();
  final opened = Plan.load(longer.binding.document.source).unwrap();
  Expect.equal(opened.levels[0].walls[1].openings[0].along, 1100);
  Expect.that(locked.setLength("a9", "width", 901).isErr());
  Expect.that(DimensionLock.pin(base, 0, "a7", "centred", true).isErr());
  Expect.that(Plan.load(locked.binding.document.source.replace("along = 900mm", "along = 800mm")).isErr());
  final free = DimensionLock.pin(opened, 0, "a9", "centred", false).unwrap();
  Expect.that(free.setLength("a9", "along", 1000).isOk());
}

@:test function typedCentreDistance():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final left = DimensionLock.pin(base, 1, "d5", "centreOffset", true).unwrap();
  final both = DimensionLock.pin(left, 1, "d6", "centreEnd", true).unwrap();
  final wider = both.setLength("e5", "width", 1600).unwrap();
  final cuts = wider.levels[1].walls.find(w -> w.id == "c4")?.openings ?? throw Exception("Missing host");
  Expect.equal(cuts[0].along, 1950);
  Expect.equal(cuts[1].along, 5950);
  Expect.that(wider.binding.document.byId("d5")?.field("width") == null);
  final longer = wider.setLength("b1", "width", 10500).unwrap();
  final updated = longer.levels[1].walls.find(w -> w.id == "c4")?.openings ?? throw Exception("Missing host");
  Expect.equal(updated[1].along, 6450);
  Expect.that(Plan.load(longer.binding.document.source).isOk());
  Expect.that(both.setLength("e5", "width", 1501).isErr());
}

@:test function lockPlacementAndRelease():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final spec = materia.arch.OpeningSpec.resolve(base, false, "e5").unwrap();
  final position = materia.arch.OpeningPosition(10000, 1500, 4250);
  final placed = position.edit(base, 1, "c4", 4250, "", "centred", spec).unwrap();
  final host = placed.levels[1].walls.find(w -> w.id == "c4") ?? throw Exception("Missing host");
  final cut = host.openings.find(o -> o.along == 4250);
  if (cut == null) throw Exception("Missing centred window");
  final id = cut.id;
  Expect.that(DimensionLock.pinned(placed, id, "centred"));
  final field = placed.binding.document.byId(id)?.field("along") ?? throw Exception("Missing offset");
  Expect.that(placed.edited(placed.binding.edit([{field: field, value: Number(4100, "length")}]).unwrap()).isErr());
  final changed = position.edit(placed, 1, id, 4200, "centred", "centreEnd").unwrap();
  Expect.that(!DimensionLock.pinned(changed, id, "centred") && DimensionLock.pinned(changed, id, "centreEnd"));
  final free = DimensionLock.pin(changed, 1, id, "centreEnd", false).unwrap();
  Expect.that(free.setLength(id, "along", 4400).isOk());
}

@:test function expressionIsNeverRewritten():Void {
  final source = Embed.text("../../examples/enclosure.hxon").replace("along = 900mm", "along = 800mm + 100mm");
  final plan = Plan.load(source).unwrap();
  final locked = DimensionLock.pin(plan, 0, "a9", "centred", true).unwrap();
  Expect.that(WallEdit.move(locked, "a3", 3400).isErr());
  Expect.that(locked.binding.document.source.contains("800mm + 100mm"));
}

import materia.arch.Alignment;
import materia.arch.Authoring;
import materia.arch.DrivingDimension;
import materia.arch.OpeningAlignment;
import materia.arch.Plan;
import std.test.Expect;

@:test function persistentJambGap():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final locked = OpeningAlignment.gap(base, "a8", "a7", 1200).unwrap();
  Expect.equal(locked.levels[0].walls[0].openings[1].along, 3200);
  final reopened = Plan.load(locked.binding.document.source).unwrap();
  final resized = reopened.setLength("a7", "width", 1000).unwrap();
  final moved = resized.setLength("a7", "along", 1200).unwrap();
  Expect.equal(moved.levels[0].walls[0].openings[1].along, 3400);
  final key = moved.constraints().entries("a8")[0].id;
  final edited = OpeningAlignment.gap(moved, "a8", "a7", 900).unwrap();
  Expect.equal(edited.constraints().entries("a8")[0].id, key);
  Expect.equal(edited.levels[0].walls[0].openings[1].along, 3100);
  Expect.that(OpeningAlignment.gap(edited, "a7", "a8", 100).isErr());
  Expect.that(DrivingDimension.setOffset(edited, key, -10).isErr());
  Expect.that(DrivingDimension.setOffset(edited, key, 8000).isErr());
  Expect.that(edited.setLength("a8", "along", 3700).isErr());
  Expect.equal(edited.levels[0].walls[0].openings[1].along, 3100);
  final released = edited.constraints().release(key).unwrap();
  Expect.equal(released.setLength("a7", "along", 900).unwrap().levels[0].walls[0].openings[1].along, 3100);
}

@:test function copyAndChainJambGaps():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final gap = OpeningAlignment.gap(base, "d6", "d5", 1200).unwrap();
  final linked = OpeningAlignment.link(gap, "d5", "d2").unwrap();
  final moved = linked.setLength("d2", "along", 2200).unwrap();
  final copy = Authoring.storey(moved, "20", true).unwrap();
  final cuts = copy.levels[2].walls.find(w -> w.openings.length == 2) ?? throw Exception("Missing host");
  Expect.equal(OpeningAlignment.find(copy, cuts.openings[1].id)?.driver ?? "", cuts.openings[0].id);
  Expect.equal(OpeningAlignment.find(copy, cuts.openings[0].id)?.driver ?? "", "d2");
  Expect.equal(cuts.openings[1].along, 4900);
  Expect.that(OpeningAlignment.link(moved, "d2", "d6").isErr());
}

@:test function signedStoreyOffsets():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final linked = OpeningAlignment.link(base, "d6", "d4").unwrap();
  final key = linked.constraints().entries("d6")[0].id;
  final shifted = DrivingDimension.setOffset(linked, key, -250).unwrap();
  final moved = shifted.setLength("d4", "along", 1300).unwrap();
  final cuts = moved.levels[1].walls.find(w -> w.openings.length == 2) ?? throw Exception("Missing host");
  Expect.equal(cuts.openings[1].along, 5800);
  Expect.that(DrivingDimension.setOffset(moved, key, 1.5).isErr());
  final positive = DrivingDimension.setOffset(moved, key, 300).unwrap();
  Expect.equal((OpeningAlignment.find(positive, "d6") ?? throw Exception("Missing dimension")).offset.amount,
    300.0);
  Expect.that(Plan.load(positive.binding.document.source).isOk());
}

@:test function roomEdgeOffset():Void {
  final base = Plan.load(Embed.text("../../examples/stack.hxon")).unwrap();
  final linked = Alignment.link(base, "a1", North, "a0", North).unwrap();
  final key = linked.constraints().entries("a1")[0].id;
  final shifted = DrivingDimension.setOffset(linked, key, -300).unwrap();
  Expect.equal(shifted.levels[1].spaces[0].depth, 2700);
  final moved = shifted.setLength("a0", "depth", 3300).unwrap();
  Expect.equal(moved.levels[1].spaces[0].depth, 3000);
  Expect.that(DrivingDimension.setOffset(moved, key, 0.5).isErr());
  Expect.that(Plan.load(moved.binding.document.source).isOk());
}

@:test function clearWallDimension():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final linked = materia.arch.WallDistance.capture(base, "a4", "a6").unwrap();
  final entry = linked.constraints().entries("a4")[0];
  Expect.equal(entry.offset ?? 0.0, 1700.0);
  final resized = DrivingDimension.setOffset(linked, entry.id, 2000).unwrap();
  Expect.equal(resized.levels[0].walls[3].x, 2300);
  Expect.equal(resized.levels[0].walls[1].x, 6000);
  final reopened = Plan.load(resized.binding.document.source).unwrap();
  final moved = materia.arch.WallEdit.move(reopened, "a6", -200).unwrap();
  Expect.equal(moved.levels[0].walls[3].x, 2100);
  Expect.that(materia.arch.WallEdit.move(moved, "a4", 1900).isErr());
  Expect.that(materia.arch.WallDistance.capture(moved, "a6", "a4").isErr());
  Expect.that(materia.arch.WallDistance.capture(moved, "a4", "a2").isErr());
  Expect.that(materia.arch.WallDistance.capture(moved, "a3", "a4").isErr());
  Expect.that(DrivingDimension.setOffset(moved, entry.id, 7000).isErr());
  Expect.equal(moved.levels[0].walls[3].x, 2100);
  final free = moved.constraints().release(entry.id).unwrap();
  Expect.equal(materia.arch.WallEdit.move(free, "a6", 0).unwrap().levels[0].walls[3].x, 2100);
}

@:test function reverseWallDimension():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final linked = materia.arch.WallDistance.capture(base, "a1", "a3").unwrap();
  final key = linked.constraints().entries("a1")[0].id;
  final changed = DrivingDimension.setOffset(linked, key, 2900).unwrap();
  Expect.equal(changed.levels[0].walls[0].y, -200);
  final copy = Authoring.storey(changed, "10", true).unwrap();
  final walls = copy.levels[1].walls;
  final rule = copy.binding.value.level[1].wallDistance[0];
  Expect.equal(rule.target, walls[0].id);
  Expect.equal(rule.driver, walls[2].id);
}

@:test function drivingDimensionFixture():Void {
  final plan = Plan.load(Embed.text("../../examples/driving-dimensions.hxon")).unwrap();
  final adjusted = DrivingDimension.setOffset(plan, "b1", 1200).unwrap();
  final moved = adjusted.setLength("a7", "along", 1200).unwrap();
  Expect.equal(moved.levels[0].walls[0].openings[1].along, 3300);
  final released = moved.constraints().release("b1").unwrap();
  final captured = OpeningAlignment.captureGap(released, "a8", "a7").unwrap();
  Expect.equal(captured.constraints().entries("a8")[0].offset ?? 0.0, 1200.0);
  Expect.that(Plan.load(plan.binding.document.source.replace("offset = 1700mm", "offset = 1800mm")).isErr());
  final formula = Plan.load(plan.binding.document.source.replace("offset = 1600mm", "offset = 1m + 600mm")).unwrap();
  Expect.that(DrivingDimension.setOffset(formula, "b1", 1000).isErr());
}

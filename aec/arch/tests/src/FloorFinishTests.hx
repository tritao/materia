import materia.arch.AssemblyEdit;
import materia.arch.Plan;
import materia.bim.core.Orthographic;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import std.test.Expect;

function closeFinish(actual:Float, expected:Float):Void {
  if (!actual.isFinite() || Math.abs(actual - expected) > 1e-7) throw Exception('Expected $expected, got $actual');
}

@:test function roomFinishLayers():Void {
  final plan = Plan.load(Embed.text("../../examples/room-finishes.hxon")).unwrap();
  final level = plan.levels[0];
  final wood = plan.roomMeasure(level, level.spaces[0]).areaM2;
  final tile = plan.roomMeasure(level, level.spaces[1]).areaM2;
  final schedule = QuantitySchedule(plan.building);
  final totals = schedule.summarize(QuantityQuery(category: Finishes));
  Expect.equal(totals.rows.length, 4);
  Expect.equal(totals.total.elements.length, 2);
  closeFinish(totals.total.volumeM3, (wood + tile) * 0.09);
  closeFinish(schedule.summarize(QuantityQuery(category: Slabs)).total.volumeM3, 6.4);
  final oak = totals.rows.copy().find(r -> r.name == "Oak") ?? throw Exception("Missing boards");
  closeFinish(oak.netLayerM2, wood);
  closeFinish(oak.knownKg, wood * 0.015 * 700);
  final cut = Orthographic(plan.building, Cut(true, 800));
  Expect.equal(cut.pick(2000, 85) ?? "", "a1:derived:finish-0");
  Expect.equal(cut.pick(7000, 85) ?? "", "a2:derived:finish-0");
  Expect.equal(AssemblyEdit.users(plan, "e1"), 1);
  final updated = AssemblyEdit.assignFinish(plan, "a2", "e1").unwrap();
  Expect.equal(AssemblyEdit.users(updated, "e1"), 2);
  final removed = AssemblyEdit.assignFinish(updated, "a1", "").unwrap();
  final saved = Plan.load(removed.binding.document.source).unwrap();
  Expect.that(!saved.building.floorFinishes.exists("a1"));
  closeFinish(QuantitySchedule(saved.building).summarize(QuantityQuery(category: Finishes)).total.volumeM3,
    tile * 0.09);
  Expect.that(AssemblyEdit.assignFinish(plan, "a1", "bad").isErr());
  Expect.that(AssemblyEdit.assignFinish(plan, "10", "e1").isErr());
}

@:test function angledFloorFinish():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-floor.hxon")).unwrap();
  final next = AssemblyEdit.assignFinish(plan, "a1", "e8").unwrap();
  final room = next.levels[0].polygons[0];
  final data = QuantitySchedule(next.building);
  closeFinish(data.summarize(QuantityQuery(category: Finishes)).total.volumeM3, room.usableM2 * 0.2);
  closeFinish(data.summarize(QuantityQuery(category: Slabs)).total.volumeM3,
    QuantitySchedule(plan.building).summarize(QuantityQuery(category: Slabs)).total.volumeM3);
}

@:test function preserveRoomFinish():Void {
  final plan = Plan.load(Embed.text("../../examples/room-finishes.hxon")).unwrap();
  final copy = materia.arch.Authoring.storey(plan, "10", true).unwrap();
  Expect.equal(AssemblyEdit.users(copy, "e1"), 2);
  Expect.equal(AssemblyEdit.users(copy, "e2"), 2);
  final split = materia.arch.Authoring.partition(plan, "a2", true, 6500).unwrap();
  Expect.equal(AssemblyEdit.users(split, "e2"), 2);
  Expect.equal(QuantitySchedule(split.building).summarize(QuantityQuery(category: Finishes)).total.elements
    .length, 3);
}

@:test function stairFinishCoverage():Void {
  final plan = Plan.load(Embed.text("../../examples/stair.hxon")).unwrap();
  final next = AssemblyEdit.assignFinish(plan, "a2", "e0").unwrap();
  final level = next.levels[1];
  final clear = next.roomMeasure(level, level.spaces[0]).areaM2;
  final totals = QuantitySchedule(next.building).summarize(QuantityQuery(category: Finishes));
  Expect.equal(totals.total.elements.length, 1);
  closeFinish(totals.total.volumeM3, clear * 0.24);
}

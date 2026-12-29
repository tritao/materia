import materia.arch.AssemblyEdit;
import materia.arch.Authoring;
import materia.arch.Plan;
import materia.bim.core.Orthographic;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import std.test.Expect;

function underside(plan:Plan, id:String):Float {
  final panels = plan.building.roomCeilings.get(id) ?? throw Exception("Missing room ceiling");
  return panels[0].bottom;
}

@:test function layeredRoomCeiling():Void {
  final source = Embed.text("../../examples/suspended-ceiling.hxon");
  final plan = Plan.load(source).unwrap();
  Expect.equal(underside(plan, "a1"), 2590.0);
  final cut = Orthographic(plan.building, Cut(true, 1000));
  Expect.equal(cut.pick(2000, 2600) ?? "", "a1:derived:ceiling-0");
  Expect.equal(cut.pick(2000, 2650) ?? "", "a1:derived:ceiling-0");
  final net = 5.76 * 3.76;
  final totals = QuantitySchedule(plan.building).summarize(QuantityQuery(category: Ceilings));
  Expect.equal(totals.rows.length, 2);
  Expect.equal(totals.total.elements.length, 1);
  Expect.that(Math.abs(totals.total.volumeM3 - net * 0.075) < 1e-7);
  Expect.that(Math.abs(totals.total.knownKg - net * (0.015 * 800 + 0.06 * 40)) < 1e-7);
  final bare = AssemblyEdit.assignFinish(plan, "a1", "").unwrap();
  Expect.equal(underside(bare, "a1"), 2500.0);
  final changed = AssemblyEdit.ceilingHeight(plan, "a1", 2600).unwrap();
  Expect.equal(underside(changed, "a1"), 2690.0);
  Expect.that(AssemblyEdit.ceilingHeight(plan, "a1", 2900).isErr());
  Expect.that(AssemblyEdit.ceilingHeight(plan, "a1", -1).isErr());
  final removed = AssemblyEdit.assignFinish(changed, "a1", "", true).unwrap();
  Expect.that(!removed.building.roomCeilings.exists("a1"));
  Expect.equal(AssemblyEdit.users(removed, "e2"), 0);
  final restored = AssemblyEdit.assignFinish(removed, "a1", "e2", true).unwrap();
  Expect.equal(underside(Plan.load(restored.binding.document.source).unwrap(), "a1"), 2690.0);
  Expect.that(Plan.load(source.replace('ceilingAssembly = "e2"', 'ceilingAssembly = "bad"')).isErr());
}

@:test function roomCeilingCopies():Void {
  final plan = Plan.load(Embed.text("../../examples/suspended-ceiling.hxon")).unwrap();
  final copy = Authoring.storey(plan, "10", true).unwrap();
  Expect.equal(AssemblyEdit.users(copy, "e2"), 2);
  Expect.equal(underside(copy, copy.levels[1].spaces[0].id), copy.levels[1].elevation + 2590.0);
  final split = Authoring.partition(plan, "a1", true, 3000).unwrap();
  Expect.equal(AssemblyEdit.users(split, "e2"), 2);
  for (room in split.levels[0].spaces) Expect.equal(underside(split, room.id), 2590.0);
}

@:test function angledCeiling():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-floor.hxon")).unwrap();
  final next = AssemblyEdit.assignFinish(plan, "a1", "e8", true).unwrap();
  final room = next.levels[0].polygons[0];
  final totals = QuantitySchedule(next.building).summarize(QuantityQuery(category: Ceilings));
  Expect.that(Math.abs(totals.total.volumeM3 - room.usableM2 * 0.2) < 1e-7);
  Expect.equal(underside(next, "a1"), next.levels[0].elevation + 2400.0);
}

@:test function ceilingAndFrame():Void {
  final framed = Embed.text("../../examples/suspended-ceiling.hxon").replace('level "Ground" #10 {',
    'level "Ground" #10 { ceiling "Frame" #c1 { source = "a1" elevation = 2800mm }');
  Expect.that(Plan.load(framed).isOk());
  Expect.that(Plan.load(framed.replace("2800mm", "2600mm")).isErr());
}

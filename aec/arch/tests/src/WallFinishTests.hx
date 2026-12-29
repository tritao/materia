import materia.arch.AssemblyEdit;
import materia.arch.Plan;
import materia.arch.RoomSchedule;
import materia.arch.RoomSchedule.RoomQuery;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import std.test.Expect;

function closeWallArea(actual:Float, expected:Float):Void {
  if (!actual.isFinite() || Math.abs(actual - expected) > 1e-7) throw Exception('Expected $expected, got $actual');
}

@:test function roomWallTakeoff():Void {
  final plan = Plan.load(Embed.text("../../examples/wall-finishes.hxon")).unwrap();
  // Finished floor at 90 mm, 120/100 mm skirting, 2500 mm suspended ceiling in the studio.
  final studio = 2 * (4.82 + 3.76) * 2.38 - 1.9 * 1.98;
  final kitchen = 2 * (2.82 + 3.76) * 2.81 - 0.9 * 2 - 1.5 * 1.2;
  final rooms = RoomSchedule(plan, RoomQuery());
  closeWallArea(rooms.lines[0].wallArea, studio);
  closeWallArea(rooms.lines[1].wallArea, kitchen);
  closeWallArea(rooms.total.wallArea, studio + kitchen);
  Expect.equal(rooms.lines[1].wallFinish, "Wall tile");
  final csv = rooms.csv(RoomSchedule.finishColumns());
  Expect.that(csv.contains("Net wall (m²)") && csv.contains('"Wall tile"'));
  final schedule = QuantitySchedule(plan.building);
  final totals = schedule.summarize(QuantityQuery(category: WallFinishes));
  Expect.equal(totals.rows.length, 2);
  Expect.equal(totals.total.elements.length, 2);
  closeWallArea(totals.total.volumeM3, (studio + kitchen) * 0.012 + kitchen * 0.008);
  final svg = materia.drawing.SheetSvg.render(materia.arch.Sheets.compose(plan, "f4").unwrap()).unwrap();
  Expect.that(svg.contains("Wall tile") && svg.contains("70.458"));
  final bare = AssemblyEdit.roomAssembly(plan, "a1", "", "wallFinish").unwrap();
  Expect.that(!bare.building.wallFinishes.exists("a1"));
  final restored = AssemblyEdit.roomAssembly(bare, "a1", "e6", "wallFinish").unwrap();
  final saved = Plan.load(restored.binding.document.source).unwrap();
  Expect.equal(AssemblyEdit.users(saved, "e6"), 1);
  closeWallArea(RoomSchedule(saved, RoomQuery()).total.wallArea, studio + kitchen);
  Expect.that(AssemblyEdit.roomAssembly(plan, "a2", "bad", "wallFinish").isErr());
  final copy = materia.arch.Authoring.storey(plan, "10", true).unwrap();
  Expect.equal(AssemblyEdit.users(copy, "e6"), 2);
}

@:test function angledWallFinish():Void {
  final source = Embed.text("../../examples/shared-angled-wall.hxon")
    .replace('level "Ground"', 'assembly "Plaster" #e0 { layer "Gypsum" #e1 { thickness = 12mm } } level "Ground"')
    .replace('thickness = 200mm', 'thickness = 200mm wallFinish = "e0"');
  final plan = Plan.load(source).unwrap();
  final rooms = RoomSchedule(plan, RoomQuery(groupBy: "none"));
  Expect.equal(rooms.count, 2);
  for (row in rooms.lines) {
    final openings = row.id == "a1" ? 1.8 * 2.1 : 0.9 * 2.1 + 2 * 1.4;
    closeWallArea(row.wallArea, row.perimeter * row.height - openings);
    Expect.equal(row.wallFinish, "Plaster");
  }
}

@:test function wallFinishOpenBoundary():Void {
  final source = Embed.text("../../examples/wall-finishes.hxon")
    .replace('door "Kitchen access" #c2 { along = 1200mm width = 900mm height = 2100mm }', 'open = true');
  final rooms = RoomSchedule(Plan.load(source).unwrap(), RoomQuery());
  closeWallArea(rooms.lines[0].wallArea, (2 * 4.88 + 3.76) * 2.38 - 1.98);
  closeWallArea(rooms.lines[1].wallArea, (2 * 2.88 + 3.76) * 2.81 - 1.5 * 1.2);
}

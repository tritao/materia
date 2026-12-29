import materia.arch.AssemblyEdit;
import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.arch.ScheduleTable;
import materia.arch.Schedules;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import std.test.Expect;

function boardLength(plan:Plan, id:String):Float {
  final boards = plan.building.skirtings.get(id) ?? throw Exception('Missing skirting in #$id');
  var length = 0.0;
  for (p in boards) length += p.length();
  return length / 1000;
}

function checkBoard(value:Float, expected:Float):Void {
  if (!value.isFinite() || Math.abs(value - expected) > 1e-7) throw Exception('Expected $expected, got $value');
}

@:test function roomSkirting():Void {
  final source = Embed.text("../../examples/room-finishes.hxon");
  final plan = Plan.load(source).unwrap();
  final studio = 2 * (4.82 + 3.76) - 1 - 0.9;
  final kitchen = 2 * (2.82 + 3.76) - 0.9;
  checkBoard(boardLength(plan, "a1"), studio);
  checkBoard(boardLength(plan, "a2"), kitchen);
  final totals = QuantitySchedule(plan.building).summarize(QuantityQuery(category: Skirting));
  Expect.equal(totals.rows.length, 1);
  Expect.equal(totals.total.elements.length, 2);
  checkBoard(totals.total.lengthM, studio + kitchen);
  // Four mitred inside corners per room remove four squares of board depth.
  final volume = ((studio - 4 * 0.016) * 0.12 + (kitchen - 4 * 0.016) * 0.10) * 0.016;
  checkBoard(totals.total.volumeM3, volume);
  checkBoard(totals.total.knownKg, volume * 700);
  Expect.that(QuantityExport.csv(totals).contains("Skirting (m)"));
  final updated = AssemblyEdit.roomHeight(plan, "a2", 85, true).unwrap();
  final parts = updated.building.skirtings.get("a2") ?? throw Exception("Missing boards");
  checkBoard(parts[0].bottom, 90);
  checkBoard(parts[0].height, 85);
  Expect.that(AssemblyEdit.roomAssembly(plan, "a2", "e1", "skirtingAssembly").isErr());
  final bare = AssemblyEdit.roomAssembly(updated, "a2", "", "skirtingAssembly").unwrap();
  Expect.that(!bare.building.skirtings.exists("a2"));
  Expect.equal(AssemblyEdit.users(bare, "e4"), 1);
  final split = materia.arch.Authoring.partition(plan, "a2", true, 6500).unwrap();
  Expect.equal(AssemblyEdit.users(split, "e4"), 3);
  final copy = materia.arch.Authoring.storey(plan, "10", true).unwrap();
  Expect.equal(AssemblyEdit.users(copy, "e4"), 4);
  final cased = Plan.load(source.replace('door "Kitchen access" #c2 {',
    'door "Kitchen access" #c2 { interiorCasing = "flat" casingWidth = 70mm')).unwrap();
  checkBoard(boardLength(cased, "a1"), studio - 2 * 0.058);
  checkBoard(boardLength(cased, "a2"), kitchen);
}

@:test function skirtingSharedAngle():Void {
  final source = Embed.text("../../examples/shared-angled-wall.hxon")
    .replace('level "Ground"', 'assembly "Trim" #e0 { layer "Oak" #e1 { thickness = 14mm } } level "Ground"')
    .replace('thickness = 200mm', 'thickness = 200mm skirtingAssembly = "e0"');
  final plan = Plan.load(source).unwrap();
  for (room in plan.levels[0].polygons) {
    var perimeter = 0.0;
    for (i in 0...room.inner.length) {
      final a = room.inner[i];
      final b = room.inner[(i + 1) % room.inner.length];
      perimeter += Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
    }
    checkBoard(boardLength(plan, room.id), perimeter / 1000 - (room.id == "a1" ? 1.8 : 0.9));
  }
}

@:test function skirtingClearFaces():Void {
  final source = Embed.text("../../examples/studio.hxon").replace('level "Ground"',
    'assembly "Trim" #e7 { layer "Oak" #e71 { thickness = 16mm } } level "Ground"');
  final plan = AssemblyEdit.roomAssembly(Plan.load(source).unwrap(), "a1", "e7", "skirtingAssembly").unwrap();
  final level = plan.levels[0];
  checkBoard(boardLength(plan, "a1"), plan.roomMeasure(level, level.spaces[0]).perimeterM - 0.9);
  final open = Embed.text("../../examples/room-finishes.hxon")
    .replace('door "Kitchen access" #c2 { along = 1200mm width = 900mm height = 2100mm }', 'open = true');
  final connected = Plan.load(open).unwrap();
  checkBoard(boardLength(connected, "a1"), 2 * 4.88 + 3.76 - 1);
  checkBoard(boardLength(connected, "a2"), 2 * 2.88 + 3.76);
}

/** The oak is both the skirting board and the outer raft edge layer, so one material row holds both lengths. */
@:test function skirtingExcludesRaftEdgeLayers():Void {
  final source = Embed.text("../../examples/room-finishes.hxon");
  final skirting = QuantitySchedule(Plan.load(source).unwrap().building).summarize().total.skirtingM;
  final plan = Plan.load(source.replace('level "Ground"',
    'assembly "Plinth" #e5 { layer "Insulation" #e51 { thickness = 60mm material = "fa4" }'
    + ' layer "Board" #e52 { thickness = 16mm material = "fa1" } } level "Ground"')
    .replace("slab = 200mm", 'slab = 200mm raftThickness = 250mm raftProjection = 200mm raftEdgeAssembly = "e5"')
    .replace('schedule "Skirting"', 'schedule "Runs" #f3 { type = "materials"'
    + ' columns = ["name","length","skirting","raftEdge"] } schedule "Skirting"')).unwrap();
  var edge = 0.0;
  for (p in plan.building.raftEdge) edge += p.length() / 1000;
  // The raft projects 200 mm past 8 x 4 m. The outer layer starts 60 mm further out on each side.
  final perimeter = 2 * (8.4 + 4.4);
  checkBoard(edge, 2 * perimeter + 8 * 0.06);

  final schedule = QuantitySchedule(plan.building);
  final all = schedule.summarize();
  checkBoard(all.total.skirtingM, skirting);
  checkBoard(all.total.skirtingM, schedule.summarize(QuantityQuery(category: Skirting)).total.lengthM);
  checkBoard(all.total.raftEdgeM, edge);
  checkBoard(all.total.lengthM, skirting + edge);
  final foundation = schedule.summarize(QuantityQuery(category: Foundations));
  checkBoard(foundation.total.skirtingM, 0);
  checkBoard(foundation.total.lengthM, edge);
  final oak = all.rows.find(r -> r.material == "fa1") ?? throw Exception("Missing oak");
  checkBoard(oak.skirtingM, skirting);
  checkBoard(oak.raftEdgeM, perimeter + 8 * 0.06);

  final csv = QuantityExport.csv(all);
  Expect.that(csv.startsWith("Key,Material ID,Name,Elements,Skirting (m),Raft edge layers (m),Net layer area (m2)"));
  Expect.that(csv.contains(',${oak.skirtingM},${oak.raftEdgeM},'));
  Expect.that(!QuantityExport.csv(foundation).contains("Skirting"));
  final runs = Schedules.find(plan, "f3") ?? throw Exception("Missing schedule");
  Expect.that(QuantityExport.csv(all, Schedules.columns(runs))
    .startsWith("Key,Material ID,Name,Length (m),Skirting (m),Raft edge layers (m),Status"));
  final page = ScheduleTable.layout(runs, all).unwrap();
  final cells:Array<String> = [];
  for (mark in page.marks) {
    if (mark is Label(_, _, value, _, _)) cells.push(value);
  }
  function cell(value:Float):String return '${value.roundTo(3)}';
  Expect.that(cells.join("|").contains("Material|Length (m)|Skirting (m)|Raft edge layers (m)|"));
  Expect.that(cells.join("|").endsWith('|${cell(skirting + edge)}|${cell(skirting)}|${cell(edge)}'));
}

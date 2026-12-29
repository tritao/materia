import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.OpeningTypes;
import materia.arch.Plan;
import std.test.Expect;

function hostStudy():Plan return Plan.load(Embed.text("../../examples/window-hosts.hxon")).unwrap();

function checkHosts(plan:Plan, depth:Int, width:Int, pinned:Bool):Void {
  final library = OpeningTypes.library(plan);
  Expect.equal(library.entries.length, 1);
  final studio = library.find("e3") ?? throw Exception("Missing Studio type");
  Expect.equal(studio.users.length, 3);
  final schedule = OpeningSchedule(plan, OpeningQuery("windows", groupBy: "type"));
  Expect.equal(schedule.count, 3);
  Expect.equal(schedule.lines.length, 4);
  final keys = Map<String, Bool>();
  for (i in 1...4) {
    final id = "d" + i;
    final host = plan.levels[0].walls.find(w -> w.id == "c" + i) ?? throw Exception("Missing host " + id);
    final wall = host.assembly.thickness;
    Expect.equal(wall, if (i == 1) depth else if (i == 2) 250 else 400);
    final opening = host.openings[0];
    Expect.equal(opening.id, id);
    Expect.equal(opening.width, pinned && i == 2 ? 1600 : width);
    Expect.equal(opening.exteriorReveal(wall), 40.0);
    Expect.equal(opening.depthIn(wall), 90.0);
    Expect.that(!keys.exists(opening.layoutKey(wall)));
    keys.set(opening.layoutKey(wall), true);
    final row = [for (r in schedule.lines) if (r.id == id) r][0] ?? throw Exception("Missing scheduled window");
    Expect.equal(row.specification, "Studio #e3");
    Expect.equal(row.width, opening.width);
    Expect.equal(row.wall, host.id);
    final block = plan.binding.document.byId(id) ?? throw Exception("Missing window " + id);
    Expect.equal(block.field("width") != null, pinned && i == 2);
    Expect.that(block.field("frameDepth") == null && block.field("sillThickness") == null);
  }
}

@:test function oneWindowTypeAcrossHostDepths():Void {
  final base = hostStudy();
  checkHosts(base, 150, 1600, true);
  final resized = OpeningTypes.setProperty(base, "e3", "width", Number(1800, "length")).unwrap();
  checkHosts(resized, 150, 1800, true);
  final changed = resized.setLength("e01", "thickness", 200).unwrap();
  checkHosts(Plan.load(changed.binding.document.source).unwrap(), 200, 1800, true);
  final reset = OpeningTypes.overrideProperty(changed, "d2", "width", false).unwrap();
  checkHosts(reset, 200, 1800, false);
}

@:test function windowFitMustHoldForEveryHost():Void {
  final base = hostStudy();
  // A 120 mm frame with a 40 mm setback only fails in the 150 mm wall.
  Expect.that(OpeningTypes.setProperty(base, "e3", "frameDepth", Number(120, "length")).isErr());
  Expect.that(base.setLength("e01", "thickness", 129).isErr());
  Expect.that(base.setLength("e01", "thickness", 130).isOk());
  final deeper = base.setLength("e01", "thickness", 200).unwrap();
  Expect.that(OpeningTypes.setProperty(deeper, "e3", "frameDepth", Number(120, "length")).isOk());
  checkHosts(base, 150, 1600, true);
}

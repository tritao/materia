import materia.arch.Authoring;
import materia.arch.Plan;
import materia.bim.geometry.LiveModel;
import std.test.Expect;

/** Adds settings to the ground level's source. */
function groundSetting(plan:Plan, settings:String):Plan {
  final source = plan.binding.document.source;
  final afterTen = source.splitOnce("#10");
  final afterBrace = afterTen?.after?.splitOnce("{");
  Expect.that(afterTen != null && afterBrace != null);
  return Plan.load((afterTen?.before ?? "") + "#10" + (afterBrace?.before ?? "") + "{\n" + settings + "\n"
    + (afterBrace?.after ?? "")).unwrap();
}

/** A polygon room, a rectangle beside it and a wall across the polygon room are all solids of the same level. */
@:test function mixedLevelSolids():Void {
  final outline = [{x: 6000, y: 0}, {x: 11000, y: 0}, {x: 11000, y: 3000}, {x: 9000, y: 5000}, {x: 6000, y: 5000}];
  final first = Authoring.room(Authoring.template("Empty").unwrap(), "10", 0, 0, 5000, 4000).unwrap();
  final live = LiveModel(first.building);
  final before = live.exportIfc();
  final both = Authoring.polygonRoom(first, "10", outline).unwrap();
  final plan = Authoring.wall(both, "10", {x: 8000, y: 0, ex: 8000, ey: 5000}, "e1").unwrap();
  live.apply(plan.building);
  final level = plan.levels[0];
  function volume(id:String):Float return live.element(id).shape().volume();
  function near(id:String, expected:Float):Void {
    final found = volume(id);
    Expect.that(Math.abs(found - expected) < 1, '#$id is $found mm³ instead of $expected');
  }
  for (part in level.polygons[0].parts) near(part.id, part.volume());
  for (wall in level.walls) near(wall.id, wall.span() * wall.assembly.thickness * level.clearHeight);
  near(level.slabs[0].id, 5000.0 * 4000 * 200);
  Expect.that(live.undo() && live.exportIfc() == before);
  live.close();

  for (settings in [
    "stripWidth = 600mm stripDepth = 300mm",
    "raftThickness = 250mm raftProjection = 200mm raftEdgeWidth = 600mm raftEdgeDrop = 300mm"
  ]) {
    final founded = groundSetting(both, settings);
    final solid = LiveModel(founded.building);
    final strip = founded.building.foundation;
    final raft = founded.building.raft;
    final id = strip?.id ?? raft?.id ?? "";
    final expected = strip?.volume() ?? raft?.volume() ?? 0;
    final found = solid.element(id).shape().volume();
    Expect.that(expected > 0 && Math.abs(found - expected) < 1, '#$id is $found mm³ instead of $expected');
    solid.close();
  }
}

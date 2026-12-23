import archkit.Authoring;
import archkit.Plan;
import archkit.WallDraft;
import std.test.Expect;

function base():Plan {
  return Authoring.wall(Authoring.template("Empty").unwrap(), "10", 0, 0, 5000, 0, "e1").unwrap();
}

@:test function parallelWall():Void {
  final plan = base(), level = plan.levels[0], source = level.walls[0];
  for (side in [-1, 1]) {
    final draft = new WallDraft(level, source, "Offset", 2000, 2000, side * 100, 10, 1250);
    final result = draft.apply(plan).unwrap();
    final wall = result.levels[0].walls[1];
    Expect.that(wall.y == side * 1250 && wall.length == source.length && wall.assembly.id == source.assembly.id);
    Expect.that(wall.id != source.id && draft.lines[0].y == wall.y);
  }
  Expect.that(new WallDraft(level, source, "Offset", 0, 0, 12, 10, 0).apply(plan).isErr());
  Expect.that(new WallDraft(level, source, "Offset", 0, 0, 0, 10, 150).apply(plan).isErr());
}

@:test function trimToCrossing():Void {
  final plan = Authoring.wall(base(), "10", 3000, 0, 3000, 2000, "e1").unwrap();
  final level = plan.levels[0], source = level.walls[0];
  for (side in [1000, 4000]) {
    final draft = new WallDraft(level, source, "Trim", side, 3000, 1200, 10, 0);
    final walls = draft.apply(plan).unwrap().levels[0].walls;
    Expect.equal(walls[0].x, side == 1000 ? 3000 : 0);
    Expect.equal(walls[0].endX(), side == 1000 ? 5000 : 3000);
    Expect.that(walls[1].length == 2000 && walls[1].x == 3000);
  }
  Expect.that(new WallDraft(level, source, "Trim", 4000, 1000, 0, 10, 0).apply(plan).isErr());
}

@:test function extendToBoundary():Void {
  for (target in [-1000, 6200]) {
    final plan = Authoring.wall(base(), "10", target, -800, target, 1200, "e1").unwrap();
    final level = plan.levels[0], source = level.walls[0];
    final draft = new WallDraft(level, source, "Extend", 2500, target, 900, 10, 0);
    final walls = draft.apply(plan).unwrap().levels[0].walls;
    Expect.equal(walls[0].x, target < 0 ? target : 0);
    Expect.equal(walls[0].endX(), target > 0 ? target : 5000);
    Expect.equal(walls[1].length, 2000);
  }
  final short = Authoring.wall(base(), "10", 6500, 1000, 6500, 2000, "e1").unwrap();
  final level = short.levels[0];
  Expect.that(new WallDraft(level, level.walls[0], "Extend", 0, 6500, 1700, 10, 0).apply(short).isErr());
}

@:test function joinCornersAndSeams():Void {
  final plan = Authoring.wall(base(), "10", 6000, 1000, 6000, 4000, "e1").unwrap();
  final level = plan.levels[0], source = level.walls[0];
  final draft = new WallDraft(level, source, "Join", 3000, 6000, 3000, 10, 0);
  final joined = draft.apply(plan).unwrap();
  final walls = joined.levels[0].walls;
  Expect.that(draft.lines.length == 2 && walls[0].endX() == 6000 && walls[1].y == 0);
  Expect.that(source.length == 5000 && level.walls[1].y == 1000);
  final seam = Authoring.wall(base(), "10", 5000, 0, 8000, 0, "e1").unwrap();
  final floor = seam.levels[0];
  final merged = new WallDraft(floor, floor.walls[0], "Join", 2000, 7000, 0, 10, 0).apply(seam).unwrap();
  Expect.that(merged.levels[0].walls.length == 1 && merged.levels[0].walls[0].length == 8000);
}

@:test function objectTargets():Void {
  final plan = Authoring.wall(base(), "10", 3125, 0, 3125, 2100, "e1").unwrap();
  final level = plan.levels[0];
  final hit = archkit.ObjectSnap.pick(level, 3122, 3, 1);
  Expect.that(hit != null && hit.label == "Intersection" && hit.x == 3125 && hit.y == 0);
  Expect.that(archkit.ObjectSnap.pick(level, 3122, 3, 2) == null);
  Expect.equal(archkit.ObjectSnap.pick(level, 2499, 1, 1)?.label ?? "", "Midpoint");
  Expect.equal(archkit.ObjectSnap.pick(level, 5002, 1, 1)?.label ?? "", "Endpoint");
  final foot = archkit.ObjectSnap.pick(level, 1232, 2, 1, {x: 1235, y: 1000});
  Expect.that(foot != null && foot.x == 1235 && foot.y == 0 && foot.label == "Perpendicular");
  Expect.that(archkit.ObjectSnap.pick(level, 5200, 0, 1, {x: 5200, y: 1000}) == null);
  final group = new archkit.TransformSnap(level, [level.walls[0].id], true, "");
  Expect.equal(group.pick(3124, 1, 1, true).label, "Intersection");
  Expect.that(new archkit.TransformSnap(level, [level.walls[0].id], false, "").pick(3124, 1, 1, true).label
    != "Intersection");
}

@:test function diagonalFoot():Void {
  final level = Plan.load(Embed.text("../../examples/polygon-room.hxd")).unwrap().levels[0];
  final hit = archkit.PolygonSnap.pick(level, 6202, 3799, 1, 100, [{x: 7200, y: 4800}]);
  Expect.that(hit.x == 6200 && hit.y == 3800 && hit.label == "Perpendicular");
  Expect.equal(archkit.PolygonSnap.pick(level, 6202, 3799, 1, 100, [{x: 7201, y: 4800}]).label, "Wall");
}

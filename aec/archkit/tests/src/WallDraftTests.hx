import archkit.Authoring;
import archkit.Plan;
import archkit.WallDraft;
import std.test.Expect;

function base():Plan {
  return Authoring.wall(Authoring.template("Empty").unwrap(), "10", 0, 0, 5000, 0, "e1").unwrap();
}

@:test function parallelWall():Void {
  final plan = base();
  final level = plan.levels[0];
  final source = level.walls[0];
  for (side in [-1, 1]) {
    final draft = WallDraft(level, source, "Offset", 2000, 2000, side * 100, 10, 1250);
    final result = draft.apply(plan).unwrap();
    final wall = result.levels[0].walls[1];
    Expect.that(wall.y == side * 1250 && wall.length == source.length && wall.assembly.id == source.assembly.id);
    Expect.that(wall.id != source.id && draft.lines[0].y == wall.y);
  }
  Expect.that(WallDraft(level, source, "Offset", 0, 0, 12, 10, 0).apply(plan).isErr());
  Expect.that(WallDraft(level, source, "Offset", 0, 0, 0, 10, 150).apply(plan).isErr());
}

@:test function trimToCrossing():Void {
  final plan = Authoring.wall(base(), "10", 3000, 0, 3000, 2000, "e1").unwrap();
  final level = plan.levels[0];
  final source = level.walls[0];
  for (side in [1000, 4000]) {
    final draft = WallDraft(level, source, "Trim", side, 3000, 1200, 10, 0);
    final walls = draft.apply(plan).unwrap().levels[0].walls;
    Expect.equal(walls[0].x, side == 1000 ? 3000 : 0);
    Expect.equal(walls[0].endX(), side == 1000 ? 5000 : 3000);
    Expect.that(walls[1].length == 2000 && walls[1].x == 3000);
  }
  Expect.that(WallDraft(level, source, "Trim", 4000, 1000, 0, 10, 0).apply(plan).isErr());
}

@:test function extendToBoundary():Void {
  for (target in [-1000, 6200]) {
    final plan = Authoring.wall(base(), "10", target, -800, target, 1200, "e1").unwrap();
    final level = plan.levels[0];
    final source = level.walls[0];
    final draft = WallDraft(level, source, "Extend", 2500, target, 900, 10, 0);
    final walls = draft.apply(plan).unwrap().levels[0].walls;
    Expect.equal(walls[0].x, target < 0 ? target : 0);
    Expect.equal(walls[0].endX(), target > 0 ? target : 5000);
    Expect.equal(walls[1].length, 2000);
  }
  final short = Authoring.wall(base(), "10", 6500, 1000, 6500, 2000, "e1").unwrap();
  final level = short.levels[0];
  Expect.that(WallDraft(level, level.walls[0], "Extend", 0, 6500, 1700, 10, 0).apply(short).isErr());
}

@:test function joinCornersAndSeams():Void {
  final plan = Authoring.wall(base(), "10", 6000, 1000, 6000, 4000, "e1").unwrap();
  final level = plan.levels[0];
  final source = level.walls[0];
  final draft = WallDraft(level, source, "Join", 3000, 6000, 3000, 10, 0);
  final joined = draft.apply(plan).unwrap();
  final walls = joined.levels[0].walls;
  Expect.that(draft.lines.length == 2 && walls[0].endX() == 6000 && walls[1].y == 0);
  Expect.that(source.length == 5000 && level.walls[1].y == 1000);
  final seam = Authoring.wall(base(), "10", 5000, 0, 8000, 0, "e1").unwrap();
  final floor = seam.levels[0];
  final merged = WallDraft(floor, floor.walls[0], "Join", 2000, 7000, 0, 10, 0).apply(seam).unwrap();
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
  final group = archkit.TransformSnap(level, [level.walls[0].id], true, "");
  Expect.equal(group.pick(3124, 1, 1, true).label, "Intersection");
  Expect.that(archkit.TransformSnap(level, [level.walls[0].id], false, "").pick(3124, 1, 1, true).label
    != "Intersection");
}

@:test function diagonalFoot():Void {
  final level = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap().levels[0];
  final hit = archkit.PolygonSnap.pick(level, 6202, 3799, 1, 100, [{x: 7200, y: 4800}]);
  Expect.that(hit.x == 6200 && hit.y == 3800 && hit.label == "Perpendicular");
  Expect.equal(archkit.PolygonSnap.pick(level, 6202, 3799, 1, 100, [{x: 7201, y: 4800}]).label, "Wall");
}

@:test function temporaryWallDimensions():Void {
  var plan = base();
  for (y in [-2000, 3000, 5000]) plan = Authoring.wall(plan, "10", 1000, y, 6000, y, "e1").unwrap();
  plan = Authoring.wall(plan, "10", 7000, 1000, 8000, 1000, "e1").unwrap();
  final level = plan.levels[0];
  final wall = level.walls[0];
  final gaps = archkit.WallMeasure.find(level, wall, null, 300);
  Expect.equal(gaps.length, 2);
  Expect.that(gaps[0].distance(300) == 2300 && gaps[0].across == 3000);
  Expect.equal(gaps[1].distance(300), 2700.0);
  Expect.that(gaps[0].offset(0, "2.5m") == 500 && gaps[1].offset(0, "2500mm") == 500);
  Expect.that(gaps[1].offset(0, "-200") == null && gaps[0].offset(0, "0") == null);
  final moved = archkit.WallEdit.move(plan, wall.id, 500).unwrap().levels[0];
  Expect.equal(moved.walls[0].y, 500);
  Expect.equal(wall.y, 0);
  Expect.equal(archkit.WallMeasure.find(level, wall, null, 3500)[0].reference, 3000);
  for (end in [true, false]) {
    final measure = archkit.WallMeasure.find(level, wall, end, 0)[0];
    final origin = end ? 5000 : 0;
    final delta = measure.offset(origin, "4m");
    Expect.that(delta == (end ? -1000 : 1000));
    final resized = archkit.WallEdit.resize(plan, wall.id, end, origin + Math.round(delta ?? 0)).unwrap();
    Expect.equal(resized.levels[0].walls[0].length, 4000);
  }
}

@:test function verticalWallDimension():Void {
  final one = Authoring.wall(Authoring.template("Empty").unwrap(), "10", -500, 200, -500, 4200, "e1").unwrap();
  final level = Authoring.wall(one, "10", 2000, 400, 2000, 2400, "e1").unwrap().levels[0];
  final gap = archkit.WallMeasure.find(level, level.walls[0], null, -500)[0];
  Expect.that(gap.across == 1400 && gap.distance(-500) == 2500 && gap.offset(-500, "3m") == -500);
}

@:test function persistentWallChain():Void {
  final plan = base();
  final id = plan.levels[0].walls[0].id;
  final pinned = archkit.WallDimensions.set(plan, "10", id, true).unwrap();
  final saved = Plan.load(pinned.binding.document.source).unwrap();
  Expect.that(archkit.WallDimensions.set(saved, "10", id, true).unwrap() == saved);
  final longer = archkit.WallEdit.resize(saved, id, true, 6000).unwrap();
  final cut = Authoring.opening(longer, id, "window", 1000, 900, 1200, 900).unwrap();
  Expect.equal(cut.levels[0].walls[0].length, 6000);
  Expect.equal(archkit.WallDimensions.targets(cut, "10").join(","), id);
  final cleared = archkit.WallDimensions.set(cut, "10", id, false).unwrap();
  Expect.equal(archkit.WallDimensions.targets(cleared, "10").length, 0);
  Expect.equal(cleared.levels[0].walls[0].openings.length, 1);
  Expect.equal(archkit.WallDimensions.targets(Authoring.remove(cut, id).unwrap(), "10").length, 0);
  Expect.that(archkit.WallDimensions.set(plan, "10", "missing", true).isErr());
}

@:test function dimensionPlacement():Void {
  final plan = base();
  final id = plan.levels[0].walls[0].id;
  Expect.that(archkit.WallDimensions.move(plan, "10", id, 1000).isErr());
  final pinned = archkit.WallDimensions.set(plan, "10", id, true).unwrap();
  Expect.that(archkit.WallDimensions.move(pinned, "10", id, 0).unwrap() == pinned);
  final moved = archkit.WallDimensions.move(pinned, "10", id, -1250).unwrap();
  final saved = Plan.load(moved.binding.document.source).unwrap();
  Expect.equal(saved.binding.value.level[0].dimension[0].offset.amount, -1250.0);
  Expect.equal(saved.levels[0].walls[0].length, 5000);
  Expect.equal(saved.levels[0].walls[0].y, 0);
  final flipped = archkit.WallDimensions.move(saved, "10", id, 900).unwrap();
  Expect.equal(flipped.binding.value.level[0].dimension[0].offset.amount, 900.0);
  final reset = archkit.WallDimensions.move(flipped, "10", id, 0).unwrap();
  Expect.equal(reset.binding.value.level[0].dimension[0].offset.amount, 0.0);
}

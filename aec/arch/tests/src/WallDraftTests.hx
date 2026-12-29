import materia.arch.Authoring;
import materia.arch.Plan;
import materia.arch.WallDraft;
import std.test.Expect;

function base():Plan {
  return Authoring.wall(Authoring.template("Empty").unwrap(), "10", {x: 0, y: 0, ex: 5000, ey: 0}, "e1").unwrap();
}

@:test function parallelWall():Void {
  final plan = base();
  final level = plan.levels[0];
  final source = level.walls[0];
  for (side in [-1, 1]) {
    final draft = WallDraft(level, source, "Offset", {
      along: 2000,
      x: 2000,
      y: side * 100,
      tolerance: 10,
      distance: 1250
    });
    final result = draft.apply(plan).unwrap();
    final wall = result.levels[0].walls[1];
    Expect.that(wall.y == side * 1250 && wall.length == source.length && wall.assembly.id == source.assembly.id);
    Expect.that(wall.id != source.id && draft.lines[0].y == wall.y);
  }
  Expect.that(WallDraft(level, source, "Offset",
    {along: 0, x: 0, y: 12, tolerance: 10, distance: 0}).apply(plan).isErr());
  Expect.that(WallDraft(level, source, "Offset",
    {along: 0, x: 0, y: 0, tolerance: 10, distance: 150}).apply(plan).isErr());
}

@:test function trimToCrossing():Void {
  final plan = Authoring.wall(base(), "10", {x: 3000, y: 0, ex: 3000, ey: 2000}, "e1").unwrap();
  final level = plan.levels[0];
  final source = level.walls[0];
  for (side in [1000, 4000]) {
    final draft = WallDraft(level, source, "Trim", {along: side, x: 3000, y: 1200, tolerance: 10, distance: 0});
    final walls = draft.apply(plan).unwrap().levels[0].walls;
    Expect.equal(walls[0].x, side == 1000 ? 3000 : 0);
    Expect.equal(walls[0].endX(), side == 1000 ? 5000 : 3000);
    Expect.that(walls[1].length == 2000 && walls[1].x == 3000);
  }
  Expect.that(WallDraft(level, source, "Trim",
    {along: 4000, x: 1000, y: 0, tolerance: 10, distance: 0}).apply(plan).isErr());
}

@:test function extendToBoundary():Void {
  for (target in [-1000, 6200]) {
    final plan = Authoring.wall(base(), "10", {x: target, y: -800, ex: target, ey: 1200}, "e1").unwrap();
    final level = plan.levels[0];
    final source = level.walls[0];
    final draft = WallDraft(level, source, "Extend", {along: 2500, x: target, y: 900, tolerance: 10, distance: 0});
    final walls = draft.apply(plan).unwrap().levels[0].walls;
    Expect.equal(walls[0].x, target < 0 ? target : 0);
    Expect.equal(walls[0].endX(), target > 0 ? target : 5000);
    Expect.equal(walls[1].length, 2000);
  }
  final short = Authoring.wall(base(), "10", {x: 6500, y: 1000, ex: 6500, ey: 2000}, "e1").unwrap();
  final level = short.levels[0];
  Expect.that(WallDraft(level, level.walls[0], "Extend",
    {along: 0, x: 6500, y: 1700, tolerance: 10, distance: 0}).apply(short).isErr());
}

@:test function joinCornersAndSeams():Void {
  final plan = Authoring.wall(base(), "10", {x: 6000, y: 1000, ex: 6000, ey: 4000}, "e1").unwrap();
  final level = plan.levels[0];
  final source = level.walls[0];
  final draft = WallDraft(level, source, "Join", {along: 3000, x: 6000, y: 3000, tolerance: 10, distance: 0});
  final joined = draft.apply(plan).unwrap();
  final walls = joined.levels[0].walls;
  Expect.that(draft.lines.length == 2 && walls[0].endX() == 6000 && walls[1].y == 0);
  Expect.that(source.length == 5000 && level.walls[1].y == 1000);
  final seam = Authoring.wall(base(), "10", {x: 5000, y: 0, ex: 8000, ey: 0}, "e1").unwrap();
  final floor = seam.levels[0];
  final merged = WallDraft(floor, floor.walls[0], "Join",
    {along: 2000, x: 7000, y: 0, tolerance: 10, distance: 0}).apply(seam).unwrap();
  Expect.that(merged.levels[0].walls.length == 1 && merged.levels[0].walls[0].length == 8000);
}

@:test function objectTargets():Void {
  final plan = Authoring.wall(base(), "10", {x: 3125, y: 0, ex: 3125, ey: 2100}, "e1").unwrap();
  final level = plan.levels[0];
  final hit = materia.arch.ObjectSnap.pick(level, 3122, 3, 1);
  Expect.that(hit != null && hit.label == "Intersection" && hit.x == 3125 && hit.y == 0);
  Expect.that(materia.arch.ObjectSnap.pick(level, 3122, 3, 2) == null);
  Expect.equal(materia.arch.ObjectSnap.pick(level, 2499, 1, 1)?.label ?? "", "Midpoint");
  Expect.equal(materia.arch.ObjectSnap.pick(level, 5002, 1, 1)?.label ?? "", "Endpoint");
  final foot = materia.arch.ObjectSnap.pick(level, 1232, 2, 1, {x: 1235, y: 1000});
  Expect.that(foot != null && foot.x == 1235 && foot.y == 0 && foot.label == "Perpendicular");
  Expect.that(materia.arch.ObjectSnap.pick(level, 5200, 0, 1, {x: 5200, y: 1000}) == null);
  final group = materia.arch.TransformSnap(level, [level.walls[0].id], true, "");
  Expect.equal(group.pick(3124, 1, 1, true).label, "Intersection");
  Expect.that(materia.arch.TransformSnap(level, [level.walls[0].id], false, "").pick(3124, 1, 1, true).label
    != "Intersection");
}

@:test function diagonalFoot():Void {
  final level = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap().levels[0];
  final hit = materia.arch.PolygonSnap.pick(level, 6202, 3799, 1, 100, {draft: [{x: 7200, y: 4800}]});
  Expect.that(hit.x == 6200 && hit.y == 3800 && hit.label == "Perpendicular");
  Expect.equal(materia.arch.PolygonSnap.pick(level, 6202, 3799, 1, 100, {draft: [{x: 7201, y: 4800}]}).label, "Wall");
}

@:test function temporaryWallDimensions():Void {
  var plan = base();
  for (y in [-2000, 3000, 5000]) plan = Authoring.wall(plan, "10", {x: 1000, y: y, ex: 6000, ey: y}, "e1").unwrap();
  plan = Authoring.wall(plan, "10", {x: 7000, y: 1000, ex: 8000, ey: 1000}, "e1").unwrap();
  final level = plan.levels[0];
  final wall = level.walls[0];
  final gaps = materia.arch.WallMeasure.find(level, wall, null, 300);
  Expect.equal(gaps.length, 2);
  Expect.that(gaps[0].distance(300) == 2300 && gaps[0].across == 3000);
  Expect.equal(gaps[1].distance(300), 2700.0);
  Expect.that(gaps[0].offset(0, "2.5m") == 500 && gaps[1].offset(0, "2500mm") == 500);
  Expect.that(gaps[1].offset(0, "-200") == null && gaps[0].offset(0, "0") == null);
  final moved = materia.arch.WallEdit.move(plan, wall.id, 500).unwrap().levels[0];
  Expect.equal(moved.walls[0].y, 500);
  Expect.equal(wall.y, 0);
  Expect.equal(materia.arch.WallMeasure.find(level, wall, null, 3500)[0].reference, 3000);
  for (end in [true, false]) {
    final measure = materia.arch.WallMeasure.find(level, wall, end, 0)[0];
    final origin = end ? 5000 : 0;
    final delta = measure.offset(origin, "4m");
    Expect.that(delta == (end ? -1000 : 1000));
    final resized = materia.arch.WallEdit.resize(plan, wall.id, end, origin + Math.round(delta ?? 0)).unwrap();
    Expect.equal(resized.levels[0].walls[0].length, 4000);
  }
}

@:test function verticalWallDimension():Void {
  final one = Authoring.wall(Authoring.template("Empty").unwrap(), "10", {x: -500, y: 200, ex: -500, ey: 4200},
    "e1").unwrap();
  final level = Authoring.wall(one, "10", {x: 2000, y: 400, ex: 2000, ey: 2400}, "e1").unwrap().levels[0];
  final gap = materia.arch.WallMeasure.find(level, level.walls[0], null, -500)[0];
  Expect.that(gap.across == 1400 && gap.distance(-500) == 2500 && gap.offset(-500, "3m") == -500);
}

@:test function persistentWallChain():Void {
  final plan = base();
  final id = plan.levels[0].walls[0].id;
  final pinned = materia.arch.WallDimensions.set(plan, "10", id, true).unwrap();
  final saved = Plan.load(pinned.binding.document.source).unwrap();
  Expect.that(materia.arch.WallDimensions.set(saved, "10", id, true).unwrap() == saved);
  final longer = materia.arch.WallEdit.resize(saved, id, true, 6000).unwrap();
  final cut = Authoring.opening(longer, id, "window", 1000, 900, 1200, 900).unwrap();
  Expect.equal(cut.levels[0].walls[0].length, 6000);
  Expect.equal(materia.arch.WallDimensions.targets(cut, "10").join(","), id);
  final cleared = materia.arch.WallDimensions.set(cut, "10", id, false).unwrap();
  Expect.equal(materia.arch.WallDimensions.targets(cleared, "10").length, 0);
  Expect.equal(cleared.levels[0].walls[0].openings.length, 1);
  Expect.equal(materia.arch.WallDimensions.targets(Authoring.remove(cut, id).unwrap(), "10").length, 0);
  Expect.that(materia.arch.WallDimensions.set(plan, "10", "missing", true).isErr());
}

@:test function dimensionPlacement():Void {
  final plan = base();
  final id = plan.levels[0].walls[0].id;
  Expect.that(materia.arch.WallDimensions.move(plan, "10", id, 1000).isErr());
  final pinned = materia.arch.WallDimensions.set(plan, "10", id, true).unwrap();
  Expect.that(materia.arch.WallDimensions.move(pinned, "10", id, 0).unwrap() == pinned);
  final moved = materia.arch.WallDimensions.move(pinned, "10", id, -1250).unwrap();
  final saved = Plan.load(moved.binding.document.source).unwrap();
  Expect.equal(saved.binding.value.level[0].dimension[0].offset.amount, -1250.0);
  Expect.equal(saved.levels[0].walls[0].length, 5000);
  Expect.equal(saved.levels[0].walls[0].y, 0);
  final flipped = materia.arch.WallDimensions.move(saved, "10", id, 900).unwrap();
  Expect.equal(flipped.binding.value.level[0].dimension[0].offset.amount, 900.0);
  final reset = materia.arch.WallDimensions.move(flipped, "10", id, 0).unwrap();
  Expect.equal(reset.binding.value.level[0].dimension[0].offset.amount, 0.0);
}

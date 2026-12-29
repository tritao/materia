import materia.arch.Plan;
import materia.arch.PlanDrawing;
import std.test.Expect;

@:test function polygonRoom():Void {
  final source = Embed.text("../../examples/polygon-room.hxon");
  final plan = Plan.load(source).unwrap();
  final level = plan.levels[0];
  final room = level.polygons[0];
  Expect.equal(plan.areaM2(), 33.0);
  final schedule = materia.arch.RoomSchedule(plan, materia.arch.RoomSchedule.RoomQuery());
  Expect.equal(schedule.total.usable, plan.usableAreaM2());
  Expect.equal(schedule.count, 1);
  Expect.that(plan.usableAreaM2() > 30 && plan.usableAreaM2() < 31);
  Expect.equal(PlanDrawing.element(level, 6000, 4000, 0) ?? "", "b3");
  Expect.equal(PlanDrawing.element(level, 2000, 3000, 0) ?? "", "a1");
  Expect.that(PlanDrawing.element(level, 6900, 4900, 0) == null);
  Expect.equal(room.parts.length, 6);
  final cut = materia.bim.core.Orthographic(plan.building, Cut(true, 4000));
  Expect.equal(cut.pick(6000, 1500) ?? "", "b3");
  Expect.equal(cut.pick(5000, -100) ?? "", "a1");
  Expect.that(cut.pick(6500, -100) == null);
  final moved = plan.setLength("b4", "x", 4000).unwrap();
  Expect.equal(moved.areaM2(), 32.0);
  Expect.equal(moved.levels[0].polygons[0].parts[3].id, "b3");
  Expect.that(plan.setLength("b4", "y", -1000).isErr());
  Expect.that(plan.setLength("a1", "thickness", 10000).isErr());
  Expect.that(Plan.load(source.replace("x = 7m y = 3m", "x = 7m y = 0m")).isErr());
}

@:test function sketchPolygon():Void {
  final empty = materia.arch.Authoring.template("Empty").unwrap();
  final points = [
    {x: 0, y: 0},
    {x: 5000, y: 0},
    {x: 5000, y: 2000},
    {x: 2500, y: 2000},
    {x: 2500, y: 4000},
    {x: 0, y: 4000}
  ];
  final plan = materia.arch.Authoring.polygonRoom(empty, "10", points).unwrap();
  final a = plan.levels[0].polygons[0];
  Expect.equal(a.areaM2, 15.0);
  Expect.that(PlanDrawing.element(plan.levels[0], 4000, 3000, 0) == null);
  Expect.that(materia.arch.Authoring.polygonRoom(plan, "10", points).isErr());
  final copy = materia.arch.Authoring.storey(plan, "10", true).unwrap();
  Expect.equal(copy.areaM2(), 30.0);
  Expect.that(copy.levels[1].polygons[0].id != a.id);
  Expect.equal(materia.arch.Authoring.remove(plan, a.id).unwrap().areaM2(), 0.0);
  points.reverse();
  final b = materia.arch.Authoring.polygonRoom(empty, "10", points).unwrap().levels[0].polygons[0];
  Expect.equal(b.areaM2, a.areaM2);
  Expect.equal(b.usableM2, a.usableM2);
  Expect.that(materia.arch.Authoring.polygonRoom(empty, "10", points.slice(0, 2)).isErr());
}

@:test function sharedWall():Void {
  final source = Embed.text("../../examples/shared-angled-wall.hxon");
  final plan = Plan.load(source).unwrap();
  final rooms = plan.levels[0].polygons;
  Expect.equal(rooms[0].parts.length + rooms[1].parts.length, 9);
  Expect.equal(plan.areaM2(), 47.5);
  Expect.equal(plan.levels[0].openingHosts().length, 7);
  final doors = materia.arch.OpeningSchedule(plan, materia.arch.OpeningSchedule.OpeningQuery("doors"));
  Expect.equal(doors.count, 2);
  Expect.equal(doors.lines[1].wall, "b2");
  Expect.that(materia.arch.Preview.svg(plan).contains(">W01<"));
  final divider = rooms[0].parts[2];
  final section = materia.bim.core.Orthographic(plan.building, Cut(true, 2000));
  Expect.equal(section.pick(4600, 1500) ?? "", "d2");
  Expect.equal(section.pick(9600, 1500) ?? "", "d3");
  Expect.equal(section.pick(9600, 500) ?? "", "c2");
  Expect.equal(divider.openings[0].along, 1700);
  final rotated = plan.setLength("b2", "x", 5500).unwrap();
  Expect.equal(rotated.levels[0].polygons[1].corners[0].x, 5500.0);
  Expect.equal(rotated.levels[0].polygons[0].parts[2].openings[0].along, 1700);
  Expect.equal(PlanDrawing.element(plan.levels[0], 4600, 2000, 0) ?? "", "d2");
  Expect.equal(PlanDrawing.element(plan.levels[0], 9600, 2000, 0) ?? "", "d3");
  Expect.equal(plan.openingTag("d2"), "D02");
  Expect.that(plan.setLength("d2", "along", 4100).isErr());
  Expect.that(materia.arch.Authoring.opening(plan, "b2", "door", 1800, 900, 2100).isErr());
  Expect.that(materia.arch.Authoring.opening(plan, "c4", "window", 1400, 900, 1200, 900).isErr());
  final second = materia.arch.Authoring.storey(plan, "10", true).unwrap();
  Expect.equal(second.levels[1].polygons[0].parts[2].openings.length, 1);
  final single = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final glazed = materia.arch.Authoring.opening(single, "b3", "window", 500, 1200, 1200, 900).unwrap();
  final moved = glazed.setLength("b4", "x", 4000).unwrap();
  Expect.equal(moved.levels[0].polygons[0].parts[3].openings[0].along, 500);
}

@:test function polygonNetwork():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final level = plan.levels[0];
  Expect.equal(plan.areaM2(), 84.5);
  Expect.equal(level.openingHosts().length, 12);
  var slab = 0.0;
  var covered = 0.0;
  for (room in level.polygons) {
    covered += room.usableM2 * 1000000;
    for (part in room.parts) {
      final area = Math.abs(materia.bim.core.PolygonRoom.area(part.path));
      if (part.floor) slab += area;
      else covered += area;
    }
  }
  Expect.that(Math.abs(slab - 88640000) < 0.01);
  Expect.that(Math.abs(slab - covered) < 0.01);
  Expect.equal(PlanDrawing.element(level, 5000, 1600, 0) ?? "", "d2");
  Expect.equal(PlanDrawing.element(level, 5000, 5100, 0) ?? "", "d3");
  Expect.that(plan.setLength("d2", "along", 3000).isErr());
  final snap = PlanDrawing.polygonSnap(level, 8000, 3010, 100);
  Expect.that(snap != null && snap.x == 8000 && snap.y == 3000);
  Expect.that(PlanDrawing.polygonSnap(level, 8000, 3200, 100) == null);
  final moved = plan.setLength("c4", "y", 3800).unwrap();
  Expect.equal(moved.levels[0].polygons[2].corners[0].y, 3800.0);
  Expect.that(materia.arch.Authoring.polygonRoom(plan, "10",
    [{x: 500, y: 500}, {x: 3500, y: 500}, {x: 1500, y: 2500}]).isErr());
}

@:test function partialWallOwnership():Void {
  final empty = materia.arch.Authoring.template("Empty").unwrap();
  final short = materia.arch.Authoring.polygonRoom(empty, "10", [
    {x: 2000, y: 0},
    {x: 2000, y: -3000},
    {x: 5000, y: -3000},
    {x: 5000, y: 0}
  ]).unwrap();
  final long = [{x: 0, y: 0}, {x: 0, y: 4000}, {x: 7000, y: 4000}, {x: 7000, y: 0}];
  final joined = materia.arch.Authoring.polygonRoom(short, "10", long).unwrap();
  final parts = joined.levels[0].polygons[1].parts;
  Expect.equal(parts.length, 6);
  Expect.equal(parts[4].start.id, parts[5].start.id);
  final glazed = materia.arch.Authoring.opening(joined, parts[5].id, "window", 5400, 900, 1200, 900).unwrap();
  Expect.equal(glazed.levels[0].polygons[1].parts[5].openings.length, 1);
  final mid = [for (p in long) {x: p.x, y: p.y + 150}];
  Expect.that(materia.arch.Authoring.polygonRoom(short, "10", mid).isErr());
  final far = [for (p in long) {x: p.x, y: p.y + 450}];
  Expect.that(materia.arch.Authoring.polygonRoom(short, "10", far).isOk());
}

@:test function rotatePolygonHost():Void {
  final source = Embed.text("../../examples/polygon-network.hxon");
  final base = Plan.load(source).unwrap();
  final rotated = base.setLength("b2", "x", 5600).unwrap();
  final saved = Plan.load(rotated.binding.document.source).unwrap();
  final rooms = saved.levels[0].polygons;
  Expect.equal(rooms[1].corners[0].x, 5600.0);
  Expect.equal(rooms[1].corners[3].x, 5300.0);
  Expect.equal(rooms[2].corners[0].x, 5300.0);
  Expect.equal(rooms[0].parts[2].openings[0].id, "d2");
  Expect.equal(rooms[0].parts[2].openings[0].along, 1200);
  Expect.equal(rooms[0].parts[2].openings[1].along, 4700);
  final slide = saved.setLength("e1", "y", 4200).unwrap();
  Expect.equal(slide.levels[0].polygons[1].corners[3].x, 5240.0);
  Expect.equal(slide.levels[0].polygons[2].corners[0].y, 4200.0);
  final rear = base.setLength("b3", "y", 7500).unwrap();
  Expect.equal(rear.levels[0].polygons[3].corners[0].y, 7100.0);
  Expect.equal(rear.levels[0].polygons[3].corners[1].y, 7400.0);
  Expect.equal(rear.levels[0].polygons[1].corners[3].y, 3750.0);
  Expect.that(base.setLength("b2", "x", 5601).isErr());
  Expect.that(base.setLength("c4", "x", 5500).isErr());
  Expect.that(base.setLength("c4", "y", 1500).isErr());
  Expect.equal(base.binding.document.source, source);
  final locked = Plan.load(source.replace("x = 5m y = 3500mm", "x = 4m + 1m y = 3500mm")).unwrap();
  Expect.that(locked.setLength("b2", "x", 5600).isErr());
}

@:test function chainedPolygonJunctions():Void {
  final empty = materia.arch.Authoring.template("Empty").unwrap();
  final wing = materia.arch.Authoring.polygonRoom(empty, "10",
    [{x: 6000, y: 0}, {x: 10000, y: 0}, {x: 10000, y: 3000}, {x: 6000, y: 3000}]).unwrap();
  final extension = materia.arch.Authoring.polygonRoom(wing, "10",
    [{x: 6000, y: 3000}, {x: 6000, y: 4500}, {x: 8000, y: 4500}, {x: 8000, y: 3000}]).unwrap();
  final plan = materia.arch.Authoring.polygonRoom(extension, "10",
    [{x: 0, y: 0}, {x: 6000, y: 0}, {x: 6000, y: 6000}, {x: 0, y: 6000}]).unwrap();
  final end = plan.levels[0].polygons[2].corners[2].id;
  final moved = plan.setLength(end, "x", 6400).unwrap();
  final rooms = moved.levels[0].polygons;
  Expect.equal(rooms[0].corners[3].x, 6200.0);
  Expect.equal(rooms[1].corners[0].x, 6200.0);
  Expect.equal(rooms[1].corners[1].x, 6300.0);
  Expect.equal(rooms[1].corners[3].x, 8100.0);
  final restored = moved.setLength(end, "x", 6000).unwrap();
  Expect.equal(restored.binding.document.source, plan.binding.document.source);
}

@:test function polygonAngle():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final rotated = plan.setWallAngle("b2", 85).unwrap();
  final saved = Plan.load(rotated.binding.document.source).unwrap();
  final rooms = saved.levels[0].polygons;
  final wall = rooms[0].parts[2];
  Expect.equal(materia.arch.PolygonAngle(rooms[0], wall).shown(), 85.0);
  Expect.equal(wall.start.x, 5000.0);
  Expect.equal(wall.start.y, 0.0);
  Expect.that(Math.abs(wall.length() - 7000) <= 5);
  Expect.equal(rooms[1].corners[3].x, (wall.end.x + 5000) / 2);
  Expect.equal(rooms[2].corners[0].y, wall.end.y / 2);
  Expect.equal(wall.openings[0].along, 1200);
  Expect.equal(wall.openings[1].id, "d3");
  Expect.that(plan.setWallAngle("b2", 180).isErr());
  Expect.that(plan.setWallAngle("b2", 1).isErr());
  Expect.that(plan.setWallAngle("b2", Math.NaN).isErr());
  Expect.that(plan.setWallAngle("a1", 90).isErr());
  // At 85 degrees the divider would meet the host inside door D02.
  Expect.that(plan.setWallAngle("c3", 85).isErr());
  Expect.that(plan.setWallAngle("c3", 0.001).isErr());
  Expect.equal(plan.binding.document.source, Embed.text("../../examples/polygon-network.hxon"));
  final straight = plan.setWallAngle("c3", 90).unwrap();
  Expect.equal(straight.levels[0].polygons[1].corners[3].x, 5000.0);
  Expect.equal(straight.levels[0].polygons[1].corners[3].y, 2500.0);
}

@:test function reflexPolygonAngle():Void {
  final empty = materia.arch.Authoring.template("Empty").unwrap();
  final points = [
    {x: 0, y: 0},
    {x: 5000, y: 0},
    {x: 5000, y: 2000},
    {x: 2500, y: 2000},
    {x: 2500, y: 4000},
    {x: 0, y: 4000}
  ];
  for (i in 0...2) {
    final plan = materia.arch.Authoring.polygonRoom(empty, "10", points).unwrap();
    final room = plan.levels[0].polygons[0];
    final index = i == 0 ? 4 : 3;
    final part = room.parts[index];
    Expect.equal(materia.arch.PolygonAngle(room, part).shown(), 270.0);
    final moved = plan.setWallAngle(part.id, 260.5).unwrap().levels[0].polygons[0];
    Expect.equal(materia.arch.PolygonAngle(moved, moved.parts[index]).shown(), 260.5);
    Expect.equal(moved.corners[index - 1].x, 2500.0);
    Expect.equal(moved.corners[index - 1].y, 2000.0);
    points.reverse();
  }
}

@:test function persistentPolygonAngle():Void {
  final base = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final locked = base.lockWallAngle("b2", true).unwrap();
  final source = locked.binding.document.source;
  Expect.that(source.contains("angleLock = 90"));
  final plan = Plan.load(source).unwrap();
  Expect.equal(plan.angleLock("b2"), 90.0);
  Expect.that(plan.setWallAngle("b2", 85).isErr());
  Expect.that(plan.setLength("b3", "x", 5200).isErr());
  Expect.that(Plan.load(source.replace("angleLock = 90", "angleLock = 85")).isErr());
  Expect.equal(plan.binding.document.source, source);
  final shifted = plan.setLength("b2", "x", 5500).unwrap();
  final rooms = shifted.levels[0].polygons;
  Expect.equal(rooms[0].corners[2].x, 5500.0);
  Expect.equal(rooms[1].corners[3].x, 5500.0);
  Expect.equal(rooms[2].corners[0].x, 5500.0);
  Expect.equal(rooms[0].parts[2].openings[0].along, 1200);
  Expect.equal(shifted.angleLock("b2"), 90.0);
  final copied = materia.arch.Authoring.storey(shifted, "10", true).unwrap();
  Expect.equal(copied.angleLock(copied.levels[1].polygons[0].corners[1].id), 90.0);
  final unlocked = plan.lockWallAngle("b2", false).unwrap();
  Expect.that(!unlocked.binding.document.source.contains("angleLock"));
  Expect.that(unlocked.setWallAngle("b2", 85).isOk());
}

@:test function polygonLockChain():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final locked = plan.lockWallAngle("b2", true).unwrap().lockWallAngle("b3", true).unwrap();
  final moved = locked.setLength("b2", "x", 7500).unwrap();
  final room = moved.levels[0].polygons[0];
  Expect.equal(room.corners[2].x, 7500.0);
  Expect.equal(room.corners[3].x, 5500.0);
  Expect.equal(materia.arch.PolygonAngle(room, room.parts[3]).shown(), 135.0);
  final slide = locked.setLength("b4", "y", 5200).unwrap();
  Expect.equal(slide.levels[0].polygons[0].corners[3].x, 4800.0);
  final formula = Plan.load(locked.binding.document.source.replace("x = 7m y = 3m", "x = 6m + 1m y = 3m")).unwrap();
  Expect.that(formula.setLength("b2", "x", 7500).isErr());
}

@:test function lockedDivider():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final locked = plan.lockWallAngle("c3", true).unwrap();
  final changed = locked.setLength("c3", "y", 2800).unwrap();
  final studio = changed.levels[0].polygons[1];
  Expect.equal(materia.arch.PolygonAngle(studio, studio.parts[3]).shown(), 99.5);
  Expect.equal(studio.corners[3].x, 5000.0);
  Expect.that(studio.corners[3].y > 3790 && studio.corners[3].y < 3810);
  Expect.equal(changed.levels[0].polygons[2].corners[0].y, studio.corners[3].y);
  Expect.that(locked.setLength("c3", "y", 4000).isErr());
}

@:test function polygonWallLength():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final locked = plan.lockWallAngle("b2", true).unwrap();
  final longer = locked.setWallLength("b2", 7500).unwrap();
  final saved = Plan.load(longer.binding.document.source).unwrap();
  final rooms = saved.levels[0].polygons;
  final wall = rooms[0].parts[2];
  Expect.equal(wall.length(), 7500.0);
  Expect.equal(wall.start.x, 5000.0);
  Expect.equal(wall.start.y, 0.0);
  Expect.equal(wall.end.x, 5000.0);
  Expect.equal(saved.angleLock("b2"), 90.0);
  Expect.equal(rooms[1].corners[3].y, 3750.0);
  Expect.equal(rooms[2].corners[0].y, 3750.0);
  Expect.equal(rooms[3].corners[0].y, 7100.0);
  Expect.equal(wall.openings[1].along, 4700);
  for (n in [0.0, -100.0, 7500.1, 7501.0, 5100.0, Math.NaN])
    Expect.that(locked.setWallLength("b2", n).isErr());
  Expect.that(plan.setWallLength("a1", 6000).isErr());
  final angled = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final diagonal = angled.setWallLength("b3", 3500).unwrap().levels[0].polygons[0];
  Expect.equal(Math.round(diagonal.parts[3].length()), 3500);
  Expect.equal(materia.arch.PolygonAngle(diagonal, diagonal.parts[3]).shown(), 135.0);
}

@:test function resizeBranch():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final result = plan.setWallLength("c3", 6250).unwrap();
  final rooms = result.levels[0].polygons;
  Expect.equal(rooms[1].parts[3].length(), 6250.0);
  Expect.equal(rooms[1].corners[3].x, 5000.0);
  Expect.equal(rooms[1].corners[3].y, 4250.0);
  Expect.equal(rooms[2].corners[0].y, 4250.0);
  Expect.that(plan.setWallLength("c3", 5900).isErr());
  Expect.that(plan.setWallLength("c3", 9000).isErr());
  final locked = plan.lockWallAngle("c3", true).unwrap();
  final source = locked.binding.document.source;
  Expect.that(locked.setWallLength("c3", 6250).isErr());
  Expect.equal(locked.binding.document.source, source);
}

@:test function persistentPolygonLength():Void {
  final base = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final locked = base.lockWallLength("b2", true).unwrap();
  final source = locked.binding.document.source;
  Expect.that(source.contains("lengthLock = 7000mm"));
  final plan = Plan.load(source).unwrap();
  Expect.equal(plan.lengthLock("b2"), 7000.0);
  Expect.that(plan.setWallLength("b2", 7500).isErr());
  Expect.that(Plan.load(source.replace("lengthLock = 7000mm", "lengthLock = 7100mm")).isErr());
  Expect.that(Plan.load(source.replace("lengthLock = 7000mm", "lengthLock = -1mm")).isErr());
  final moved = plan.setLength("b2", "y", 500).unwrap();
  final rooms = moved.levels[0].polygons;
  Expect.equal(rooms[0].corners[2].y, 7500.0);
  Expect.equal(rooms[1].corners[3].y, 4000.0);
  Expect.equal(rooms[0].parts[2].openings[0].along, 1200);
  final fixed = plan.lockWallAngle("b2", true).unwrap();
  final shifted = fixed.setLength("b2", "x", 5500).unwrap();
  Expect.equal(shifted.levels[0].polygons[0].corners[2].x, 5500.0);
  Expect.equal(shifted.levels[0].polygons[0].parts[2].length(), 7000.0);
  Expect.that(fixed.setLength("b3", "y", 7500).isErr());
  final duplicate = materia.arch.Authoring.storey(shifted, "10", true).unwrap();
  final key = duplicate.levels[1].polygons[0].corners[1].id;
  Expect.equal(duplicate.lengthLock(key), 7000.0);
  Expect.equal(duplicate.angleLock(key), 90.0);
  final unlocked = fixed.lockWallLength("b2", false).unwrap();
  Expect.equal(unlocked.angleLock("b2"), 90.0);
  Expect.that(!unlocked.binding.document.source.contains("lengthLock"));
  Expect.that(unlocked.setWallLength("b2", 7500).isOk());
  Expect.equal(locked.binding.document.source, source);
}

@:test function lockedLengthRotation():Void {
  final base = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final locked = base.lockWallLength("b2", true).unwrap();
  final rotated = locked.setWallAngle("b2", 80).unwrap();
  final room = rotated.levels[0].polygons[0];
  Expect.equal(materia.arch.PolygonAngle(room, room.parts[2]).shown(), 80.0);
  Expect.equal(Math.round(room.parts[2].length()), 3000);
  final moved = locked.setLength("b3", "x", 5200).unwrap();
  Expect.equal(moved.levels[0].polygons[0].corners[2].y, 2400.0);
  Expect.that(locked.setLength("b3", "x", 3900).isErr());
  final diagonal = base.lockWallLength("b3", true).unwrap();
  Expect.equal(diagonal.lengthLock("b3"), 2828.0);
  final translated = diagonal.setLength("b3", "x", 7300).unwrap();
  Expect.equal(translated.levels[0].polygons[0].corners[3].x, 5300.0);
}

@:test function lockedBranchLength():Void {
  final base = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final locked = base.lockWallLength("c3", true).unwrap();
  final moved = locked.setLength("c3", "y", 2800).unwrap();
  final studio = moved.levels[0].polygons[1];
  Expect.equal(Math.round(studio.parts[3].length()), 6083);
  Expect.equal(studio.corners[3].x, 5000.0);
  Expect.equal(studio.corners[3].y, moved.levels[0].polygons[2].corners[0].y);
  Expect.that(locked.setLength("c3", "x", 11500).isErr());
}

@:test function dragPolygonJunction():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-network.hxon")).unwrap();
  final moved = plan.movePolygonCorner("b2", 5600, 400).unwrap();
  final rooms = Plan.load(moved.binding.document.source).unwrap().levels[0].polygons;
  Expect.equal(rooms[1].corners[0].x, 5600.0);
  Expect.equal(rooms[1].corners[0].y, 400.0);
  Expect.equal(rooms[1].corners[3].x, 5300.0);
  Expect.equal(rooms[2].corners[0].y, 3700.0);
  Expect.equal(rooms[0].parts[2].openings[0].along, 1200);
  final slide = plan.movePolygonCorner("c4", 5400, 3800).unwrap().levels[0].polygons;
  Expect.equal(slide[1].corners[3].x, 5000.0);
  Expect.equal(slide[2].corners[0].y, 3800.0);
  Expect.that(plan.movePolygonCorner("c4", 5400, 1500).isErr());
  Expect.that(plan.movePolygonCorner("c4", 5000, 7100).isErr());
  Expect.that(plan.movePolygonCorner("b2", 5000, 1.5).isErr());
}

@:test function dragLockedPolygonCorner():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final locked = plan.lockWallLength("b2", true).unwrap();
  final end = locked.movePolygonCorner("b3", 5500, 2000).unwrap().levels[0].polygons[0].corners[2];
  Expect.equal(end.x, 5200.0);
  Expect.equal(end.y, 2400.0);
  final angle = plan.lockWallAngle("b2", true).unwrap();
  final point = angle.movePolygonCorner("b3", 5500, 2000).unwrap().levels[0].polygons[0].corners[2];
  Expect.equal(point.x, 7000.0);
  Expect.equal(point.y, 2000.0);
  final fixed = locked.lockWallAngle("b2", true).unwrap();
  Expect.that(fixed.movePolygonCorner("b3", 5500, 2000).isErr());
  Expect.equal(fixed.movePolygonCorner("b2", 7500, 0).unwrap().levels[0].polygons[0].corners[2].x, 7500.0);
}

@:test function polygonFloorAssembly():Void {
  final source = Embed.text("../../examples/polygon-floor.hxon");
  final plan = Plan.load(source).unwrap();
  final slab = plan.levels[0].polygons[0].parts[0];
  Expect.equal(materia.arch.AssemblyEdit.current(plan, "a1"), "e8");
  final layers = slab.layers();
  Expect.equal(layers.length, 2);
  Expect.equal(layers[1].offset, 180.0);
  Expect.that(Math.abs(layers[0].volume + layers[1].volume - slab.volume()) < 0.001);
  final cut = materia.bim.core.Orthographic(plan.building, Cut(true, 4000));
  final faces = cut.faces.filter(f -> f.id == "a1");
  Expect.equal(faces.length, 2);
  Expect.equal(faces[0].bottom, -200.0);
  Expect.equal(faces[0].top, -20.0);
  Expect.equal(faces[1].top, 0.0);
  Expect.equal(faces[1].layer?.id ?? "", "ea");
  Expect.equal(faces[1].layerIndex, 1);
  Expect.equal(cut.pick(5000, -10) ?? "", "a1");
  Expect.that(cut.pick(6500, -10) == null);
  final moved = plan.movePolygonCorner("b4", 4000, 5000).unwrap();
  Expect.that(moved.levels[0].polygons[0].parts[0].layers()[1].volume < layers[1].volume);
  Expect.that(Plan.load(source.replace('slabAssembly = "e8"', 'slab = 200mm slabAssembly = "e8"')).isErr());
}

@:test function sharedPolygonFloorQuantities():Void {
  final source = Embed.text("../../examples/polygon-network.hxon");
  final example = Embed.text("../../examples/polygon-floor.hxon");
  final fromMaterial = example.splitOnce("  material");
  final materialsBlock = fromMaterial == null ? "" : "  material"
    + (fromMaterial.after.splitOnce("  level")?.before ?? fromMaterial.after);
  final base = Plan.load(source.replace('  level "Ground"', materialsBlock + '  level "Ground"')).unwrap();
  final slabs = materia.bim.core.QuantityQuery(category: Slabs);
  final plain = materia.bim.core.QuantitySchedule(base.building).summarize(slabs);
  Expect.that(Math.abs(plain.total.volumeM3 - 88.64 * 0.2) < 0.000001);
  final plan = materia.arch.AssemblyEdit.assign(base, "a2", "e8").unwrap();
  final restored = Plan.load(plan.binding.document.source).unwrap();
  Expect.equal(materia.arch.AssemblyEdit.current(restored, "a1"), "e8");
  final summary = materia.bim.core.QuantitySchedule(restored.building).summarize(slabs);
  Expect.equal(summary.rows.length, 2);
  Expect.equal(summary.total.elements.length, 4);
  Expect.that(summary.total.complete);
  Expect.that(Math.abs(summary.total.volumeM3 - plain.total.volumeM3) < 0.000001);
  Expect.that(Math.abs(summary.total.knownKg - 88.64 * (0.18 * 2400 + 0.02 * 700)) < 0.000001);
}

@:test function polygonPointerSnaps():Void {
  final level = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap().levels[0];
  final mid = materia.arch.PolygonSnap.pick(level, 6002, 4001, 1, 100);
  Expect.equal(mid.label, "Midpoint");
  Expect.that(mid.x == 6000 && mid.y == 4000);
  final wall = materia.arch.PolygonSnap.pick(level, 6146, 3856, 1, 100);
  Expect.that(wall.label == "Wall" && wall.x == 6145 && wall.y == 3855);
  final corner = materia.arch.PolygonSnap.pick(level, 6996, 3003, 1, 100);
  Expect.that(corner.label == "Corner" && corner.x == 7000 && corner.y == 3000);
  final off = materia.arch.PolygonSnap.pick(level, 6996, 3003, 1, 1);
  Expect.that(off.x == 6996 && off.y == 3003 && off.label == "");
  final draft = [{x: 8111, y: 147}, {x: 12017, y: 147}, {x: 12017, y: 3403}];
  final line = materia.arch.PolygonSnap.pick(level, 8115, 3400, 1, 100, {draft: draft});
  Expect.that(line.x == 8111 && line.y == 3403 && line.guideX == 147 && line.guideY == 12017);
  Expect.that(materia.arch.PolygonSnap.pick(level, 8115, 149, 1, 1, {draft: draft}).close);
  Expect.equal(materia.arch.PolygonSnap.pick(level, 8115, 3400, 3, 100, {draft: draft}).label, "Grid");
  final p = level.polygons[0].corners[3];
  final drag = materia.arch.PolygonSnap.pick(level, 5202, 4798, 1, 100, {moving: p});
  Expect.that(drag.label == "Grid" && drag.x == 5200 && drag.y == 4800);
  final aligned = materia.arch.PolygonSnap.pick(level, 7003, 5620, 1, 100, {moving: p});
  Expect.that(aligned.x == 7000 && aligned.guideX == 3000 && aligned.y == 5600);
}

import materia.arch.Authoring;
import materia.arch.Plan;
import materia.arch.PlanDrawing;
import materia.bim.core.Orthographic;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.test.Expect;

final OUTLINE = [
  {x: 6000, y: 0},
  {x: 11000, y: 0},
  {x: 11000, y: 3000},
  {x: 9000, y: 5000},
  {x: 6000, y: 5000}
];

function empty():Plan return Authoring.template("Empty").unwrap();

/** A 5 by 4 m rectangle beside a polygon room with one slanted wall, 1 m apart. */
function mixed():Plan {
  final plan = Authoring.room(empty(), "10", 0, 0, 5000, 4000).unwrap();
  return Authoring.polygonRoom(plan, "10", OUTLINE).unwrap();
}

function pick(plan:Plan, x:Float, y:Float):String
  return PlanDrawing.element(plan.levels[0], x, y, 20) ?? "";

function eastWall(level:Storey):Wall
  return level.walls.find(w -> w.face == "east") ?? throw Exception("Missing east wall");

function standalone(plan:Plan):Wall
  return plan.levels[0].walls.find(w -> w.independent()) ?? throw Exception("Missing standalone wall");

/** Settings on the ground level of the plan, read back from its source. */
function configured(plan:Plan, settings:String):Result<Plan, String> {
  final source = plan.binding.document.source;
  final afterTen = source.splitOnce("#10");
  final afterBrace = afterTen?.after?.splitOnce("{");
  Expect.that(afterTen != null && afterBrace != null);
  return Plan.load((afterTen?.before ?? "") + "#10" + (afterBrace?.before ?? "") + "{\n" + settings + "\n"
    + (afterBrace?.after ?? ""));
}

@:test function polygonBesideRoom():Void {
  final plan = mixed();
  final level = plan.levels[0];
  Expect.equal(level.spaces.length, 1);
  Expect.equal(level.polygons.length, 1);
  Expect.equal(plan.areaM2(), 43.0);
  final schedule = materia.arch.RoomSchedule(plan, materia.arch.RoomSchedule.RoomQuery());
  Expect.equal(schedule.count, 2);
  Expect.that(Math.abs(schedule.total.usable - plan.usableAreaM2()) < 1e-9);
  // Saving and loading keeps both rooms.
  final saved = Plan.load(plan.binding.document.source).unwrap();
  Expect.equal(saved.areaM2(), 43.0);
  // One section cuts the walls and floors of both.
  final cut = Orthographic(plan.building, Cut(true, 2000));
  final polygon = level.polygons[0];
  final floor = level.slabs[0];
  Expect.equal(cut.pick(2500, -100) ?? "", floor.id);
  Expect.equal(cut.pick(8000, -100) ?? "", polygon.id);
  Expect.equal(cut.pick(6000, 1500) ?? "", polygon.parts[5].id);
  Expect.equal(cut.pick(5000, 1500) ?? "", eastWall(level).id);
  final svg = materia.arch.Preview.svg(plan);
  Expect.that(svg.contains('id="wall-${polygon.parts[1].id}"') && svg.contains('id="wall-${level.walls[0].id}"'));
}

@:test function roomBesidePolygon():Void {
  final first = Authoring.polygonRoom(empty(), "10", OUTLINE).unwrap();
  final plan = Authoring.room(first, "10", 0, 0, 5000, 4000).unwrap();
  Expect.equal(plan.areaM2(), 43.0);
  Expect.equal(plan.levels[0].spaces.length, 1);
  Expect.equal(plan.levels[0].walls.length, 4);
  final copy = Authoring.storey(plan, "10", true).unwrap();
  Expect.equal(copy.areaM2(), 86.0);
  Expect.that(copy.levels[1].spaces.length == 1 && copy.levels[1].polygons.length == 1);
  // Either room can go and leave the other.
  final room = plan.levels[0].spaces[0].id;
  final polygon = plan.levels[0].polygons[0].id;
  Expect.equal(Authoring.remove(plan, room).unwrap().areaM2(), 23.0);
  Expect.equal(Authoring.remove(plan, polygon).unwrap().areaM2(), 20.0);
}

@:test function pickMixedLevel():Void {
  final plan = mixed();
  final level = plan.levels[0];
  final east = eastWall(level);
  final slanted = level.polygons[0].parts[3];
  final withDoor = Authoring.opening(plan, east.id, "door", 1500, 900, 2100).unwrap();
  final both = Authoring.opening(withDoor, slanted.id, "window", 800, 1000, 1200, 900).unwrap();
  final ground = both.levels[0];
  final door = eastWall(ground).openings[0].id;
  final window = ground.polygons[0].parts[3].openings[0].id;
  Expect.equal(pick(both, 5000, 1950), door);
  Expect.equal(pick(both, 10081, 3919), window);
  Expect.equal(pick(both, 5000, 500), eastWall(ground).id);
  Expect.equal(pick(both, 8000, 0), ground.polygons[0].parts[1].id);
  Expect.equal(pick(both, 2500, 2000), ground.slabs[0].id);
  Expect.equal(pick(both, 8000, 2500), ground.polygons[0].id);
  Expect.equal(pick(both, 5500, 2000), "");
}

@:test function wallInsidePolygonRoom():Void {
  final room = mixed();
  // Drawn between wall centrelines, the wall stops at both faces.
  final plan = Authoring.wall(room, "10", {x: 8000, y: 0, ex: 8000, ey: 5000}, "e1").unwrap();
  final wall = standalone(plan);
  Expect.equal(wall.startTrim, 100.0);
  Expect.equal(wall.endTrim, 100.0);
  final fitted = Authoring.opening(plan, wall.id, "door", 1000, 900, 2100).unwrap();
  final level = fitted.levels[0];
  final polygon = level.polygons[0];
  final door = standalone(fitted).openings[0].id;
  Expect.equal(pick(fitted, 8000, 1450), door);
  Expect.equal(pick(fitted, 8000, 3000), wall.id);
  Expect.equal(pick(fitted, 8000, 50), polygon.parts[1].id);
  Expect.equal(pick(fitted, 7000, 2500), polygon.id);
  Expect.that(Authoring.opening(plan, wall.id, "door", 50, 900, 2100).isErr());
  // A wall up to the slanted side is cut where its whole width is clear.
  final slanted = Authoring.wall(room, "10", {x: 6000, y: 4000, ex: 10000, ey: 4000}, "e1").unwrap();
  final cut = standalone(slanted);
  Expect.that(Math.abs(cut.endTrim - 100 * Math.sqrt(2) - cut.assembly.thickness / 2) < 0.01);
  // The slab, the polygon wall and the end of a wall outside also meet without overlap.
  Expect.that(Authoring.wall(room, "10", {x: 11000, y: 1000, ex: 13000, ey: 1000}, "e1").isOk());
}

@:test function cabinetsInPolygonRoom():Void {
  final plan = Authoring.wall(mixed(), "10", {x: 8000, y: 0, ex: 8000, ey: 5000}, "e1").unwrap();
  final wall = standalone(plan);
  final source = plan.binding.document.source;
  final marker = '#${wall.id} ';
  final afterWall = source.splitOnce(marker);
  final afterBrace = afterWall?.after?.splitOnce("{");
  Expect.that(afterWall != null && afterBrace != null);
  final run = '\n baseRun "Units" #run1 { along = 1m count = 2 side = "positive" }\n';
  final kitchen = Plan.load((afterWall?.before ?? "") + marker + (afterBrace?.before ?? "") + "{" + run
    + (afterBrace?.after ?? "")).unwrap();
  Expect.equal(pick(kitchen, 7700, 1500), wall.id);
  Expect.equal(pick(kitchen, 7700, 3500), kitchen.levels[0].polygons[0].id);
}

@:test function overlapsAreRefused():Void {
  final plan = mixed();
  function refused(result:Result<Plan, String>, reason:String):Void {
    switch result {
      case Ok(_): Expect.that(false, "Accepted: " + reason);
      case Err(message): Expect.that(message.contains(reason), message);
    }
  }
  // Partly over, inside and around the polygon room.
  refused(Authoring.room(plan, "10", 8000, 2000, 6000, 6000), "overlaps room");
  refused(Authoring.room(plan, "10", 7000, 1000, 1500, 1500), "overlaps room");
  final small = Authoring.room(empty(), "10", 7000, 1000, 1500, 1500).unwrap();
  refused(Authoring.polygonRoom(small, "10", OUTLINE), "overlaps room");
  // Side by side on one line, both rooms would build the same wall.
  final shared = [{x: 5000, y: 0}, {x: 8000, y: 0}, {x: 8000, y: 4000}, {x: 5000, y: 4000}];
  refused(Authoring.polygonRoom(Authoring.room(empty(), "10", 0, 0, 5000, 4000).unwrap(), "10", shared), "overlaps");
  // The corner that the slanted wall leaves free takes a room.
  Expect.that(Authoring.room(plan, "10", 11000, 5000, 2000, 2000).isOk());
  refused(Authoring.wall(plan, "10", {x: 5500, y: 2000, ex: 8000, ey: 2000}, "e1"), "crosses polygon wall");
  refused(Authoring.wall(plan, "10", {x: 6000, y: 1000, ex: 6000, ey: 3000}, "e1"), "polygon wall");
  // Edits of an accepted plan are checked too.
  final room = plan.levels[0].spaces[0].id;
  refused(plan.setLength(room, "width", 7000), "overlaps");
  Expect.equal(plan.setLength(room, "width", 4000).unwrap().areaM2(), 39.0);
  refused(plan.movePolygonCorner(plan.levels[0].polygons[0].corners[0].id, 3000, 1000), "overlaps");
}

@:test function mixedRaft():Void {
  final plan = configured(mixed(),
    "raftThickness = 250mm raftProjection = 200mm raftEdgeWidth = 600mm raftEdgeDrop = 300mm").unwrap();
  final raft = plan.building.raft ?? throw Exception("Missing raft");
  final single = configured(Authoring.polygonRoom(empty(), "10", OUTLINE).unwrap(),
    "raftThickness = 250mm raftProjection = 200mm raftEdgeWidth = 600mm raftEdgeDrop = 300mm").unwrap();
  final part = single.building.raft ?? throw Exception("Missing polygon raft");
  Expect.that(Math.abs(raft.area - part.area - 5400.0 * 4400) < 1);
  Expect.that(Math.abs(raft.edgeArea - part.edgeArea - (5400.0 * 4400 - 4200.0 * 3200)) < 1);
  final cut = Orthographic(plan.building, Cut(true, 2000));
  Expect.equal(cut.pick(2500, -300) ?? "", raft.id);
  Expect.equal(cut.pick(8000, -300) ?? "", raft.id);
  Expect.that(cut.pick(5500, -300) == null);
  Expect.that(configured(mixed(), "raftThickness = 250mm raftProjection = 600mm").isErr());
}

@:test function mixedStrips():Void {
  final settings = "stripWidth = 600mm stripDepth = 300mm";
  final plan = configured(mixed(), settings).unwrap();
  function area(p:Plan):Float return p.building.foundation?.area ?? 0;
  final strip = plan.building.foundation ?? throw Exception("Missing strips");
  final rectangle = configured(Authoring.room(empty(), "10", 0, 0, 5000, 4000).unwrap(), settings).unwrap();
  final polygon = configured(Authoring.polygonRoom(empty(), "10", OUTLINE).unwrap(), settings).unwrap();
  Expect.that(area(rectangle) > 0 && area(polygon) > 0);
  Expect.that(Math.abs(area(plan) - area(rectangle) - area(polygon)) < 1);
  Expect.that(Math.abs(strip.volume() - strip.area * 300) < 1);
  final totals = QuantitySchedule(plan.building).summarize(QuantityQuery(category: Foundations));
  Expect.that(Math.abs(totals.total.volumeM3 - strip.volume() / 1e9) < 1e-7);
  final cut = Orthographic(plan.building, Cut(true, 2000));
  Expect.equal(cut.pick(5000, -400) ?? "", strip.id);
  Expect.equal(cut.pick(6000, -400) ?? "", strip.id);
  Expect.that(cut.pick(2500, -400) == null);
  Expect.that(configured(mixed(), "stripWidth = 1200mm stripDepth = 300mm").isErr());
}

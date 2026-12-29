import materia.arch.Plan;
import materia.arch.PlanTransform;
import std.test.Expect;

function layout():Plan {
  return Plan.load(Embed.text("../../examples/empty.hxon").replace("slab = 200mm",
    'slab = 200mm
    space "Kitchen" #a1 { use = "kitchen" width = 4m depth = 3m }
    space "Dining" #a2 { use = "dining" x = 4m width = 2m depth = 3m }')
    .replace('  level "Ground"',
    '  wall "Entry" #c1 { owner = "a1" face = "south"
    door "Front" #d1 { along = 500mm width = 900mm height = 2100mm }
  }
  wall "Shared" #c2 { owner = "a1" neighbor = "a2" face = "east" open = true }
  level "Ground"'))
    .unwrap();
}

@:test function groupTransform():Void {
  final plan = layout();
  final level = plan.levels[0];
  final ids = ["a1", "a2"];
  final source = plan.binding.document.source;
  final moved = PlanTransform(level, ids, -220, 123, false, "").apply(plan).unwrap();
  Expect.equal(moved.levels[0].spaces[0].x, -220);
  Expect.equal(moved.levels[0].spaces[1].x, 3780);
  Expect.equal(moved.levels[0].spaces[1].y, 123);
  final flipped = PlanTransform(level, ids, 0, 0, false, "x").apply(plan).unwrap();
  Expect.equal(flipped.levels[0].spaces[0].x, 2000);
  Expect.equal(flipped.levels[0].spaces[1].x, 0);
  Expect.equal(flipped.door("d1")?.hinge ?? "", "end");
  Expect.equal(flipped.door("d1")?.along?.amount ?? 0, 2600.0);
  final copied = PlanTransform(level, ids, 0, 4000, true, "y").apply(plan).unwrap();
  final again = Plan.load(copied.binding.document.source).unwrap();
  Expect.equal(again.levels[0].spaces.length, 4);
  Expect.equal(again.levels[0].walls.count(w -> w.openings.length > 0), 2);
  Expect.that(again.levels[0].walls.exists(w -> w.face == "north" && w.openings.length == 1
    && w.openings[0].id != "d1"));
  Expect.that(PlanTransform(level, ids, 100, 0, true, "").apply(plan).isErr());
  Expect.that(PlanTransform(level, ["a1"], 0, 500, false, "").apply(plan).isErr());
  Expect.equal(plan.binding.document.source, source);
}

@:test function polygonTransform():Void {
  final plan = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final copy = PlanTransform(plan.levels[0], ["a1"], 8000, 0, true, "x").apply(plan).unwrap();
  Expect.equal(copy.levels[0].polygons.length, 2);
  Expect.equal(copy.levels[0].polygons[1].corners[0].x, 15000.0);
  Expect.that(copy.levels[0].polygons[1].corners[0].id != "b1");
  Expect.equal(copy.areaM2(), 66.0);
}

@:test function wallTransform():Void {
  final base = materia.arch.Authoring.template("Empty").unwrap();
  final plan = materia.arch.Authoring.wall(base, "10", {x: 0, y: 0, ex: 5000, ey: 0}, "e1").unwrap();
  final wall = plan.levels[0].walls[0];
  final again = PlanTransform(plan.levels[0], [wall.id], 0, 2300, true, "").apply(plan).unwrap();
  Expect.equal(again.levels[0].walls.length, 2);
  Expect.equal(again.levels[0].walls[1].y, 2300);
  Expect.that(again.levels[0].walls[1].id != wall.id);
}

@:test function transformLinkedRooms():Void {
  final plan = Plan.load(layout().binding.document.source.replace("x = 4m",
    "x = space.id_a1.x + space.id_a1.width")).unwrap();
  final ids = ["a1", "a2"];
  final moved = PlanTransform(plan.levels[0], ids, 540, 0, false, "").apply(plan).unwrap();
  Expect.equal(moved.levels[0].spaces[1].x, 4540);
  Expect.that(moved.binding.document.source.contains("x = space.id_a1.x + space.id_a1.width"));
  Expect.that(PlanTransform(plan.levels[0], ids, 0, 0, false, "x").apply(plan).isErr());
  final copy = PlanTransform(plan.levels[0], ids, 0, 4000, true, "x").apply(plan).unwrap();
  Expect.equal(copy.levels[0].spaces.length, 4);
  Expect.that(copy.levels[0].spaces.exists(r -> r.x == 2000 && r.y == 4000));
}

@:test function directionalSelection():Void {
  final plan = layout();
  final level = plan.levels[0];
  Expect.equal(materia.arch.TransformBox(-20, -20, 4200, 3100).select(plan, level).join(","), "a1");
  Expect.equal(materia.arch.TransformBox(4200, 3100, -20, -20).select(plan, level).join(","), "a1,a2");
  Expect.equal(materia.arch.TransformBox(2400, 600, 2300, 800).select(plan, level).join(","), "a1");
  final studio = Plan.load(Embed.text("../../examples/studio.hxon")).unwrap();
  function studioBox(x:Float, y:Float, u:Float, v:Float):Int
    return materia.arch.TransformBox(x, y, u, v).select(studio, studio.levels[0]).length;
  Expect.equal(studioBox(-1, -1, 6100, 3100), 0);
  Expect.equal(studioBox(6100, 3100, -1, -1), 1);
  Expect.equal(studioBox(4500, 4100, 4000, 4200), 0);
  final polygon = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  Expect.equal(materia.arch.TransformBox(6200, 3950, 5800, 4050).select(polygon, polygon.levels[0]).length, 1);
  Expect.equal(materia.arch.TransformBox(6900, 4600, 6600, 4900).select(polygon, polygon.levels[0]).length, 0);
}

@:test function transformSnapping():Void {
  final base = materia.arch.Authoring.template("Empty").unwrap();
  final one = materia.arch.Authoring.wall(base, "10", {x: 0, y: 0, ex: 1000, ey: 0}, "e1").unwrap();
  final plan = materia.arch.Authoring.wall(one, "10", {x: 3125, y: 1725, ex: 5125, ey: 1725}, "e1").unwrap();
  final level = plan.levels[0];
  final id = level.walls[0].id;
  Expect.equal(materia.arch.TransformBox(700, -10, 400, 10).select(plan, level).join(","), id);
  Expect.equal(materia.arch.TransformBox(400, -10, 700, 10).select(plan, level).length, 0);
  final targets = materia.arch.TransformSnap(level, [id], false, "");
  final end = targets.pick(2129, 1721, 1, true);
  Expect.that(end.dx == 2125 && end.dy == 1725 && end.label == "Endpoint");
  final mid = targets.pick(3621, 1729, 1, true);
  Expect.that(mid.dx == 3625 && mid.dy == 1725 && mid.label == "Midpoint");
  final axis = targets.pick(2128, 461, 1, true);
  Expect.that(axis.dx == 2125 && axis.dy == 500 && axis.guideX != null && axis.guideY == null);
  Expect.equal(targets.pick(2128, 461, 4, true).dx, 2100);
  Expect.equal(targets.pick(2128, 461, 1, false).dx, 2128);
  final ids = [for (w in level.walls) w.id];
  Expect.equal(materia.arch.TransformSnap(level, ids, false, "").pick(2129, 1721, 1, true).label, "Grid");
  Expect.equal(materia.arch.TransformSnap(level, ids, true, "").pick(2129, 1721, 1, true).dx, 2125);
}

@:test function mirroredWallSnap():Void {
  final base = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final plan = materia.arch.Authoring.polygonRoom(base, "10",
    [{x: 9000, y: 0}, {x: 10000, y: 0}, {x: 9000, y: 1000}]).unwrap();
  final level = plan.levels[0];
  final snap = materia.arch.TransformSnap(level, [level.polygons[1].id], false, "x");
  final pick = snap.pick(-3853, 3857, 1, true);
  Expect.that(pick.label == "Wall" && pick.dx == -3855 && pick.dy == 3855);
}

@:test function quarterTurnGroup():Void {
  final plan = Plan.load(layout().binding.document.source.replace("open = true",
    'door "Inside" #d2 { along = 500mm width = 900mm height = 2100mm }')).unwrap();
  final ids = ["a1", "a2"];
  final edit = PlanTransform(plan.levels[0], ids, 0, 0, false, "", {turns: 1});
  final rotated = edit.apply(plan).unwrap();
  final level = rotated.levels[0];
  final kitchen = level.spaces[0];
  Expect.that(kitchen.x == 1500 && kitchen.y == -1500 && kitchen.width == 3000 && kitchen.depth == 4000);
  Expect.that(level.walls.exists(w -> w.id == "c1" && w.face == "east" && w.openings[0].along == 500));
  Expect.that(level.walls.exists(w -> w.id == "c2" && w.face == "north" && w.owner == "a1"));
  final back = PlanTransform(level, ids, 0, 0, false, "", {turns: 3}).apply(rotated).unwrap();
  Expect.that(back.levels[0].spaces[1].x == 4000 && back.levels[0].spaces[1].y == 0);
  final copy = PlanTransform(plan.levels[0], ids, 7000, 0, true, "", {turns: 3}).apply(plan).unwrap();
  Expect.that(copy.levels[0].walls.exists(w -> w.face == "west" && w.openings.length == 1
    && w.openings[0].along == 2600));
  Expect.that(copy.levels[0].walls.exists(w -> w.face == "north" && w.neighbor != ""));
  final half = PlanTransform(plan.levels[0], ids, 0, 0, false, "", {turns: 2}).apply(plan).unwrap();
  Expect.equal(half.door("d1")?.hinge ?? "", "end");
  Expect.equal(half.door("d2")?.hinge ?? "", "end");
  Expect.equal(half.door("d2")?.swing ?? "", "out");
  Expect.that(half.levels[0].walls.exists(w -> w.id == "c2" && w.owner == "a2"));
}

@:test function rotateWallAndPolygon():Void {
  final base = materia.arch.Authoring.template("Empty").unwrap();
  final plan = materia.arch.Authoring.wall(base, "10", {x: 0, y: 0, ex: 5001, ey: 0}, "e1").unwrap();
  final level = plan.levels[0];
  final id = level.walls[0].id;
  final edit = PlanTransform(level, [id], 300, 250, false, "x", {turns: 1});
  final wall = edit.apply(plan).unwrap().levels[0].walls[0];
  Expect.that(wall.vertical && wall.length == 5001 && wall.x == edit.point(0, 0).x && wall.y == edit.point(5001, 0).y);
  final poly = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final turned = PlanTransform(poly.levels[0], ["a1"], 0, 0, false, "", {turns: 1}).apply(poly).unwrap();
  final start = turned.levels[0].polygons[0].corners[0];
  Expect.that(start.x == 6000 && start.y == -1000 && turned.areaM2() == poly.areaM2());
}

@:test function constrainedDrag():Void {
  final v = materia.arch.DraftVector();
  v.update(0, 0, true);
  v.update(-12, 63, true);
  v.update(803, -10, true);
  Expect.that(v.axis == "Y" && v.x == 0 && v.y == -10);
  v.update(120, -91, false);
  Expect.that(v.axis == "" && v.x == 120 && v.y == -91);
  final plan = layout();
  final snap = materia.arch.TransformSnap(plan.levels[0], ["a1"], false, "");
  final horizontal = snap.pick(1997, 1499, 1, true, "X");
  Expect.that(horizontal.dx == 2000 && horizontal.dy == 0 && horizontal.guideY == null);
  final vertical = snap.pick(1997, 1499, 1, false, "Y");
  Expect.that(vertical.dx == 0 && vertical.dy == 1499);
}

@:test function alignSelection():Void {
  final plan = Plan.load(Embed.text("../../examples/empty.hxon").replace("slab = 200mm",
    'slab = 200mm
    space "Kitchen" #a1 { use = "kitchen" width = 4m depth = 3m }
    space "Dining" #a2 { use = "dining" x = 6m y = 7m width = 2m depth = 1m }'))
    .unwrap();
  final level = plan.levels[0];
  final ids = ["a1", "a2"];
  for (mode in ["left", "centreX", "right", "bottom", "centreY", "top"]) {
    final edit = PlanTransform(level, ids, 0, 0, false, "", {alignment: mode});
    final rooms = edit.apply(plan).unwrap().levels[0].spaces;
    final a = rooms[0];
    final b = rooms[1];
    Expect.that(switch mode {
      case "left": a.x == 0 && b.x == 0;
      case "right": a.east() == 8000 && b.east() == 8000;
      case "centreX": a.x == 2000 && b.x == 3000;
      case "bottom": a.y == 0 && b.y == 0;
      case "top": a.north() == 8000 && b.north() == 8000;
      default: a.y == 2500 && b.y == 3500;
    });
    final preview = edit.pathPoint(1, edit.paths[1][0]);
    Expect.that(b.x == preview.x && b.y == preview.y);
  }
  final copy = PlanTransform(level, ids, 15000, 0, true, "x", {turns: 1, alignment: "left"}).apply(plan).unwrap();
  final rooms = copy.levels[0].spaces;
  Expect.that(rooms.length == 4 && rooms[2].x == rooms[3].x && rooms[0].x == 0);
  final joined = layout();
  Expect.that(PlanTransform(joined.levels[0], ids, 0, 0, false, "", {alignment: "left"}).apply(joined).isErr());
  Expect.that(PlanTransform(joined.levels[0], ids, 0, 0, false, "", {alignment: "top"}).apply(joined).isErr());
}

@:test function distributeGaps():Void {
  var plan = materia.arch.Authoring.template("Empty").unwrap();
  for (x in [0, 8001, 3000])
    plan = materia.arch.Authoring.room(plan, "10", x, 0, x == 3000 ? 2000 : 1000, 2000).unwrap();
  final level = plan.levels[0];
  final ids = [for (room in level.spaces) room.id];
  final edit = PlanTransform(level, ids, 0, 0, false, "", {alignment: "gapX"});
  final rooms = edit.apply(plan).unwrap().levels[0].spaces;
  Expect.that(rooms[0].x == 0 && rooms[1].x == 8001 && rooms[2].x == 3501);
  Expect.equal(edit.pathPoint(2, edit.paths[2][0]).x, 3501.0);
  Expect.that(PlanTransform(level, ids, 0, 0, false, "", {alignment: "gapY"}).apply(plan).isErr());
  Expect.that(PlanTransform(level, ids.slice(0, 2), 0, 0, false, "", {alignment: "gapX"}).apply(plan).isErr());
  final rotated = PlanTransform(level, ids, 0, 0, false, "",
    {turns: 1, alignment: "gapY"}).apply(plan).unwrap().levels[0].spaces;
  Expect.that(Math.abs((rotated[2].y - rotated[0].north()) - (rotated[1].y - rotated[2].north())) <= 1);
}

@:test function linearArrays():Void {
  final base = materia.arch.Authoring.template("Empty").unwrap();
  final one = materia.arch.Authoring.wall(base, "10", {x: 0, y: 0, ex: 8000, ey: 0}, "e1").unwrap();
  final id = one.levels[0].walls[0].id;
  final plan = materia.arch.Authoring.opening(one, id, "window", 500, 1000, 1200, 900).unwrap();
  final level = plan.levels[0];
  final window = level.walls[0].openings[0].id;
  function repeat(source:String, x:Int, y:Int, n:Int):Result<Plan, String>
    return PlanTransform(level, [source], x, y, true, "", {total: n, plan: plan}).apply(plan);
  final copies = repeat(id, 0, -2000, 4).unwrap().levels[0].walls;
  Expect.equal(copies.length, 4);
  Expect.that(copies.exists(w -> w.y == -6000 && w.openings[0].id != window));
  final row = repeat(window, 2000, 0, 4).unwrap();
  final cuts = Plan.load(row.binding.document.source).unwrap().levels[0].walls[0].openings;
  Expect.equal(cuts.length, 4);
  Expect.that(cuts.exists(o -> o.along == 6500 && o.width == 1000 && o.sill == 900));
  Expect.that(repeat(window, 2000, 0, 5).isErr() && repeat(window, 2000, 100, 3).isErr());
  Expect.that(repeat(id, 0, 0, 3).isErr() && repeat(id, 0, 1000, 1).isErr() && repeat(id, 0, 1000, 101).isErr());
  Expect.equal(level.walls[0].openings.length, 1);
  final col = materia.arch.Authoring.column(base, "10", "10", 0, 0, 300, 400).unwrap();
  final columns = PlanTransform(col.levels[0], [col.building.columns[0].id], -2000, 500, true, "",
    {total: 3, plan: col}).apply(col).unwrap().building.columns;
  Expect.equal(columns.length, 3);
  Expect.that(columns.exists(c -> c.x == -4000 && c.y == 1000 && c.width == 300));
}

@:test function arrayOfLinkedRooms():Void {
  final plan = layout();
  final level = plan.levels[0];
  final ids = ["a1", "a2"];
  final repeated = PlanTransform(level, ids, 0, 5000, true, "", {total: 3, plan: plan}).apply(plan).unwrap();
  final result = Plan.load(repeated.binding.document.source).unwrap().levels[0];
  Expect.equal(result.spaces.length, 6);
  Expect.equal(result.walls.count(w -> w.openings.length > 0), 3);
  Expect.that(result.spaces.exists(s -> s.y == 10000 && s.x == 4000));
  Expect.that(PlanTransform(level, ids, 0, 1000, true, "", {total: 3, plan: plan}).apply(plan).isErr());
  Expect.equal(level.spaces.length, 2);
}

@:test function copiedRoomNames():Void {
  final plan = layout();
  final ids = ["a1", "a2"];
  function labels(result:Plan):String return [for (room in result.levels[0].spaces) room.label].join(",");
  final once = PlanTransform(plan.levels[0], ids, 0, 4000, true, "").apply(plan).unwrap();
  Expect.equal(labels(once), "Kitchen,Dining,Kitchen copy,Dining copy");
  final twice = PlanTransform(once.levels[0], ids, 0, 8000, true, "").apply(once).unwrap();
  Expect.equal(labels(twice), "Kitchen,Dining,Kitchen copy,Dining copy,Kitchen copy 2,Dining copy 2");
  final row = PlanTransform(plan.levels[0], ids, 0, 5000, true, "", {total: 3, plan: plan}).apply(plan).unwrap();
  Expect.equal(labels(row), "Kitchen,Dining,Kitchen copy,Dining copy,Kitchen copy 2,Dining copy 2");
  final moved = PlanTransform(plan.levels[0], ids, 0, 500, false, "").apply(plan).unwrap();
  Expect.equal(labels(moved), "Kitchen,Dining");
  final outline = Plan.load(Embed.text("../../examples/polygon-room.hxon")).unwrap();
  final polygons = PlanTransform(outline.levels[0], ["a1"], 8000, 0, true, "").apply(outline).unwrap()
    .levels[0].polygons;
  Expect.equal(polygons[1].label, polygons[0].label + " copy");
}

@:test function enclosureAboveARoom():Void {
  final ground = materia.arch.Authoring.room(materia.arch.Authoring.template("Empty").unwrap(), "10", 1000, 1000, 6000,
    4000).unwrap();
  var plan = materia.arch.Authoring.storey(ground, "10", false).unwrap();
  final upper = plan.levels[1].id;
  final corners = [{x: 1000, y: 1000}, {x: 5000, y: 1000}, {x: 5000, y: 4000}, {x: 1000, y: 4000}];
  for (i in 0...corners.length) {
    final a = corners[i];
    final b = corners[(i + 1) % corners.length];
    plan = materia.arch.Authoring.wall(plan, upper, {x: a.x, y: a.y, ex: b.x, ey: b.y}, "e1").unwrap();
  }
  Expect.equal(plan.levels[1].walls.count(w -> w.independent()), 4);
  Expect.equal(plan.levels[1].spaces.length, 0);
  final named = materia.arch.Authoring.promote(plan, upper, 3000, 2500, "Studio").unwrap();
  Expect.equal(named.levels[1].spaces.length, 1);
  Expect.equal(named.levels[1].spaces[0].label, "Studio");
  Expect.that(materia.arch.Authoring.wall(ground, "10", {x: 1000, y: 1000, ex: 5000, ey: 1000}, "e1").isErr());
}

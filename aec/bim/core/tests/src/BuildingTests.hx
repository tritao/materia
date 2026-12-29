import materia.bim.core.Building;
import materia.bim.core.PolygonRoom;
import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.Roof.RoofSpec;
import materia.bim.core.Slab;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import std.test.Expect;

function floor(id:String, panelSpace:Space):Storey {
  final room = Space("office", "Office", "work", {x: 0, y: 0, width: 6000, depth: 4000});
  return Storey(id, "Ground", 0, 3000, 3000, [room], [], [Slab("floor", panelSpace, 200)], []);
}

@:test function directBuilding():Void {
  final room = Space("office", "Office", "work", {x: 0, y: 0, width: 6000, depth: 4000});
  final level = Storey("level", "Ground", 0, 3000, 3000, [room], [], [Slab("floor", room, 200)], []);
  final model = Building.create("site-a", "Office", [level]).unwrap();
  Expect.that(model.areaM2() == 24);
  Expect.that(Building.create("office", "Duplicate", [level]).isErr());
  Expect.that(Building.create("site-a", "Orphan",
    [floor("level", Space("other", "Other", "work", {x: 0, y: 0, width: 4, depth: 4}))]).isErr());
}

function wallModel(offset:Int):Result<Building, String> {
  final room = Space("office", "Office", "work", {x: 0, y: 0, width: 6000, depth: 4000});
  final type = materia.bim.core.Assembly("type", "Partition", 120, [materia.bim.core.Layer("layer", "Block", 120)]);
  final door = materia.bim.core.Opening("door", "Entry", "door", offset, 900, 2100, 0);
  final wall = materia.bim.core.Wall("front", "Front", room.id, "south", "", type, 0, 0, false, 6000, [door], 0, 0);
  final level = Storey("level", "Ground", 0, 3000, 3000, [room], [], [], [wall]);
  return Building.create("site-a", "Office", [level]);
}

@:test function hostedOpening():Void {
  Expect.that(wallModel(5100).unwrap().storeys[0].walls[0].span() == 6000);
  Expect.that(wallModel(5101).isErr());
}

@:test function baselineConnectivity():Void {
  final type = materia.bim.core.Assembly("type", "Partition", 120, [materia.bim.core.Layer("layer", "Block", 120)]);
  function wall(id:String, x:Int, y:Int, vertical:Bool, length:Int):materia.bim.core.Wall
    return materia.bim.core.Wall(id, id, "office", "south", "", type, x, y, vertical, length, [], 60, 60);
  final run = wall("run", -5000, 0, false, 10000);
  final branch = wall("branch", -2000, 0, true, 2000);
  final crossing = wall("crossing", 1000, -2000, true, 4000);
  final next = wall("next", 5000, 0, false, 1000);
  final corner = wall("corner", -5000, 0, true, 2000);
  final network = materia.bim.core.WallNetwork([crossing, next, run, corner, branch]);
  final nodes = network.along("run");
  Expect.equal(nodes.length, 4);
  Expect.that(nodes[0].kind == Corner && nodes[1].kind == Tee && nodes[2].kind == Cross && nodes[3].kind == Straight);
  Expect.that(network.along("branch")[1].kind == FreeEnd && network.at(0, 0) == null);
  Expect.that(nodes[1].contacts[1].through() && nodes[1].contacts[1].along == 3000);
  Expect.equal(network.neighbors("run").join(","), "corner,branch,crossing,next");
  Expect.equal(network.neighbors("crossing").join(","), "run");
  final moved = materia.bim.core.WallNetwork([run, wall("branch", -1000, 0, true, 2000), corner, next, crossing]);
  Expect.equal(moved.along("run")[1].id, nodes[1].id);
  Expect.equal(moved.along("run")[1].x, -1000);
  Expect.equal(moved.along("unknown").length, 0);
}

@:test function connectedFootprint():Void {
  final wing = materia.bim.core.FootprintPart("wing", -2000, 0, 2000, 1500);
  final room = Space("office", "Office", "work", {x: 0, y: 0, width: 3000, depth: 3000}, [wing]);
  Expect.that(room.validateFootprint().isOk() && room.x == -2000 && room.width == 5000 && room.areaM2() == 12);
  final corner = Space("office", "Office", "work", {x: 0, y: 1500, width: 3000, depth: 3000}, [wing]);
  Expect.that(corner.validateFootprint().isErr());
  final foreign = materia.bim.core.FootprintPart("other", -2000, 0, 2000, 1500);
  final level = Storey("level", "Ground", 0, 3000, 3000, [room], [], [Slab("floor", room, 200, foreign)], []);
  Expect.that(Building.create("site", "Office", [level]).isErr());
}

@:test function sectionOpenings():Void {
  final building = wallModel(1500).unwrap();
  final front = materia.bim.core.Section(building, true, 0);
  // The cut removes host material, then projects the door frame and leaf into that opening.
  final host = front.faces.filter(face -> face.id == "front");
  Expect.equal(host.length, 3);
  Expect.that(!host.any(face -> face.contains(1500, 1000)));
  Expect.that(front.pick(1400, 1000) == "front" && front.pick(1500, 1000) == "door");
  Expect.that(front.pick(1700, 2100) == "front" && front.pick(2400, 0) == "front");
  final cross = materia.bim.core.Section(building, false, 1700);
  Expect.that(cross.left == -60 && cross.right == 60 && cross.pick(0, 2099) == "door"
    && cross.pick(0, 2100) == "front");
  Expect.that(materia.bim.core.Section(building, true, 60).faces.length == 0);
  Expect.that(materia.bim.core.Section(building, true, -60).faces.length == 3);
}

@:test function sectionStackedWindows():Void {
  final type = materia.bim.core.Assembly("type", "Partition", 121, [materia.bim.core.Layer("layer", "Block", 121)]);
  final lower = materia.bim.core.Opening("w1", "Lower", "window", 500, 1000, 800, 600);
  final upper = materia.bim.core.Opening("w2", "Upper", "window", 500, 1000, 400, 1800);
  final wall = materia.bim.core.Wall("wall", "Side", "", "", "", type, -300, -1000, true, 2500,
    [upper, lower], 60.5, 0);
  final level = Storey("g", "Ground", -200, 3000, 2800, [], [], [], [wall]);
  final building = Building.create("site", "Office", [level]).unwrap();
  final parallel = materia.bim.core.Section(building, false, -300);
  Expect.that(parallel.left == -939.5 && parallel.right == 1500);
  final cross = materia.bim.core.Section(building, true, 0);
  Expect.that(cross.left == -360.5 && cross.right == -239.5);
  for (z in [0, 400, 1100, 1200, 1600, 2000, 2599]) {
    final solid = z < 400 || (z >= 1200 && z < 1600) || z >= 2000;
    final expected = if (solid) "wall" else if (z < 1200) "w1" else "w2";
    Expect.that(parallel.pick(0, z) == expected);
    Expect.that(cross.pick(-300, z) == expected);
    Expect.equal(cross.faces.any(face -> face.id == "wall" && face.contains(-300, z)), solid);
  }
  Expect.that(parallel.pick(0, 2600) == null);
}

@:test function outlinesTurnCounterclockwise():Void {
  final ccw = [Corner("a", "", 0, 0), Corner("b", "", 4, 0), Corner("c", "", 4, 3)];
  final cw = ccw.copy();
  cw.reverse();
  Expect.equal([for (p in PolygonRoom.ccwOutline(ccw)) p.id].join(","), "a,b,c");
  Expect.equal([for (p in PolygonRoom.ccwOutline(cw)) p.id].join(","), "a,b,c");
  Expect.equal([for (p in cw) p.id].join(","), "c,b,a");
}

@:test function roofOriginFollowsTheProfileSweep():Void {
  function origin(form:String, ridge:String):Float {
    final roof = RoofSpec("roof", "Roof", "level", form, ridge, form == "flat" ? 0 : 20, 200, 300);
    final room = Space("office", "Office", "work", {x: 0, y: 0, width: 6000, depth: 4000});
    final level = Storey("level", "Ground", 0, 3000, 3000, [room], [], [Slab("floor", room, 200)], []);
    return Building.create("site-a", "Office", [level], {covers: [roof]}).unwrap().roofs[0].originY();
  }
  Expect.equal(origin("gable", "x"), -300.0);
  Expect.equal(origin("gable", "y"), 4300.0);
  Expect.equal(origin("hip", "y"), -300.0);
}

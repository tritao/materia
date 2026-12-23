import bimkit.core.Building;
import bimkit.core.Slab;
import bimkit.core.Space;
import bimkit.core.Storey;
import std.test.Expect;

function floor(id:String, panelSpace:Space):Storey {
  final room = new Space("office", "Office", "work", 0, 0, 6000, 4000);
  return new Storey(id, "Ground", 0, 3000, 3000, [room], [], [new Slab("floor", panelSpace, 200)], []);
}

@:test function directBuilding():Void {
  final room = new Space("office", "Office", "work", 0, 0, 6000, 4000);
  final level = new Storey("level", "Ground", 0, 3000, 3000, [room], [], [new Slab("floor", room, 200)], []);
  final model = Building.create("site-a", "Office", [level]).unwrap();
  Expect.that(model.areaM2() == 24);
  Expect.that(Building.create("office", "Duplicate", [level]).isErr());
  Expect.that(Building.create("site-a", "Orphan",
    [floor("level", new Space("other", "Other", "work", 0, 0, 4, 4))]).isErr());
}

function wallModel(offset:Int):Result<Building, String> {
  final room = new Space("office", "Office", "work", 0, 0, 6000, 4000);
  final type = new bimkit.core.Assembly("type", "Partition", 120, [new bimkit.core.Layer("layer", "Block", 120)]);
  final door = new bimkit.core.Opening("door", "Entry", "door", offset, 900, 2100, 0);
  final wall = new bimkit.core.Wall("front", "Front", room.id, "south", "", type, 0, 0, false, 6000, [door], 0, 0);
  final level = new Storey("level", "Ground", 0, 3000, 3000, [room], [], [], [wall]);
  return Building.create("site-a", "Office", [level]);
}

@:test function hostedOpening():Void {
  Expect.that(wallModel(5100).unwrap().storeys[0].walls[0].span() == 6000);
  Expect.that(wallModel(5101).isErr());
}

@:test function baselineConnectivity():Void {
  final type = new bimkit.core.Assembly("type", "Partition", 120, [new bimkit.core.Layer("layer", "Block", 120)]);
  function wall(id:String, x:Int, y:Int, vertical:Bool, length:Int):bimkit.core.Wall
    return new bimkit.core.Wall(id, id, "office", "south", "", type, x, y, vertical, length, [], 60, 60);
  final run = wall("run", -5000, 0, false, 10000);
  final branch = wall("branch", -2000, 0, true, 2000);
  final crossing = wall("crossing", 1000, -2000, true, 4000);
  final next = wall("next", 5000, 0, false, 1000);
  final corner = wall("corner", -5000, 0, true, 2000);
  final network = new bimkit.core.WallNetwork([crossing, next, run, corner, branch]);
  final nodes = network.along("run");
  Expect.equal(nodes.length, 4);
  Expect.that(nodes[0].kind == Corner && nodes[1].kind == Tee && nodes[2].kind == Cross && nodes[3].kind == Straight);
  Expect.that(network.along("branch")[1].kind == FreeEnd && network.at(0, 0) == null);
  Expect.that(nodes[1].contacts[1].through() && nodes[1].contacts[1].along == 3000);
  Expect.equal(network.neighbors("run").join(","), "corner,branch,crossing,next");
  Expect.equal(network.neighbors("crossing").join(","), "run");
  final moved = new bimkit.core.WallNetwork([run, wall("branch", -1000, 0, true, 2000), corner, next, crossing]);
  Expect.equal(moved.along("run")[1].id, nodes[1].id);
  Expect.equal(moved.along("run")[1].x, -1000);
  Expect.equal(moved.along("unknown").length, 0);
}

@:test function connectedFootprint():Void {
  final wing = new bimkit.core.FootprintPart("wing", -2000, 0, 2000, 1500);
  final room = new Space("office", "Office", "work", 0, 0, 3000, 3000, [wing]);
  Expect.that(room.validateFootprint().isOk() && room.x == -2000 && room.width == 5000 && room.areaM2() == 12);
  final corner = new Space("office", "Office", "work", 0, 1500, 3000, 3000, [wing]);
  Expect.that(corner.validateFootprint().isErr());
  final foreign = new bimkit.core.FootprintPart("other", -2000, 0, 2000, 1500);
  final level = new Storey("level", "Ground", 0, 3000, 3000, [room], [], [new Slab("floor", room, 200, foreign)], []);
  Expect.that(Building.create("site", "Office", [level]).isErr());
}

@:test function sectionOpenings():Void {
  final building = wallModel(1500).unwrap();
  final front = new bimkit.core.Section(building, true, 0);
  // The cut removes host material, then projects the door frame and leaf into that opening.
  final host = front.faces.filter(face -> face.id == "front");
  Expect.equal(host.length, 3);
  Expect.that(!host.any(face -> face.contains(1500, 1000)));
  Expect.that(front.pick(1400, 1000) == "front" && front.pick(1500, 1000) == "door");
  Expect.that(front.pick(1700, 2100) == "front" && front.pick(2400, 0) == "front");
  final cross = new bimkit.core.Section(building, false, 1700);
  Expect.that(cross.left == -60 && cross.right == 60 && cross.pick(0, 2099) == "door"
    && cross.pick(0, 2100) == "front");
  Expect.that(new bimkit.core.Section(building, true, 60).faces.length == 0);
  Expect.that(new bimkit.core.Section(building, true, -60).faces.length == 3);
}

@:test function sectionStackedWindows():Void {
  final type = new bimkit.core.Assembly("type", "Partition", 121, [new bimkit.core.Layer("layer", "Block", 121)]);
  final lower = new bimkit.core.Opening("w1", "Lower", "window", 500, 1000, 800, 600);
  final upper = new bimkit.core.Opening("w2", "Upper", "window", 500, 1000, 400, 1800);
  final wall = new bimkit.core.Wall("wall", "Side", "", "", "", type, -300, -1000, true, 2500,
    [upper, lower], 60.5, 0);
  final level = new Storey("g", "Ground", -200, 3000, 2800, [], [], [], [wall]);
  final building = Building.create("site", "Office", [level]).unwrap();
  final parallel = new bimkit.core.Section(building, false, -300);
  Expect.that(parallel.left == -939.5 && parallel.right == 1500);
  final cross = new bimkit.core.Section(building, true, 0);
  Expect.that(cross.left == -360.5 && cross.right == -239.5);
  for (z in [0, 400, 1100, 1200, 1600, 2000, 2599]) {
    final solid = z < 400 || (z >= 1200 && z < 1600) || z >= 2000;
    final expected = solid ? "wall" : (z < 1200 ? "w1" : "w2");
    Expect.that(parallel.pick(0, z) == expected);
    Expect.that(cross.pick(-300, z) == expected);
    Expect.equal(cross.faces.any(face -> face.id == "wall" && face.contains(-300, z)), solid);
  }
  Expect.that(parallel.pick(0, 2600) == null);
}

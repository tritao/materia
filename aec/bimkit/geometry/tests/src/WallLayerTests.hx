import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.Roof;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.core.WallLayer;
import bimkit.geometry.LiveModel;
import cadkit.parametric.features.ToolCollectionFeature;
import std.test.Expect;

function house(form:String, depth:Int, door:Bool, frame:Int = 0, bars:Int = 0, mode:String = "", percent:Int = 0,
    tilt:Bool = false, handle:String = "none", ?insert:Opening):Building {
  final room = new Space("room", "Room", "work", 0, 0, 6000, 4000);
  final a = new Assembly("asm", "Wall", 200, [
    new Layer("wood", "Wood", depth),
    new Layer("brick", "Brick", 200 - depth)
  ]);
  final cuts = [insert ?? new Opening("win", "Window", "window", 500, 1000, 1200, 800, frame, bars, bars,
    mode == "double" ? "" : mode, percent,
    "aluminium", "end", tilt ? "tilt" : "turn")];
  if (door) cuts.push(new Opening("door", "Door", "door", 2000, 900, 2100, 0, 0, 0, 0,
    mode == "double" || mode == "sliding" ? mode : "single", percent, "timber", "start", "turn", 1, handle));
  final end = new Wall("end", "End", "room", "east", "", a, 6000, 0, true, 4000, cuts, 100, 100);
  final side = new Wall("side", "Side", "room", "south", "", a, 0, 0, false, 6000, [], -100, -100);
  final level = new Storey("level", "Ground", 0, 3000, 3000, [room], [], [], [end, side]);
  final spec = new bimkit.core.Roof.RoofSpec("roof", "Roof", "level", form, "x", 40, 200, 400);
  return Building.create("campus", "Campus", [level], [], [], form == "" ? [] : [spec]).unwrap();
}

function checkWalls(live:LiveModel):Void {
  final level = live.building.storeys[0];
  for (wall in level.walls) {
    final output = live.element(wall.id).output;
    final stack = output is ToolCollectionFeature ? cast(output, ToolCollectionFeature) : null;
    if (stack == null) throw new Exception("Missing layered wall");
    final parts = WallLayer.ordered(wall);
    Expect.equal(stack.labels[0], "wood");
    Expect.equal(stack.tools.length, 2);
    final head = Roof.headFor(live.building, wall);
    for (i in 0...stack.tools.length) {
      final solid = stack.tools[i].currentShape();
      if (solid == null) throw new Exception("Missing wall layer");
      Expect.that(solid.hasSolidBoundary());
      Expect.that(Math.abs(solid.volume() - parts[i].volume(wall, level.clearHeight, head)) < 0.1);
    }
  }
}

@:test function layeredHost():Void {
  final live = new LiveModel(house("gable", 80, true));
  defer live.close();
  final host = live.element("end"), window = live.element("win");
  checkWalls(live);
  live.apply(house("hip", 120, false));
  checkWalls(live);
  live.apply(house("", 120, true));
  checkWalls(live);
  Expect.that(live.element("end") == host && live.element("win") == window);
  Expect.that(live.model.undo());
  checkWalls(live);
  Expect.that(live.model.redo());
  checkWalls(live);
}

@:test function framedInserts():Void {
  final live = new LiveModel(house("", 80, true, 50, 1));
  defer live.close();
  final host = live.element("end"), window = live.element("win");
  final leaf = 790.0 * 2045;
  Expect.that(Math.abs(live.element("door").shape().volume() - ((900 * 2100 - leaf) * 90 + leaf * 40)) < 0.1);
  function checkWindow(clear:Float):Void {
    final expected = (1000 * 1200 - clear) * 90 + clear * 8;
    Expect.that(Math.abs(live.element("win").shape().volume() - expected) < 0.1);
    Expect.that(live.element("end") == host);
    checkWalls(live);
  }
  checkWindow(850 * 1050);
  live.apply(house("", 80, true, 60, 1));
  Expect.that(live.element("win") == window);
  checkWindow(820 * 1020);
  live.apply(house("", 80, true, 60, 2));
  checkWindow(760 * 960);
  Expect.that(live.model.undo());
  checkWindow(820 * 1020);
}

@:test function movingInserts():Void {
  final live = new LiveModel(house("", 80, true, 60, 1, "double"));
  defer live.close();
  final host = live.element("end");
  final volume = live.element("door").shape().volume();
  Expect.that(live.element("door").shape().subshapeCount(CadKit.ShapeKind.Solid) == 5);
  live.apply(house("", 80, true, 60, 1, "sliding", 0));
  final closed = live.element("door").shape().volume();
  // A 90 mm frame fits 30 mm sliding leaves, versus a single 40 mm hinged leaf.
  Expect.that(Math.abs(volume - closed - 790 * 2045 * 10) < 0.1);
  final window = live.element("win").shape().volume();
  live.apply(house("", 80, true, 60, 1, "sliding", 65));
  Expect.that(live.element("end") == host);
  Expect.that(Math.abs(live.element("win").shape().volume() - window) < 0.1);
  Expect.that(Math.abs(live.element("door").shape().volume() - closed) < 0.1);
  checkWalls(live);
}

@:test function sashPoses():Void {
  final live = new LiveModel(house("", 80, true, 60, 1, "casement", 0, false, "lever"));
  defer live.close();
  final volume = live.element("win").shape().volume();
  final wall = live.element("end");
  Expect.that(live.element("door").shape().subshapeCount(CadKit.ShapeKind.Solid) == 8);
  live.apply(house("", 80, true, 60, 1, "casement", 100, false, "lever"));
  Expect.that(live.element("win").shape().bounds().get_min().get_x() < 5150);
  Expect.that(Math.abs(live.element("win").shape().volume() - volume) < 0.1);
  live.apply(house("", 80, true, 60, 1, "tilt-and-turn", 100, true, "pull"));
  final low = live.element("win").shape().bounds().get_min().get_x();
  Expect.that(low > 5650 && low < 5850 && live.element("end") == wall);
  Expect.that(Math.abs(live.element("win").shape().volume() - volume) < 0.1);
  Expect.that(live.element("door").shape().subshapeCount(CadKit.ShapeKind.Solid) == 10);
  checkWalls(live);
}

@:test function recessedFrame():Void {
  function sample(position:String, details:Bool):Building {
    final o = new Opening("win", "Window", "window", 500, 1000, 1200, 800, frameDepth: 70, framePosition: position,
      setback: 35, lintelHeight: details ? 120 : 0, lintelBearing: 100, sillThickness: details ? 40 : 0,
      sillProjection: 30);
    return house("", 80, false, insert: o);
  }
  final live = new LiveModel(sample("custom", false));
  defer live.close();
  final host = live.element("end");
  final bounds = live.element("win").shape().bounds();
  Expect.that(Math.abs(bounds.get_max().get_x() - 6065) < 0.01 && Math.abs(bounds.get_min().get_x() - 5995) < 0.01);
  final volume = live.element("win").shape().volume();
  live.apply(sample("interior", true));
  checkWalls(live);
  final detailed = live.element("win").shape();
  Expect.that(Math.abs(detailed.volume() - volume - 1200 * 200 * 120 - 1000 * 230 * 40) < 0.1);
  Expect.that(Math.abs(detailed.bounds().get_max().get_x() - 6130) < 0.01 && live.element("end") == host);
  Expect.that(live.model.undo());
  checkWalls(live);
}

@:test function doorTrimAndSlab():Void {
  function trimmed(mode:String):Building {
    final room = new Space("room", "Room", "work", 0, 0, 5000, 4000);
    final assembly = new Assembly("asm", "Wall", 200, [new Layer("wood", "Wood", 200)]);
    final trim = new bimkit.core.DoorTrim("flat", "stepped", 70, 15, "timber", mode, 16, 8);
    final door = new Opening("door", "Door", "door", 1000, 900, 2100, 0, trim:);
    final wall = new Wall("side", "Side", "room", "south", "", assembly, 0, 0, false, 5000, [door], 0, 0);
    final slab = new bimkit.core.Slab("floor", room, 200);
    return Building.create("campus", "Campus",
      [new Storey("level", "Ground", 0, 3000, 3000, [room], [], [slab], [wall])]).unwrap();
  }
  final live = new LiveModel(trimmed("raised"));
  defer live.close();
  final volume = live.element("floor").shape().volume();
  final host = live.element("side");
  live.apply(trimmed("flush"));
  Expect.that(Math.abs(volume - live.element("floor").shape().volume() - 900 * 100 * 16) < 0.1);
  live.apply(trimmed("recessed"));
  Expect.that(Math.abs(volume - live.element("floor").shape().volume() - 900 * 100 * 24) < 0.1);
  Expect.that(live.element("side") == host);
  Expect.that(Math.abs(live.element("door").shape().bounds().get_min().get_z() + 24) < 0.01);
  Expect.that(live.model.undo() && live.model.undo());
  Expect.that(Math.abs(live.element("floor").shape().volume() - volume) < 0.1);
}

@:test function finishedDoorWallPocket():Void {
  function sample(base:Int):Building {
    final trim = new bimkit.core.DoorTrim(threshold: "recessed", thickness: 20, recess: 5);
    final door = new Opening("entry", "Entry", "door", 500, 900, 2100, base, trim:);
    return house("", 80, false, insert: door);
  }
  final live = new LiveModel(sample(90));
  defer live.close();
  checkWalls(live);
  live.apply(sample(10));
  checkWalls(live);
  live.apply(sample(0));
  checkWalls(live);
  Expect.that(live.model.undo());
  checkWalls(live);
}

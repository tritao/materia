import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Slab;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.geometry.GeometryIndex;
import bimkit.geometry.LiveModel;
import cadkit.parametric.features.ToolCollectionFeature;
import std.test.Expect;

function floors(deck:Int, finish:Int, reverse:Bool = false, label:String = "Oak"):Building {
  final room = new Space("office", "Office", "work", 100, 200, 6000, 4000);
  final hall = new Space("hall", "Hall", "work", 6100, 200, 3000, 4000);
  final layers = [new Layer("deck", "Deck", deck), new Layer("finish", label, finish)];
  if (reverse) layers.reverse();
  final assembly = new Assembly("floor", "Floor", deck + finish, layers);
  final slab = new Slab("panel", room, deck + finish, null, assembly);
  final level = new Storey("level", "Ground", 3200, 3000, 3000, [room, hall], [],
    [slab, new Slab("other", hall, 150)], []);
  return Building.create("campus", "Campus", [level]).unwrap();
}

function checkStack(live:LiveModel):Void {
  final panel = live.building.storeys[0].slabs[0];
  final member = live.element(panel.id);
  final output = member.output;
  final stack = output is ToolCollectionFeature ? cast(output, ToolCollectionFeature) : null;
  if (stack == null) throw new Exception("Missing floor layers");
  final base = live.model.cad.worldPlacement(member).location.plane.origin.z;
  Expect.equal(base + panel.thickness, 3200.0);
  Expect.equal(stack.tools.length, panel.layers.length);
  var sum = 0.0;
  for (i in 0...stack.tools.length) {
    final part = panel.layers[i];
    final solid = stack.tools[i].currentShape();
    if (solid == null) throw new Exception("Missing layer solid");
    Expect.equal(stack.labels[i], part.layer.id);
    Expect.that(solid.hasSolidBoundary());
    Expect.that(Math.abs(solid.bounds().get_min().get_z() - part.offset) < 0.001);
    Expect.that(Math.abs(solid.bounds().get_max().get_z() - part.offset - part.layer.thickness) < 0.001);
    Expect.that(Math.abs(solid.volume() - part.volume) < 0.01);
    sum += part.volume;
  }
  Expect.equal(sum, panel.volume());
  Expect.that(Math.abs(member.shape().volume() - sum) < 0.01);
}

@:test function layeredSlabSolids():Void {
  final original = floors(180, 20);
  final live = new LiveModel(original);
  final panel = live.element("panel");
  final other = live.element("other");
  checkStack(live);
  final changed = floors(160, 40);
  final first = new GeometryIndex(original);
  final second = new GeometryIndex(changed);
  Expect.that(!second.same(first, "panel") && second.same(first, "other"));
  Expect.that(second.prototype("panel") != first.prototype("panel"));
  Expect.that(new GeometryIndex(floors(160, 40, false, "Ash")).same(second, "panel"));
  live.apply(changed);
  Expect.that(live.element("panel") == panel);
  checkStack(live);
  live.apply(floors(200, 40));
  checkStack(live);
  live.apply(floors(200, 40, true));
  checkStack(live);
  Expect.that(live.model.undo() && live.element("panel") == panel);
  checkStack(live);
  Expect.that(live.model.redo() && live.element("other") == other);
  checkStack(live);
  live.close();
}

@:test function polygonFloorSolids():Void {
  function sample(deck:Int):Building {
    final path = [for (p in [[0, 0], [6000, 0], [4000, 4000], [0, 4000]])
      new bimkit.core.PolygonRoom.Corner("p" + p[0] + "y" + p[1], "Wall", p[0], p[1])];
    final assembly = new Assembly("stack", "Floor", 200, [
      new Layer("deck", "Deck", deck),
      new Layer("oak", "Oak", 200 - deck)
    ]);
    final room = bimkit.core.PolygonRoom.create("floor", "Studio", path, 200, 3200, 3000, 200, assembly).unwrap();
    return Building.create("building", "Studio",
      [new Storey("level", "Upper", 3200, 3000, 3000, [], [], [], [], [room])]).unwrap();
  }
  final before = sample(180), after = sample(160);
  Expect.that(!new GeometryIndex(before).same(new GeometryIndex(after), "floor"));
  final live = new LiveModel(before);
  defer live.close();
  function check():Void {
    final member = live.element("floor");
    final output = member.output;
    final stack = (output is ToolCollectionFeature ? cast(output, ToolCollectionFeature) : null)
      ?? throw new Exception("Missing polygon layers");
    final floor = live.building.storeys[0].polygons[0].parts[0];
    final courses = floor.layers();
    Expect.equal(live.model.cad.worldPlacement(member).location.plane.origin.z, 3000.0);
    Expect.equal(stack.tools.length, 2);
    for (i in 0...courses.length) {
      final solid = stack.tools[i].currentShape() ?? throw new Exception("Missing layer solid");
      Expect.equal(stack.labels[i], courses[i].layer.id);
      Expect.that(Math.abs(solid.bounds().get_min().get_z() - courses[i].offset) < 0.001);
      Expect.that(Math.abs(solid.volume() - courses[i].volume) < 0.01);
    }
    Expect.that(Math.abs(member.shape().volume() - floor.volume()) < 0.01);
  }
  check();
  live.apply(after);
  check();
  Expect.that(live.model.undo());
  check();
}

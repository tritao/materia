import materia.arch.AssemblyEdit;
import materia.arch.Plan;
import materia.bim.core.Opening;
import std.test.Expect;

function entrance(plan:Plan, id:String):Opening {
  final level = plan.levels[0];
  for (wall in level.walls) {
    for (o in wall.openings) {
      if (o.id == id) return o;
    }
  }
  for (room in level.polygons) {
    for (part in room.parts) {
      for (o in part.openings) {
        if (o.id == id) return o;
      }
    }
  }
  throw Exception('Missing opening #$id');
}

@:test function doorOnFinishedFloor():Void {
  final source = Embed.text("../../examples/room-finishes.hxon");
  final plan = Plan.load(source).unwrap();
  Expect.equal(entrance(plan, "b2").sill, 90);
  Expect.equal(entrance(plan, "b2").floorStep, 0);
  Expect.equal(entrance(plan, "c2").sill, 90);
  Expect.equal(entrance(plan, "c2").floorStep, 0);
  final uneven = Plan.load(source.replace("50mm material", "65mm material")).unwrap();
  final door = entrance(uneven, "c2");
  Expect.equal(door.sill, 105);
  Expect.equal(door.floorStep, 15);
  Expect.equal(door.height, 2100);
  Expect.equal(uneven.warnings(uneven.levels[0]).get("c2") ?? "", "Floor step of 15 mm");
  Expect.that(uneven.warnings(uneven.levels[0]).get("a2") == null);
  final bare = AssemblyEdit.assignFinish(plan, "a2", "").unwrap();
  Expect.equal(entrance(bare, "c2").floorStep, 90);
  final reset = AssemblyEdit.assignFinish(bare, "a1", "").unwrap();
  Expect.equal(entrance(reset, "c2").sill, 0);
  Expect.equal(entrance(reset, "b2").sill, 0);
  Expect.that(Plan.load(source.replace("height = 2100mm", "height = 2950mm")).isErr());
}

@:test function thresholdPocketDepth():Void {
  final source = Embed.text("../../examples/room-finishes.hxon").replace('door "Entrance" #b2 {',
    'door "Entrance" #b2 { threshold = "recessed" thresholdThickness = 20mm thresholdRecess = 5mm');
  final plan = Plan.load(source).unwrap();
  final door = entrance(plan, "b2");
  Expect.equal(door.cutBelow(), 25.0);
  Expect.equal(door.slabPocket(), 0.0);
  Expect.that(!plan.levels[0].slabs.exists(p -> p.pockets.length > 0));
  final thin = Plan.load(source.replace("thresholdThickness = 20mm", "thresholdThickness = 100mm")).unwrap();
  Expect.equal(entrance(thin, "b2").cutBelow(), 90.0);
  Expect.equal(entrance(thin, "b2").slabPocket(), 15.0);
  Expect.that(thin.levels[0].slabs.exists(p -> p.pockets.length == 1));
  final raised = Plan.load(source.replace('"recessed"', '"raised"')).unwrap();
  Expect.equal(entrance(raised, "b2").thresholdRise(), 20);
  Expect.equal(entrance(raised, "b2").cutBelow(), 0.0);
}

@:test function angledDoorStep():Void {
  final source = Embed.text("../../examples/shared-angled-wall.hxon")
    .replace('level "Ground"', 'assembly "Tiles" #e0 { layer "Tile" #e1 { thickness = 12mm } } level "Ground"')
    .replace('polygonRoom "Workshop" #a2 {', 'polygonRoom "Workshop" #a2 { floorFinish = "e0"');
  final plan = Plan.load(source).unwrap();
  Expect.equal(entrance(plan, "d1").sill, 0);
  Expect.equal(entrance(plan, "d2").sill, 12);
  Expect.equal(entrance(plan, "d2").floorStep, 12);
  Expect.equal(entrance(plan, "d3").sill, 900);
  final flush = source.replace('door "Connecting" #d2 {',
    'door "Connecting" #d2 { threshold = "flush" thresholdThickness = 10mm');
  Expect.equal(entrance(Plan.load(flush).unwrap(), "d2").cutBelow(), 10.0);
  Expect.that(Plan.load(flush.replace("thresholdThickness = 10mm", "thresholdThickness = 20mm")).isErr());
}

@:test function enclosedRoomDoorFloor():Void {
  final source = Embed.text("../../examples/enclosure.hxon").replace('slab = 200mm',
    'slab = 200mm room "Hall" #f1 { x = 1m y = 1m floorFinish = "e1" }');
  final plan = Plan.load(source).unwrap();
  Expect.equal(entrance(plan, "a7").sill, 120);
  Expect.equal(entrance(plan, "a7").floorStep, 0);
  Expect.equal(entrance(plan, "a8").sill, 900);
}

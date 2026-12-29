import materia.arch.Plan;
import materia.arch.PlanDrawing;
import materia.cabinetry.BaseCabinets;
import std.test.Expect;

/** The example kitchen: one 3200 mm wall, 100 mm thick, with four base cabinets from 250 mm along it. */
function kitchen(vertical:Bool, side:String):Plan {
  var source = Embed.text("../../../cabinetry/examples/kitchen.hxon").replace('side = "positive"', 'side = "$side"');
  if (vertical) source = source.replace("endX = 3200mm", "endX = 0mm").replace("endY = 0mm", "endY = 3200mm");
  return Plan.load(source).unwrap();
}

function pick(plan:Plan, x:Float, y:Float):String return PlanDrawing.element(plan.levels[0], x, y, 1) ?? "";

@:test function cabinetsPickTheirHostWall():Void {
  final plan = kitchen(false, "positive");
  // The first and last cabinets, and just inside the front edge.
  Expect.equal(pick(plan, 300, 300), "a1");
  Expect.equal(pick(plan, 2600, 300), "a1");
  Expect.equal(pick(plan, 1400, 609), "a1");
  // In front of the run, past either end and behind the wall.
  Expect.equal(pick(plan, 1400, 611), "");
  Expect.equal(pick(plan, 249, 300), "");
  Expect.equal(pick(plan, 2651, 300), "");
  Expect.equal(pick(plan, 1400, -300), "");
}

@:test function cabinetsPickOnEitherSideOfEitherAxis():Void {
  Expect.equal(pick(kitchen(false, "negative"), 1400, -300), "a1");
  Expect.equal(pick(kitchen(false, "negative"), 1400, 300), "");
  Expect.equal(pick(kitchen(true, "positive"), -300, 1400), "a1");
  Expect.equal(pick(kitchen(true, "positive"), 300, 1400), "");
  Expect.equal(pick(kitchen(true, "negative"), 300, 1400), "a1");
  Expect.equal(pick(kitchen(true, "negative"), -300, 1400), "");
}

/** The plan footprint must stay on the panels that the 3D model builds. */
@:test function footprintMatchesBuiltCabinets():Void {
  for (vertical in [false, true]) {
    for (side in ["positive", "negative"]) {
      final storey = kitchen(vertical, side).levels[0];
      final wall = storey.walls[0];
      var start = Math.POSITIVE_INFINITY;
      var end = Math.NEGATIVE_INFINITY;
      var low = Math.POSITIVE_INFINITY;
      var high = Math.NEGATIVE_INFINITY;
      for (part in BaseCabinets.parts(wall, storey)) {
        final c = part.component;
        start = Math.min(start, wall.startTrim + c.along);
        end = Math.max(end, wall.startTrim + c.along + c.width);
        low = Math.min(low, c.offset - c.depth / 2);
        high = Math.max(high, c.offset + c.depth / 2);
      }
      final area = PlanDrawing.cabinets(wall) ?? throw Exception("Missing cabinet footprint");
      // A wall's offsets run along its left normal, which points west from a vertical wall.
      Expect.equal(area.west, vertical ? -high : start);
      Expect.equal(area.east, vertical ? -low : end);
      Expect.equal(area.south, vertical ? start : low);
      Expect.equal(area.north, vertical ? end : high);
    }
  }
}

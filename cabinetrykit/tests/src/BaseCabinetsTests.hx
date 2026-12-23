import archkit.Plan;
import cabinetrykit.BaseCabinets;
import std.test.Expect;

function example():Plan return Plan.load(Embed.text("../../examples/kitchen.hxd")).unwrap();

@:test function partPlacementAndCutListFollowPlan():Void {
  final plan = example();
  final storey = plan.levels[0];
  final parts = BaseCabinets.parts(storey.walls[0], storey);
  Expect.equal(parts.length, 24);
  final left = parts[0];
  Expect.equal(left.component.along, 250.0);
  Expect.equal(left.component.offset, 330.0);
  final reference:Array<Array<Dynamic>> = cast haxe.Json.parse(Embed.text("../fixtures/freecad-base.json"));
  final expected = [for (row in reference)[for (value in row) '${value}'].join("|")];
  for (cabinet in 0...4) {
    final actual = [for (part in parts.slice(cabinet * 6, cabinet * 6 + 6))
      [
        part.component.id.split("/").pop() ?? "",
        part.material,
        '${part.length}',
        '${part.width}',
        '${part.thickness}'
      ].join("|")];
    Expect.equal(actual.join("\n"), expected.join("\n"));
  }
  final moved = plan.setLength("c1", "along", 500).unwrap();
  final updated = BaseCabinets.parts(moved.levels[0].walls[0], moved.levels[0]);
  Expect.equal(updated[0].component.along, 500.0);
  Expect.equal(updated[0].component.id, left.component.id);
  Expect.equal(BaseCabinets.cutList(moved.building), BaseCabinets.cutList(plan.building));
}

@:test function rejectsRunBeyondHost():Void {
  final moved = example().setLength("c1", "along", 900).unwrap();
  final rejected = try {
    BaseCabinets.cutList(moved.building);
    false;
  } catch (_:Exception) true;
  Expect.equal(rejected, true);
}

@:test function independentCabinetUsesWallRunBlanks():Void {
  final level = example().levels[0];
  final hosted = BaseCabinets.parts(level.walls[0],level);
  final local = BaseCabinets.standardParts("f102","Prep");
  Expect.equal(local.length,6);
  for (i in 0...6) {
    Expect.equal(local[i].length,hosted[i].length);
    Expect.equal(local[i].width,hosted[i].width);
    Expect.equal(local[i].thickness,hosted[i].thickness);
    Expect.equal(local[i].material,hosted[i].material);
    Expect.that(local[i].component.id.startsWith("f102/"));
  }
}

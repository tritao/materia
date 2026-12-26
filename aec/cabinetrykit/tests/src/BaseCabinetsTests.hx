import archkit.Plan;
import cabinetrykit.BaseCabinets;
import cabinetrykit.CabinetModel;
import cabinetrykit.KitchenCabinetBlueprint;
import std.json.Json;
import std.json.JsonValue;
import std.test.Expect;

function example():Plan return Plan.load(Embed.text("../../examples/kitchen.hxon")).unwrap();

function jsonText(value:JsonValue):String return switch value {
  case Text(s): s;
  case Bool(b): '$b';
  case Integer(i): '$i';
  case Number(f): '$f';
  case Null: "null";
  case _: value.toString();
}

@:test function partPlacementAndCutListFollowPlan():Void {
  final plan = example();
  final storey = plan.levels[0];
  final parts = BaseCabinets.parts(storey.walls[0], storey);
  Expect.equal(parts.length, 24);
  final left = parts[0];
  Expect.equal(left.component.along, 250.0);
  Expect.equal(left.component.offset, 330.0);
  final reference = Json.parse(Embed.text("../fixtures/freecad-base.json")).unwrap().asList()
    ?? throw new Exception("Expected array");
  final expected = [for (row in reference)
    [for (value in row.asList() ?? throw new Exception("Expected row")) jsonText(value)].join("|")];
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
  final reason = try {
    BaseCabinets.cutList(moved.building);
    "";
  } catch (error:Exception) error.message;
  Expect.equal(reason, "Kitchen base run does not fit its host wall");
}

@:test function independentCabinetUsesWallRunBlanks():Void {
  final level = example().levels[0];
  final hosted = BaseCabinets.parts(level.walls[0], level);
  final local = BaseCabinets.standardParts("f102", "Prep");
  Expect.equal(local.length, 6);
  for (i in 0...6) {
    Expect.equal(local[i].length, hosted[i].length);
    Expect.equal(local[i].width, hosted[i].width);
    Expect.equal(local[i].thickness, hosted[i].thickness);
    Expect.equal(local[i].material, hosted[i].material);
    Expect.that(local[i].component.id.startsWith("f102/"));
  }
}

@:test function standardBasePlanMatchesPartsAndBoardArea():Void {
  final plan = CabinetModel.plan(CabinetModel.standardBaseSpec());
  final parts = BaseCabinets.standardParts("std1", "Standard base");
  Expect.equal(plan.panelCount, 6);
  Expect.equal(parts.length, plan.panelCount);
  Expect.equal(plan.insideWidthMm, 564.0);
  Expect.equal(plan.overallHeightMm, 720.0);
  Expect.equal(plan.frontAreaM2, 0.0);
  Expect.equal(plan.boardAreaM2, BaseCabinets.boardAreaM2(parts));
  Expect.equal(CabinetModel.round3(plan.carcassAreaM2 + plan.backAreaM2), plan.boardAreaM2);
}

@:test function blueprintBatchCutListMatchesPanelParts():Void {
  final baseParams = KitchenCabinetBlueprint.defaultParams("base");
  final wallParams = KitchenCabinetBlueprint.defaultParams("wall_unit").with(doorStyle: "glazed");
  final tallParams = KitchenCabinetBlueprint.defaultParams("tall").with(width: 800mm, doorStyle: "shaker");

  final entries = [
    new BlueprintCabinetEntry("cab/base", "Base 600", baseParams, storey: "10", wall: "a1"),
    new BlueprintCabinetEntry("cab/wall", "Wall 600", wallParams, storey: "10", wall: "a1"),
    new BlueprintCabinetEntry("cab/tall", "Tall 800", tallParams, storey: "10", wall: "a2")
  ];

  final csv = BaseCabinets.cutListForBlueprints(entries);
  Expect.equal(csv, BaseCabinets.cutListForBlueprints(entries));

  final lines = csv.trim().split("\n");
  Expect.equal(lines[0], "storey,wall,part,material,length_mm,width_mm,thickness_mm");

  final expectedRows:Array<String> = [];
  for (i in 0...entries.length) {
    final entry = entries[i];
    final parts = BaseCabinets.fromBlueprint(entry.params, entry.id, entry.label, i + 1);
    Expect.equal(parts.length, KitchenCabinetBlueprint.panelParts(entry.params, entry.id, entry.label, i + 1).length);
    for (part in parts) {
      expectedRows.push('${entry.storey},${entry.wall},${part.component.id},${part.material},${part.length},${part.width},${part.thickness}');
    }
  }

  Expect.equal(lines.length, expectedRows.length + 1);
  for (i in 0...expectedRows.length) {
    Expect.equal(lines[i + 1], expectedRows[i]);
  }
}

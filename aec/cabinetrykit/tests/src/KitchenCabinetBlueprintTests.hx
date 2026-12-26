import cabinetrykit.KitchenCabinetBlueprint;
import componentkit.Blueprint;
import componentkit.ComponentRegistry;
import std.expression.Value;
import std.test.Expect;

function expectNumber(value:Null<Value>, expected:Float, dimension:String):Void {
  switch value {
    case Number(n, dim):
      Expect.equal(n, expected);
      Expect.equal(dim, dimension);
    default:
      throw new Exception('Expected Number($expected, "$dimension"), got $value');
  }
}

function expectText(value:Null<Value>, expected:String):Void {
  switch value {
    case Text(s): Expect.equal(s, expected);
    default: throw new Exception('Expected Text("$expected"), got $value');
  }
}

function facetField(bp:Blueprint, facetKind:String, fieldName:String):Null<Value> {
  final facet = bp.facet(facetKind);
  return facet == null ? null : facet.fields.get(fieldName);
}

function expectAllPosesValid(bp:Blueprint):Void {
  for (port in bp.ports) {
    switch port.anchor {
      case DatumFrame(pose): Expect.that(pose.isValid());
      case TopologyAnchor(target):
        Expect.that(target.feature != "");
        Expect.that(target.selector != "");
    }
  }
}

@:test function kitchenCabinetBlueprintDescriptorAndContract():Void {
  final desc = KitchenCabinetBlueprint.descriptor();
  Expect.equal(desc.id, "cabinetrykit.kitchen-cabinet");
  Expect.equal(desc.id, KitchenCabinetBlueprint.ID);
  Expect.that(desc.inputs.length > 0);
  final contract = desc.contract().unwrap();
  Expect.equal(contract.parameters.length, desc.inputs.length);

  final registry = new ComponentRegistry();
  registry.register(desc).unwrap();
  Expect.that(registry.has(KitchenCabinetBlueprint.ID));
}

@:test function kitchenCabinetBlueprintPortsAndConditionalPlinth():Void {
  final desc = KitchenCabinetBlueprint.descriptor();

  final base = desc.build(["kind" => Text("base")]).unwrap();
  Expect.that(!base.hasErrors());
  expectAllPosesValid(base);
  Expect.that(base.port("wall_mount") != null);
  Expect.that(base.port("counter_top") != null);
  Expect.that(base.port("cold_water") == null);
  Expect.that(base.port("power") == null);

  final sink = desc.build([
    "kind" => Text("sink_base"),
    "width" => Number(800.0, "length"),
    "doorStyle" => Text("shaker"),
    "facing" => Text("north")
  ]).unwrap();
  Expect.that(!sink.hasErrors());
  expectAllPosesValid(sink);
  for (portName in ["wall_mount", "counter_top", "cold_water", "hot_water", "waste"]) {
    Expect.that(sink.port(portName) != null);
  }
  Expect.that(sink.port("power") == null);
  final sinkCab = sink.facet("cabinetrykit.cabinetry") ?? throw new Exception("Missing cabinetry facet");
  expectText(sinkCab.fields.get("doorStyle"), "shaker");
  expectText(sinkCab.fields.get("facing"), "north");
  expectNumber(sinkCab.fields.get("doorCount"), 2.0, "");

  final hob = desc.build([
    "kind" => Text("hob_base"),
    "width" => Number(600.0, "length")
  ]).unwrap();
  Expect.that(!hob.hasErrors());
  Expect.that(hob.port("wall_mount") != null);
  Expect.that(hob.port("counter_top") != null);
  Expect.that(hob.port("power") != null);
  Expect.that(hob.port("cold_water") == null);

  final tall = desc.build(["kind" => Text("tall")]).unwrap();
  Expect.that(!tall.hasErrors());
  Expect.that(tall.port("wall_mount") != null);
  Expect.that(tall.port("counter_top") == null);

  // Wall unit hides plinthHeight and defaults it to 0; non-zero plinthHeight is rejected.
  final wallState = desc.describe(["kind" => Text("wall_unit")]);
  Expect.that(wallState.controls.get("plinthHeight")?.visible == false);
  final wallUnit = desc.build(["kind" => Text("wall_unit")]).unwrap();
  Expect.that(!wallUnit.hasErrors());
  expectNumber(facetField(wallUnit, "cabinetrykit.cabinetry", "plinthHeight"), 0.0, "length");
  Expect.that(desc.build([
    "kind" => Text("wall_unit"),
    "plinthHeight" => Number(100.0, "length")
  ]).isErr());

  // IFC and supply facets present
  expectText(facetField(sink, "archkit.ifc", "entity"), "IfcFurniture");
  Expect.that(sink.facet("cabinetrykit.supply") != null);

  // Hash determinism and drift detection
  final sinkAgain = desc.build([
    "kind" => Text("sink_base"),
    "width" => Number(800.0, "length"),
    "doorStyle" => Text("shaker"),
    "facing" => Text("north")
  ]).unwrap();
  final sinkEast = desc.build([
    "kind" => Text("sink_base"),
    "width" => Number(800.0, "length"),
    "doorStyle" => Text("shaker"),
    "facing" => Text("east")
  ]).unwrap();
  Expect.equal(sink.hash(), sinkAgain.hash());
  Expect.that(sink.hash() != sinkEast.hash());
  Expect.that(sink.hash() != hob.hash());
}

import materia.cad.authoring.CadPartFormatProvider;
import materia.cabinetry.BaseCabinets;
import materia.cabinetry.CabinetModel;
import materia.cabinetry.KitchenCabinetBlueprint;
import materia.cabinetry.KitchenCabinetBlueprint.KitchenCabinetBlueprintParams;
import materia.component.Blueprint;
import materia.component.ComponentRegistry;
import std.expression.Value;
import std.test.Expect;

function expectNumber(value:Null<Value>, expected:Float, dimension:String):Void {
  switch value {
    case Number(n, dim):
      Expect.equal(n, expected);
      Expect.equal(dim, dimension);
    default:
      throw Exception('Expected Number($expected, "$dimension"), got $value');
  }
}

function expectText(value:Null<Value>, expected:String):Void {
  switch value {
    case Text(s): Expect.equal(s, expected);
    default: throw Exception('Expected Text("$expected"), got $value');
  }
}

function facetField(bp:Blueprint, facetKind:String, fieldName:String):Null<Value> {
  final facet = bp.facet(facetKind);
  return facet?.fields?.get(fieldName);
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

  final registry = ComponentRegistry(CadPartFormatProvider());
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
  final sinkCab = sink.facet("cabinetrykit.cabinetry") ?? throw Exception("Missing cabinetry facet");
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

function inputsFor(params:KitchenCabinetBlueprintParams):Map<String, Value> {
  return [
    "kind" => Text(params.kind),
    "width" => Number(params.width.toMm(), "length"),
    "depth" => Number(params.depth.toMm(), "length"),
    "height" => Number(params.height.toMm(), "length"),
    "plinthHeight" => Number(params.plinthHeight.toMm(), "length"),
    "doorStyle" => Text(params.doorStyle),
    "facing" => Text(params.facing)
  ];
}

function featureList(bp:Blueprint):Array<BlueprintFeature> {
  return switch bp.body {
    case Part(Features(features)): [for (f in features) f];
    default: throw Exception("Expected FeatureGraph body");
  };
}

function findFeature(features:Array<BlueprintFeature>, id:String):Null<BlueprintFeature>
  return features.find(f -> f.id == id);

@:test function unifiedCabinetModelParityAcrossAllKinds():Void {
  final desc = KitchenCabinetBlueprint.descriptor();
  final cases:Array<{
    id:String,
    params:KitchenCabinetBlueprintParams,
    expectedDoors:Int,
    expectedHinges:Int,
    expectedShelves:Int,
    expectedPanels:Int,
    hasPlinth:Bool,
    hasStretchers:Bool,
    cutoutId:Null<String>
  }> = [
    {
      id: "base_600",
      params: KitchenCabinetBlueprint.defaultParams("base"),
      expectedDoors: 1,
      expectedHinges: 2,
      expectedShelves: 1,
      expectedPanels: 8,
      hasPlinth: true,
      hasStretchers: false,
      cutoutId: null
    },
    {
      id: "sink_800",
      params: KitchenCabinetBlueprint.defaultParams("sink_base").with(width: 800mm, doorStyle: "shaker",
        facing: "north"),
      expectedDoors: 2,
      expectedHinges: 4,
      expectedShelves: 0,
      expectedPanels: 9,
      hasPlinth: true,
      hasStretchers: true,
      cutoutId: "sink_cutout"
    },
    {
      id: "hob_600",
      params: KitchenCabinetBlueprint.defaultParams("hob_base").with(doorStyle: "handleless"),
      expectedDoors: 1,
      expectedHinges: 2,
      expectedShelves: 1,
      expectedPanels: 9,
      hasPlinth: true,
      hasStretchers: true,
      cutoutId: "hob_cutout"
    },
    {
      id: "wall_600",
      params: KitchenCabinetBlueprint.defaultParams("wall_unit").with(doorStyle: "glazed"),
      expectedDoors: 1,
      expectedHinges: 2,
      expectedShelves: 2,
      expectedPanels: 8,
      hasPlinth: false,
      hasStretchers: false,
      cutoutId: null
    },
    {
      id: "tall_900",
      params: KitchenCabinetBlueprint.defaultParams("tall").with(width: 900mm, height: 2100mm, doorStyle: "shaker"),
      expectedDoors: 2,
      expectedHinges: 8,
      expectedShelves: 4,
      expectedPanels: 12,
      hasPlinth: true,
      hasStretchers: false,
      cutoutId: null
    }
  ];

  for (c in cases) {
    final bp = desc.build(inputsFor(c.params)).unwrap();
    final plan = KitchenCabinetBlueprint.plan(c.params);
    final parts = KitchenCabinetBlueprint.panelParts(c.params, c.id, c.id);
    final fromBase = BaseCabinets.fromBlueprint(c.params, c.id, c.id);

    // Exact part-by-part parity between KitchenCabinetBlueprint.panelParts and BaseCabinets.fromBlueprint.
    Expect.equal(parts.length, c.expectedPanels);
    Expect.equal(fromBase.length, parts.length);
    for (i in 0...parts.length) {
      Expect.equal(fromBase[i].component.id, parts[i].component.id);
      Expect.equal(fromBase[i].blank(), parts[i].blank());
      Expect.equal(fromBase[i].length, parts[i].length);
      Expect.equal(fromBase[i].width, parts[i].width);
      Expect.equal(fromBase[i].thickness, parts[i].thickness);
      Expect.equal(fromBase[i].material, parts[i].material);
    }

    // Exact board-area, count, and hardware parity across Blueprint facets, CabinetPlan, and CNC parts.
    final areaFromParts = BaseCabinets.boardAreaM2(parts);
    Expect.equal(plan.boardAreaM2, areaFromParts);
    Expect.equal(plan.doorCount, c.expectedDoors);
    Expect.equal(plan.hingeCount, c.expectedHinges);
    Expect.equal(plan.shelfCount, c.expectedShelves);
    Expect.equal(plan.shelfPinCount, c.expectedShelves * 4);
    Expect.equal(plan.panelCount, c.expectedPanels);

    expectNumber(facetField(bp, "cabinetrykit.cabinetry", "boardAreaM2"), areaFromParts, "area");
    expectNumber(facetField(bp, "cabinetrykit.supply", "boardAreaM2"), areaFromParts, "area");
    expectNumber(facetField(bp, "cabinetrykit.cabinetry", "panelCount"), c.expectedPanels * 1.0, "");
    expectNumber(facetField(bp, "cabinetrykit.supply", "panelCount"), c.expectedPanels * 1.0, "");
    expectNumber(facetField(bp, "cabinetrykit.cabinetry", "doorCount"), c.expectedDoors * 1.0, "");
    expectNumber(facetField(bp, "cabinetrykit.supply", "hingeCount"), c.expectedHinges * 1.0, "");
    expectNumber(facetField(bp, "cabinetrykit.cabinetry", "shelfCount"), c.expectedShelves * 1.0, "");
    expectNumber(facetField(bp, "cabinetrykit.supply", "shelfCount"), c.expectedShelves * 1.0, "");
    expectNumber(facetField(bp, "cabinetrykit.supply", "shelfPinCount"), c.expectedShelves * 4.0, "");
    expectNumber(facetField(bp, "cabinetrykit.cabinetry", "edgeBandingM"), plan.edgeBandingM, "length");
    expectNumber(facetField(bp, "cabinetrykit.supply", "edgeBandingM"), plan.edgeBandingM, "length");
    Expect.that(plan.edgeBandingM > 0.0);

    // Panel role counts match door/shelf/plinth/stretcher expectations.
    final frontMat = 'front-${c.params.doorStyle}';
    Expect.equal(parts.count(p -> p.material == frontMat), c.expectedDoors);
    Expect.equal(parts.count(p -> p.component.id.contains("/shelf_")), c.expectedShelves);
    Expect.equal(parts.exists(p -> p.component.id == '${c.id}/plinth'), c.hasPlinth);
    Expect.equal(parts.exists(p -> p.component.id == '${c.id}/top_front_rail'), c.hasStretchers);
    Expect.equal(parts.exists(p -> p.component.id == '${c.id}/top_back_rail'), c.hasStretchers);
    Expect.equal(parts.exists(p -> p.component.id == '${c.id}/top'), !c.hasStretchers);

    // 3D FeatureGraph geometry matches CabinetPlan panels and cutout.
    final features = featureList(bp);
    final carcass = findFeature(features, "carcass") ?? throw Exception("Missing carcass feature");
    expectNumber(carcass.fields.get("x"), c.params.width.toMm(), "length");
    expectNumber(carcass.fields.get("y"), c.params.depth.toMm(), "length");
    expectNumber(carcass.fields.get("z"), c.params.height.toMm(), "length");
    expectNumber(carcass.fields.get("oz"), plan.baseZMm, "length");
    Expect.equal(findFeature(features, "plinth") != null, c.hasPlinth);

    for (panel in plan.panels) {
      if (panel.key.startsWith("shelf_") || panel.key.startsWith("door_")) {
        final feat = findFeature(features, panel.key) ?? throw Exception('Missing 3D feature ${panel.key}');
        expectNumber(feat.fields.get("x"), panel.sizeX, "length");
        expectNumber(feat.fields.get("y"), panel.sizeY, "length");
        expectNumber(feat.fields.get("z"), panel.sizeZ, "length");
        expectNumber(feat.fields.get("ox"), panel.x, "length");
        expectNumber(feat.fields.get("oy"), panel.y, "length");
        expectNumber(feat.fields.get("oz"), panel.z, "length");
      }
    }

    final cutoutId = c.cutoutId;
    if (cutoutId != null) {
      final cutout = plan.cutout ?? throw Exception('Expected cutout $cutoutId');
      Expect.equal(cutout.id, cutoutId);
      final feat = findFeature(features, cutoutId) ?? throw Exception('Missing cutout feature $cutoutId');
      Expect.equal(feat.kind, "cut");
      expectText(feat.fields.get("target"), "carcass");
      expectNumber(feat.fields.get("x"), cutout.x, "length");
      expectNumber(feat.fields.get("y"), cutout.y, "length");
      expectNumber(feat.fields.get("z"), cutout.z, "length");
      expectNumber(feat.fields.get("oz"), cutout.oz, "length");
    } else {
      Expect.that(plan.cutout == null);
      Expect.that(findFeature(features, "sink_cutout") == null);
      Expect.that(findFeature(features, "hob_cutout") == null);
    }

    // Single-cabinet CSV cut list matches exact CNC parts.
    final csvLines = KitchenCabinetBlueprint.cutList(c.params, c.id, c.id, "10", "w1").trim().split("\n");
    Expect.equal(csvLines.length, parts.length + 1);
    Expect.equal(csvLines[0], "storey,wall,part,material,length_mm,width_mm,thickness_mm");
    for (i in 0...parts.length) {
      final p = parts[i];
      Expect.equal(csvLines[i + 1], '10,w1,${p.component.id},${p.material},${p.length},${p.width},${p.thickness}');
    }
  }
}

@:test function sinkAndHobWarningsAndWallUnitDefaults():Void {
  final desc = KitchenCabinetBlueprint.descriptor();

  final compactSink = desc.build([
    "kind" => Text("sink_base"),
    "width" => Number(500.0, "length")
  ]).unwrap();
  Expect.that(compactSink.findings.exists(f -> f.code == "kitchen-cabinet.sink-width"));

  final shallowHob = desc.build([
    "kind" => Text("hob_base"),
    "depth" => Number(540.0, "length")
  ]).unwrap();
  Expect.that(shallowHob.findings.exists(f -> f.code == "kitchen-cabinet.hob-depth"));

  // Direct CabinetPlan for wall_unit ignores any non-zero plinthHeight and mounts at wall-unit elevation.
  final wallPlan = KitchenCabinetBlueprint.plan(KitchenCabinetBlueprintParams(kind: "wall_unit",
    depth: 350mm, plinthHeight: 150mm));
  Expect.equal(wallPlan.effectivePlinthHeightMm, 0.0);
  Expect.equal(wallPlan.baseZMm, CabinetModel.WALL_UNIT_ELEVATION_MM);
  Expect.equal(wallPlan.overallHeightMm, 720.0);
  Expect.that(!wallPlan.panels.exists(p -> p.key == "plinth"));
}

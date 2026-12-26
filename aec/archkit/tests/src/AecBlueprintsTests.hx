import archkit.AecComponentRegistry;
import archkit.ElectricalCabinetBlueprint;
import archkit.HvacUnitBlueprint;
import archkit.KitchenCabinetBlueprint;
import archkit.SanitaryFixtureBlueprint;
import archkit.ServiceFrameBlueprint;
import archkit.WindowBlueprint;
import componentkit.Blueprint;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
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

function expectBool(value:Null<Value>, expected:Bool):Void {
  switch value {
    case Boolean(b): Expect.equal(b, expected);
    default: throw new Exception('Expected Boolean($expected), got $value');
  }
}

function expectPositiveNumber(value:Null<Value>):Float {
  return switch value {
    case Number(n, _) if (Math.isFinite(n) && n > 0.0): n;
    default: throw new Exception('Expected positive number, got $value');
  };
}

function facetField(bp:Blueprint, facetKind:String, fieldName:String):Null<Value> {
  final facet = bp.facet(facetKind);
  return facet == null ? null : facet.fields.get(fieldName);
}

function portKind(bp:Blueprint, portName:String):String {
  final port = bp.port(portName) ?? throw new Exception('Missing port "$portName"');
  return port.kind;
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

@:test function registryRegistersAllAecDescriptorsAndDerivesContracts():Void {
  final registry = AecComponentRegistry.create();
  final expectedIds = [
    "archkit.window",
    "archkit.door",
    "archkit.hvac_unit",
    "archkit.electrical_cabinet",
    "archkit.sanitary_fixture",
    "archkit.kitchen_cabinet",
    "archkit.service_frame"
  ];
  Expect.equal(AecComponentRegistry.ids().length, expectedIds.length);
  Expect.equal(registry.list().length, expectedIds.length);

  for (id in expectedIds) {
    Expect.that(registry.has(id));
    final desc = registry.resolve(id).unwrap();
    Expect.equal(desc.id, id);
    Expect.that(desc.inputs.length > 0);
    // Every StructDescriptor-backed component must produce a valid ComponentContract.
    final contract = desc.contract().unwrap();
    Expect.equal(contract.parameters.length, desc.inputs.length);
  }

  // Missing component ID and mismatched version return Err cleanly.
  Expect.that(AecComponentRegistry.build("archkit.nonexistent", new Map()).isErr());
  Expect.that(AecComponentRegistry.build(AecComponentRegistry.HVAC_UNIT, new Map(), null, "9.9").isErr());

  // Window builds cleanly via registry when required host wallDepth is provided, and fails when omitted.
  Expect.that(AecComponentRegistry.build(AecComponentRegistry.WINDOW, new Map()).isErr());
  final winBp = AecComponentRegistry.build(AecComponentRegistry.WINDOW, new Map(), WindowBlueprint.host(220.0))
    .unwrap();
  Expect.equal(winBp.componentId, WindowBlueprint.ID);
  Expect.that(!winBp.hasErrors());

  // Scoped registry fork isolates project-local registrations.
  final forked = registry.fork();
  final custom = new ComponentDescriptor("archkit.custom_probe", "Probe", "1.0", Code, [], [],
    (_, _) -> Ok(new Blueprint("archkit.custom_probe", "1.0", FeatureGraph([]), [], [], [])));
  Expect.that(forked.register(custom).isOk());
  Expect.that(forked.has("archkit.custom_probe"));
  Expect.that(!registry.has("archkit.custom_probe"));
}

@:test function hvacUnitBlueprintSchemaPortsFacetsAndHashDrift():Void {
  final desc = HvacUnitBlueprint.descriptor();
  Expect.equal(desc.id, "archkit.hvac_unit");
  Expect.equal(desc.hostInputs.length, 1);
  Expect.equal(desc.hostInputs[0].name, "wallDepth");

  final kindSpec = desc.input("kind") ?? throw new Exception("Missing kind spec");
  Expect.that(kindSpec.hints.choices.contains("indoor") && kindSpec.hints.choices.contains("outdoor"));
  final capSpec = desc.input("capacityBtu") ?? throw new Exception("Missing capacityBtu spec");
  Expect.that(capSpec.hints.minimum == 6000.0 && capSpec.hints.maximum == 36000.0);

  final indoor = AecComponentRegistry.build(AecComponentRegistry.HVAC_UNIT, [
    "kind" => Text("indoor"),
    "capacityBtu" => Number(12000.0, "")
  ], HvacUnitBlueprint.host(250.0)).unwrap();
  Expect.that(!indoor.hasErrors());
  expectAllPosesValid(indoor);

  // Typed MEP ports
  for (portName in ["power", "refrigerant_liquid", "refrigerant_gas", "condensate", "wall_mount"]) {
    Expect.that(indoor.port(portName) != null);
  }
  Expect.equal(portKind(indoor, "power"), "archkit.mep.electrical");
  Expect.equal(portKind(indoor, "refrigerant_liquid"), "archkit.mep.refrigerant");
  Expect.equal(portKind(indoor, "refrigerant_gas"), "archkit.mep.refrigerant");
  Expect.equal(portKind(indoor, "condensate"), "archkit.mep.condensate");

  // Typed facets
  final thermal = indoor.facet("archkit.thermal") ?? throw new Exception("Missing thermal facet");
  expectText(thermal.fields.get("kind"), "indoor");
  expectNumber(thermal.fields.get("capacityBtu"), 12000.0, "");
  expectPositiveNumber(thermal.fields.get("coolingKw"));

  final electrical = indoor.facet("archkit.electrical") ?? throw new Exception("Missing electrical facet");
  expectNumber(electrical.fields.get("voltage"), 230.0, "voltage");
  expectBool(electrical.fields.get("dedicatedCircuit"), true);

  final ifc = indoor.facet("archkit.ifc") ?? throw new Exception("Missing ifc facet");
  expectText(ifc.fields.get("entity"), "IfcUnitaryEquipment");
  expectText(ifc.fields.get("predefinedType"), "SPLITSYSTEM");

  final supply = indoor.facet("archkit.supply") ?? throw new Exception("Missing supply facet");
  expectText(supply.fields.get("category"), "hvac");
  expectText(supply.fields.get("unit"), "ea");

  // Outdoor condenser applies dynamic defaults and maps to IfcCondenser
  final outdoor = AecComponentRegistry.build(AecComponentRegistry.HVAC_UNIT, [
    "kind" => Text("outdoor"),
    "capacityBtu" => Number(18000.0, "")
  ]).unwrap();
  Expect.that(!outdoor.hasErrors());
  expectText(facetField(outdoor, "archkit.ifc", "entity"), "IfcCondenser");

  // Invalid wallDepth fails cleanly; thin wall emits warning finding
  Expect.that(AecComponentRegistry.build(AecComponentRegistry.HVAC_UNIT, new Map(), HvacUnitBlueprint.host(0.0))
    .isErr());
  final thinWall = AecComponentRegistry.build(AecComponentRegistry.HVAC_UNIT, ["kind" => Text("indoor")],
    HvacUnitBlueprint.host(80.0)).unwrap();
  Expect.that(thinWall.findings.exists(f -> f.code == "hvac.wall-depth" && f.severity == Warning));

  // Hash determinism and drift detection
  final indoorAgain = AecComponentRegistry.build(AecComponentRegistry.HVAC_UNIT, [
    "kind" => Text("indoor"),
    "capacityBtu" => Number(12000.0, "")
  ], HvacUnitBlueprint.host(250.0)).unwrap();
  final indoorWall300 = AecComponentRegistry.build(AecComponentRegistry.HVAC_UNIT, [
    "kind" => Text("indoor"),
    "capacityBtu" => Number(12000.0, "")
  ], HvacUnitBlueprint.host(300.0)).unwrap();
  final indoorSilver = AecComponentRegistry.build(AecComponentRegistry.HVAC_UNIT, [
    "kind" => Text("indoor"),
    "capacityBtu" => Number(12000.0, ""),
    "finish" => Text("silver")
  ], HvacUnitBlueprint.host(250.0)).unwrap();
  Expect.equal(indoor.hash(), indoorAgain.hash());
  Expect.that(indoor.hash() != indoorWall300.hash());
  Expect.that(indoor.hash() != indoorSilver.hash());
  Expect.that(indoor.hash() != outdoor.hash());
}

@:test function electricalCabinetBlueprintPortsFacetsAndRecessItedFindings():Void {
  final desc = ElectricalCabinetBlueprint.descriptor();
  Expect.equal(desc.id, "archkit.electrical_cabinet");

  // describe() toggles circuits vs outlets visibility by kind
  final distState = desc.describe(["kind" => Text("distribution")]);
  Expect.that(distState.controls.get("circuits")?.visible == true);
  Expect.that(distState.controls.get("outlets")?.visible == false);
  final itedState = desc.describe(["kind" => Text("ited_ati")]);
  Expect.that(itedState.controls.get("circuits")?.visible == false);
  Expect.that(itedState.controls.get("outlets")?.visible == true);

  // Distribution board
  final board = AecComponentRegistry.build(AecComponentRegistry.ELECTRICAL_CABINET, [
    "kind" => Text("distribution"),
    "circuits" => Number(20.0, ""),
    "depth" => Number(140.0, "length"),
    "recessed" => Boolean(true)
  ], ElectricalCabinetBlueprint.host(200.0)).unwrap();
  Expect.that(!board.hasErrors());
  expectAllPosesValid(board);
  Expect.that(board.port("mains_in") != null);
  Expect.that(board.port("circuits_out") != null);
  Expect.that(board.port("street_conduit") == null);
  Expect.that(board.port("roof_conduit") == null);
  expectText(facetField(board, "archkit.ifc", "entity"), "IfcElectricDistributionBoard");
  expectBool(facetField(board, "archkit.electrical", "fitsWall"), true);
  Expect.that(board.facet("archkit.supply") != null);

  // Compliant ITED ATI cabinet
  final atiOk = AecComponentRegistry.build(AecComponentRegistry.ELECTRICAL_CABINET, [
    "kind" => Text("ited_ati"),
    "width" => Number(400.0, "length"),
    "height" => Number(500.0, "length"),
    "depth" => Number(150.0, "length"),
    "recessed" => Boolean(true),
    "outlets" => Number(10.0, "")
  ], ElectricalCabinetBlueprint.host(200.0)).unwrap();
  Expect.that(!atiOk.hasErrors());
  expectAllPosesValid(atiOk);
  for (portName in ["mains_in", "circuits_out", "street_conduit", "roof_conduit"]) {
    Expect.that(atiOk.port(portName) != null);
  }
  expectText(facetField(atiOk, "archkit.ifc", "entity"), "IfcCommunicationsAppliance");
  final okVol = expectPositiveNumber(facetField(atiOk, "archkit.electrical", "internalVolumeDm3"));
  Expect.that(okVol >= 5.0);

  // Finding 1: recessed cabinet depth exceeds host wallDepth
  final tooDeep = AecComponentRegistry.build(AecComponentRegistry.ELECTRICAL_CABINET, [
    "kind" => Text("ited_ati"),
    "depth" => Number(150.0, "length"),
    "recessed" => Boolean(true)
  ], ElectricalCabinetBlueprint.host(120.0)).unwrap();
  Expect.that(tooDeep.hasErrors());
  Expect.that(tooDeep.findings.exists(f -> f.code == "electrical-cabinet.recess-depth" && f.severity == Error));
  expectBool(facetField(tooDeep, "archkit.electrical", "fitsWall"), false);

  // Surface-mounted on the same thin wall does not trigger recess-depth error
  final surfaceOk = AecComponentRegistry.build(AecComponentRegistry.ELECTRICAL_CABINET, [
    "kind" => Text("ited_ati"),
    "depth" => Number(150.0, "length"),
    "recessed" => Boolean(false)
  ], ElectricalCabinetBlueprint.host(120.0)).unwrap();
  Expect.that(!surfaceOk.hasErrors());

  // Finding 2: ITED ATI internal volume < 5 dm3 triggers error finding
  final tinyAti = AecComponentRegistry.build(AecComponentRegistry.ELECTRICAL_CABINET, [
    "kind" => Text("ited_ati"),
    "width" => Number(200.0, "length"),
    "height" => Number(250.0, "length"),
    "depth" => Number(100.0, "length"),
    "recessed" => Boolean(false)
  ]).unwrap();
  Expect.that(tinyAti.hasErrors());
  Expect.that(tinyAti.findings.exists(f -> f.code == "electrical-cabinet.ited-volume" && f.severity == Error));
  Expect.that(tinyAti.findings.exists(f -> f.code == "electrical-cabinet.ited-active-space" && f.severity == Error));

  // Hash determinism and drift
  final boardAgain = AecComponentRegistry.build(AecComponentRegistry.ELECTRICAL_CABINET, [
    "kind" => Text("distribution"),
    "circuits" => Number(20.0, ""),
    "depth" => Number(140.0, "length"),
    "recessed" => Boolean(true)
  ], ElectricalCabinetBlueprint.host(200.0)).unwrap();
  final boardMoreCircuits = AecComponentRegistry.build(AecComponentRegistry.ELECTRICAL_CABINET, [
    "kind" => Text("distribution"),
    "circuits" => Number(24.0, ""),
    "depth" => Number(140.0, "length"),
    "recessed" => Boolean(true)
  ], ElectricalCabinetBlueprint.host(200.0)).unwrap();
  Expect.equal(board.hash(), boardAgain.hash());
  Expect.that(board.hash() != boardMoreCircuits.hash());
  Expect.that(board.hash() != atiOk.hash());
}

@:test function sanitaryFixtureBlueprintCoversAllKindsPortsFacetsAndHashes():Void {
  final desc = SanitaryFixtureBlueprint.descriptor();
  Expect.equal(desc.id, "archkit.sanitary_fixture");
  final kindSpec = desc.input("kind") ?? throw new Exception("Missing kind spec");
  Expect.equal(kindSpec.hints.choices.length, 6);

  final cases = [
    {kind: "wc", cold: true, hot: false, waste: true, power: false, ifc: "IfcSanitaryTerminal"},
    {kind: "basin", cold: true, hot: true, waste: true, power: false, ifc: "IfcSanitaryTerminal"},
    {kind: "shower", cold: true, hot: true, waste: true, power: false, ifc: "IfcSanitaryTerminal"},
    {kind: "towel_heater", cold: false, hot: false, waste: false, power: true, ifc: "IfcSpaceHeater"},
    {kind: "washer", cold: true, hot: false, waste: true, power: true, ifc: "IfcElectricAppliance"},
    {kind: "water_heater", cold: true, hot: true, waste: true, power: true, ifc: "IfcBoiler"}
  ];

  final seenHashes = new Map<String, Bool>();
  for (c in cases) {
    final bp = AecComponentRegistry.build(AecComponentRegistry.SANITARY_FIXTURE, ["kind" => Text(c.kind)]).unwrap();
    Expect.that(!bp.hasErrors());
    expectAllPosesValid(bp);

    Expect.equal(bp.port("cold_water") != null, c.cold);
    Expect.equal(bp.port("hot_water") != null, c.hot);
    Expect.equal(bp.port("waste") != null, c.waste);
    Expect.equal(bp.port("power") != null, c.power);

    final plumbing = bp.facet("archkit.plumbing") ?? throw new Exception("Missing plumbing facet");
    expectText(plumbing.fields.get("kind"), c.kind);
    expectBool(plumbing.fields.get("needsColdWater"), c.cold);
    expectBool(plumbing.fields.get("needsHotWater"), c.hot);
    expectBool(plumbing.fields.get("needsWaste"), c.waste);
    expectBool(plumbing.fields.get("needsPower"), c.power);

    final ifc = bp.facet("archkit.ifc") ?? throw new Exception("Missing ifc facet");
    expectText(ifc.fields.get("entity"), c.ifc);
    Expect.that(bp.facet("archkit.supply") != null);

    // Determinism and uniqueness across kinds
    final again = AecComponentRegistry.build(AecComponentRegistry.SANITARY_FIXTURE, ["kind" => Text(c.kind)]).unwrap();
    Expect.equal(bp.hash(), again.hash());
    Expect.that(!seenHashes.exists(bp.hash()));
    seenHashes.set(bp.hash(), true);
  }

  // Input change alters hash
  final basin600 = AecComponentRegistry.build(AecComponentRegistry.SANITARY_FIXTURE, [
    "kind" => Text("basin"),
    "width" => Number(600.0, "length")
  ]).unwrap();
  final basin800 = AecComponentRegistry.build(AecComponentRegistry.SANITARY_FIXTURE, [
    "kind" => Text("basin"),
    "width" => Number(800.0, "length")
  ]).unwrap();
  Expect.that(basin600.hash() != basin800.hash());
}

@:test function kitchenCabinetBlueprintCoversAllKindsPortsFacetsAndDynamicControls():Void {
  final base = AecComponentRegistry.build(AecComponentRegistry.KITCHEN_CABINET, ["kind" => Text("base")]).unwrap();
  Expect.that(!base.hasErrors());
  expectAllPosesValid(base);
  Expect.that(base.port("wall_mount") != null);
  Expect.that(base.port("counter_top") != null);
  Expect.that(base.port("cold_water") == null);
  Expect.that(base.port("power") == null);

  final sink = AecComponentRegistry.build(AecComponentRegistry.KITCHEN_CABINET, [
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
  final sinkCab = sink.facet("archkit.cabinetry") ?? throw new Exception("Missing cabinetry facet");
  expectText(sinkCab.fields.get("doorStyle"), "shaker");
  expectText(sinkCab.fields.get("facing"), "north");
  expectNumber(sinkCab.fields.get("doorCount"), 2.0, "");

  final hob = AecComponentRegistry.build(AecComponentRegistry.KITCHEN_CABINET, [
    "kind" => Text("hob_base"),
    "width" => Number(600.0, "length")
  ]).unwrap();
  Expect.that(!hob.hasErrors());
  Expect.that(hob.port("wall_mount") != null);
  Expect.that(hob.port("counter_top") != null);
  Expect.that(hob.port("power") != null);
  Expect.that(hob.port("cold_water") == null);

  final tall = AecComponentRegistry.build(AecComponentRegistry.KITCHEN_CABINET, ["kind" => Text("tall")]).unwrap();
  Expect.that(!tall.hasErrors());
  Expect.that(tall.port("wall_mount") != null);
  Expect.that(tall.port("counter_top") == null);

  // Wall unit hides plinthHeight and defaults it to 0; non-zero plinthHeight is rejected.
  final wallState = KitchenCabinetBlueprint.descriptor().describe(["kind" => Text("wall_unit")]);
  Expect.that(wallState.controls.get("plinthHeight")?.visible == false);
  final wallUnit = AecComponentRegistry.build(AecComponentRegistry.KITCHEN_CABINET, ["kind" => Text("wall_unit")])
    .unwrap();
  Expect.that(!wallUnit.hasErrors());
  expectNumber(facetField(wallUnit, "archkit.cabinetry", "plinthHeight"), 0.0, "length");
  Expect.that(AecComponentRegistry.build(AecComponentRegistry.KITCHEN_CABINET, [
    "kind" => Text("wall_unit"),
    "plinthHeight" => Number(100.0, "length")
  ]).isErr());

  // IFC and supply facets present
  expectText(facetField(sink, "archkit.ifc", "entity"), "IfcFurniture");
  Expect.that(sink.facet("archkit.supply") != null);

  // Hash determinism and drift detection
  final sinkAgain = AecComponentRegistry.build(AecComponentRegistry.KITCHEN_CABINET, [
    "kind" => Text("sink_base"),
    "width" => Number(800.0, "length"),
    "doorStyle" => Text("shaker"),
    "facing" => Text("north")
  ]).unwrap();
  final sinkEast = AecComponentRegistry.build(AecComponentRegistry.KITCHEN_CABINET, [
    "kind" => Text("sink_base"),
    "width" => Number(800.0, "length"),
    "doorStyle" => Text("shaker"),
    "facing" => Text("east")
  ]).unwrap();
  Expect.equal(sink.hash(), sinkAgain.hash());
  Expect.that(sink.hash() != sinkEast.hash());
  Expect.that(sink.hash() != hob.hash());
}

@:test function serviceFrameSubAssemblyResolvesEveryChildThroughRegistry():Void {
  final registry = AecComponentRegistry.create();
  final desc = ServiceFrameBlueprint.descriptor();
  Expect.equal(desc.id, "archkit.service_frame");
  Expect.that(desc.sourceKind == Assembly);

  for (layout in ["bathroom", "kitchen_laundry", "utility"]) {
    final bp = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
      "layout" => Text(layout)
    ]).unwrap();
    Expect.that(!bp.hasErrors());
    expectAllPosesValid(bp);

    // Exposed manifold ports
    for (portName in ["cold_main", "hot_main", "waste_stack", "vent", "base_mount"]) {
      Expect.that(bp.port(portName) != null);
    }

    // Aggregated facets
    final prefab = bp.facet("archkit.prefab") ?? throw new Exception("Missing prefab facet");
    expectText(prefab.fields.get("layout"), layout);
    expectText(prefab.fields.get("assemblyMode"), "warehouse_prefab");
    expectPositiveNumber(prefab.fields.get("steelMassKg"));
    expectPositiveNumber(prefab.fields.get("coldPipeLengthM"));

    final supply = bp.facet("archkit.supply") ?? throw new Exception("Missing supply facet");
    expectText(supply.fields.get("category"), "prefab_service_frame");
    expectText(facetField(bp, "archkit.ifc", "entity"), "IfcElementAssembly");

    // Verify recursive SubAssembly body and resolve + build every child via AecComponentRegistry
    switch bp.body {
      case SubAssembly(children):
        Expect.that(children.length >= 3);
        expectNumber(prefab.fields.get("childCount"), children.length, "");
        switch supply.fields.get("childSkus") {
          case List(skus): Expect.equal(skus.length, children.length);
          default: Expect.that(false);
        }
        for (child in children) {
          Expect.that(child.pose.isValid());
          Expect.that(registry.has(child.componentId, child.version));
          final childBp = AecComponentRegistry.buildWith(registry, child.componentId, child.inputs, null,
            child.version).unwrap();
          Expect.equal(childBp.componentId, child.componentId);
          Expect.that(!childBp.hasErrors());
          expectAllPosesValid(childBp);
        }
      default:
        Expect.that(false);
    }
  }

  // Bathroom without shower has 2 children (wc + basin) and distinct hash from 3-child bathroom
  final bathFull = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
    "layout" => Text("bathroom"),
    "includeShower" => Boolean(true)
  ]).unwrap();
  final bathCompact = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
    "layout" => Text("bathroom"),
    "width" => Number(1600.0, "length"),
    "includeShower" => Boolean(false)
  ]).unwrap();
  Expect.that(!bathCompact.hasErrors());
  switch bathCompact.body {
    case SubAssembly(children): Expect.equal(children.length, 2);
    default: Expect.that(false);
  }
  Expect.that(bathFull.hash() != bathCompact.hash());

  // Validation findings: width too narrow for fixture run, depth exceeding host chase, shallow cistern depth
  final tooNarrow = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
    "layout" => Text("bathroom"),
    "width" => Number(1500.0, "length"),
    "includeShower" => Boolean(true)
  ]).unwrap();
  Expect.that(tooNarrow.hasErrors());
  Expect.that(tooNarrow.findings.exists(f -> f.code == "service-frame.width-clearance" && f.severity == Error));

  final tooDeepForWall = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
    "layout" => Text("bathroom"),
    "depth" => Number(200.0, "length")
  ], ServiceFrameBlueprint.host(150.0)).unwrap();
  Expect.that(tooDeepForWall.hasErrors());
  Expect.that(tooDeepForWall.findings.exists(f -> f.code == "service-frame.wall-depth" && f.severity == Error));
  expectBool(facetField(tooDeepForWall, "archkit.prefab", "fitsHostWall"), false);

  final shallowCistern = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
    "layout" => Text("bathroom"),
    "depth" => Number(125.0, "length")
  ]).unwrap();
  Expect.that(shallowCistern.findings.exists(f -> f.code == "service-frame.cistern-depth" && f.severity == Warning));

  // Hash determinism and drift detection on steel profile / pipe system changes
  final bathFullAgain = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
    "layout" => Text("bathroom"),
    "includeShower" => Boolean(true)
  ]).unwrap();
  final bathHeavySteel = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
    "layout" => Text("bathroom"),
    "includeShower" => Boolean(true),
    "steelProfile" => Text("RHS50x50x2")
  ]).unwrap();
  final bathPex25 = AecComponentRegistry.buildWith(registry, AecComponentRegistry.SERVICE_FRAME, [
    "layout" => Text("bathroom"),
    "includeShower" => Boolean(true),
    "pipeSystem" => Text("PEX25")
  ]).unwrap();
  Expect.equal(bathFull.hash(), bathFullAgain.hash());
  Expect.that(bathFull.hash() != bathHeavySteel.hash());
  Expect.that(bathFull.hash() != bathPex25.hash());
}

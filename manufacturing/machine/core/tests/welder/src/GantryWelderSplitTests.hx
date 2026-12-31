import materia.cad.authoring.CadPartFormatProvider;
import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.GantryWelderBlueprint;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.WeldingFacet;
import materia.project.authoring.ComponentAssembly;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;
import std.units.Current;
import std.units.Length;
import std.units.Power;
import std.units.Volume;

function weldingTableDescriptor():ComponentDescriptor {
  return ComponentDescriptor({id: "user.welding-table", label: "Welding Table", version: "1.0.0", sourceKind: HxonPart},
    [
      InputSpec("length", "quantity:length", Number(900.0, "length"), "mm", ParameterHints([], 400.0, 2400.0)),
      InputSpec("width", "quantity:length", Number(500.0, "length"), "mm", ParameterHints([], 300.0, 1500.0)),
      InputSpec("height", "quantity:length", Number(800.0, "length"), "mm", ParameterHints([], 600.0, 1100.0))
    ], [], (inputs, _) -> {
      final len = readFloat(inputs, "length", 900.0);
      final wid = readFloat(inputs, "width", 500.0);
      final h = readFloat(inputs, "height", 800.0);
      Ok(Blueprint("user.welding-table", "1.0.0", Blueprint.hxonBody("table-doc", 'part "Welding Table" {}', inputs), [
        BlueprintPort.datum("base", "machinekit.mount", BlueprintPose.identity()),
        BlueprintPort.datum("top_surface", "machinekit.mount", BlueprintPose.translate(0.0, 0.0, h), [
          "length" => Number(len, "length"),
          "width" => Number(wid, "length")
        ])
      ], [
        BlueprintFacet("machinekit.purchasing", [
          "partNumber" => Text("CELL-TBL-900X500"),
          "description" => Text("Steel Welding Table 900x500"),
          "quantity" => Number(1.0, ""),
          "unit" => Text("ea"),
          "category" => Text("workholding"),
          "manufacturer" => Text("Siegmund")
        ])
      ], []));
    });
}

function fixtureClampDescriptor():ComponentDescriptor {
  return ComponentDescriptor({
    id: "user.plate-fixture",
    label: "Workpiece Edge Fixture",
    version: "1.0.0",
    sourceKind: HxonPart
  }, [
    InputSpec("length", "quantity:length", Number(240.0, "length"), "mm", ParameterHints([], 50.0, 600.0))
  ], [], (inputs, _) -> {
    Ok(Blueprint("user.plate-fixture", "1.0.0", Blueprint.hxonBody("fixture-doc", 'part "Edge Fixture" {}', inputs), [
      BlueprintPort.datum("base", "machinekit.mount", BlueprintPose.identity())
    ], [
      BlueprintFacet("machinekit.purchasing", [
        "partNumber" => Text("CELL-FIX-STOP-240"),
        "description" => Text("Workpiece Edge Stop Fixture"),
        "quantity" => Number(1.0, ""),
        "unit" => Text("ea"),
        "category" => Text("workholding"),
        "manufacturer" => Text("Shop Fabricated")
      ])
    ], []));
  });
}

function gasCylinderDescriptor():ComponentDescriptor {
  return ComponentDescriptor({
    id: "supplier.gas-cylinder",
    label: "Shielding Gas Cylinder",
    version: "1.0.0",
    sourceKind: PinnedAsset
  }, [
    InputSpec("mixture", "String", Text("Ar/CO2 82/18"), null,
      ParameterHints(["Ar/CO2 82/18", "Ar/CO2 92/8", "100% Ar"]))
  ], [], (inputs, _) -> {
    final mix = switch inputs.get("mixture") {
      case Text(s): s;
      default: "Ar/CO2 82/18";
    };
    Ok(Blueprint("supplier.gas-cylinder", "1.0.0",
      Blueprint.hxonBody("supplier.gas-cylinder",
      'part "Gas" { import "Body" #a1 { asset = "assets/gas_cylinder_50l.step" sha256 = "c0ffee1234567890" format = "step" } }',
      Map()), [
        BlueprintPort.datum("base", "machinekit.mount", BlueprintPose.identity()),
        BlueprintPort.datum("outlet", "fluid.gas", BlueprintPose.translate(0.0, 0.0, 1200.0), [
          "service" => Text("fluid.gas"),
          "mixture" => Text(mix)
        ])
      ], [
        BlueprintFacet("supplykit.item", [
          "partNumber" => Text("GAS-CYL-50L-ARCO2"),
          "description" => Text('50L Shielding Gas Cylinder ($mix)'),
          "quantity" => Number(1.0, ""),
          "unit" => Text("ea"),
          "category" => Text("welding-service"),
          "manufacturer" => Text("Linde")
        ])
      ], [], [PinnedAssetRef("assets/gas_cylinder_50l.step", "c0ffee1234567890", "step")]));
  });
}

function powerSourceDescriptor():ComponentDescriptor {
  return ComponentDescriptor({
    id: "supplier.mig-power-source",
    label: "MIG Welding Power Source",
    version: "1.0.0",
    sourceKind: PinnedAsset
  }, [
    InputSpec("maxCurrent", "quantity:current", Number(350.0, "current"), "A",
      ParameterHints([], 200.0, 500.0))
  ], [], (inputs, _) -> {
    final amps = readFloat(inputs, "maxCurrent", 350.0);
    Ok(Blueprint("supplier.mig-power-source", "1.0.0",
      Blueprint.hxonBody("supplier.mig-power-source",
      'part "PSU" { import "Body" #a1 { asset = "assets/mig_psu_350a.step" sha256 = "feedface87654321" format = "step" } }',
      Map()), [
        BlueprintPort.datum("base", "machinekit.mount", BlueprintPose.identity()),
        BlueprintPort.datum("weld_out", "electrical.power", BlueprintPose.translate(0.0, 150.0, 225.0), [
          "service" => Text("electrical.power"),
          "maxCurrent" => Number(amps, "current")
        ])
      ], [
        BlueprintFacet("machinekit.purchasing", [
          "partNumber" => Text('WLD-PSU-${Math.round(amps)}A'),
          "description" => Text('MIG/MAG Inverter Power Source (${Math.round(amps)}A)'),
          "quantity" => Number(1.0, ""),
          "unit" => Text("ea"),
          "category" => Text("welding-service"),
          "manufacturer" => Text("Fronius")
        ])
      ], [], [PinnedAssetRef("assets/mig_psu_350a.step", "feedface87654321", "step")]));
  });
}

function readFloat(inputs:Map<String, Value>, key:String, fallback:Float):Float {
  return switch inputs.get(key) {
    case Number(n, _): n;
    default: fallback;
  };
}

function datumPose(port:Null<BlueprintPort>):Null<BlueprintPose> {
  if (port == null) return null;
  return switch port.anchor {
    case DatumFrame(pose): pose;
    default: null;
  };
}

function requireBlueprint(eval:EvaluatedAssembly, id:String):Blueprint {
  final bp = eval.blueprint(id);
  if (bp == null) throw Exception('Missing blueprint for #$id');
  return bp;
}

function requirePose(port:Null<BlueprintPort>):BlueprintPose {
  final pose = datumPose(port);
  if (pose == null) throw Exception("Missing datum pose");
  return pose;
}

function findBomLine(bom:Array<BomLine>, partNumber:String):Null<BomLine> {
  for (line in bom) {
    if (line.partNumber == partNumber) return line;
  }
  return null;
}

@:test function gantryWelderBlueprintPortsFacetsWarningsAndHashDrift():Void {
  final desc = GantryWelderBlueprint.descriptor();
  Expect.equal(desc.id, GantryWelderBlueprint.ID);
  Expect.equal(desc.version, GantryWelderBlueprint.DEFAULT_VERSION);
  Expect.that(desc.sourceKind.match(Assembly));
  Expect.equal(desc.inputs.length, 5);

  final bp = desc.build(Map()).unwrap();
  Expect.that(!bp.hasErrors());
  Expect.equal(bp.findings.length, 0);

  // Typed ports: base_mount, torch_tip, gas_in, power_in, wire_in.
  final baseMount = bp.port("base_mount");
  final torchTip = bp.port("torch_tip");
  final gasIn = bp.port("gas_in");
  final powerIn = bp.port("power_in");
  final wireIn = bp.port("wire_in");
  Expect.that(baseMount != null && baseMount.kind == "machinekit.mount");
  Expect.that(torchTip != null && torchTip.kind == "welding.tcp");
  Expect.that(gasIn != null && gasIn.kind == "fluid.gas");
  Expect.that(powerIn != null && powerIn.kind == "electrical.power");
  Expect.that(wireIn != null && wireIn.kind == "welding.wire");

  final tipPose = requirePose(torchTip);
  Expect.that(tipPose.isValid());
  // Default spanX = 1200, endMargin = 120 -> footprintX = 1440 -> torchTipX = 720
  Expect.equal(tipPose.ox, 720.0);

  // Facets: machinekit.purchasing, machinekit.welder-spec, typed BoltedFaceFacet & WeldingFacet.
  Expect.that(bp.facet("machinekit.purchasing")?.fields?.get("partNumber")
    == Value.Text("MK-GWL-1200X1000X600-350A-INT"));
  Expect.that(bp.facet("machinekit.welder-spec")?.fields?.get("cooling") == Value.Text("air-cooled"));
  Expect.that(bp.facet("machinekit.welder-spec")?.fields?.get("wireFeed") == Value.Text("integrated"));

  final boltedFaces = BoltedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(boltedFaces.length, 1);
  Expect.equal(boltedFaces[0].id, "base_mount");
  Expect.equal(boltedFaces[0].holes?.length ?? 0, 4);

  final weldingFacets = WeldingFacet.allFrom(bp).unwrap();
  Expect.equal(weldingFacets.length, 2);
  Expect.that(weldingFacets[0].role.match(ArcTorch(_, _, _, _, _)));
  Expect.that(weldingFacets[1].role.match(WireFeed(_, _, _, _)));

  // Typed std.units helpers
  Expect.that(!GantryWelderBlueprint.requiresWaterCooling(Current.amps(350.0)));
  Expect.that(GantryWelderBlueprint.requiresWaterCooling(Current.amps(450.0)));
  Expect.that(GantryWelderBlueprint.nominalArcPower(Current.amps(350.0))
    .approxEqual(Power.kw(9.8), Power.watts(0.1)));
  Expect.that(GantryWelderBlueprint.workEnvelopeVolume(Length.mm(1200.0), Length.mm(1000.0), Length.mm(600.0))
    .approxEqual(Volume.litres(720.0), Volume.litres(1e-4)));

  // High current switches cooling to water-cooled; wide span + external wireFeed emits Warning & omits wire feeder.
  final heavy = desc.build([
    "spanX" => Number(2200.0, "length"),
    "torchAmpRating" => Number(450.0, "current"),
    "wireFeed" => Text("external")
  ]).unwrap();
  Expect.that(!heavy.hasErrors());
  Expect.equal(heavy.findings.length, 1);
  Expect.equal(heavy.findings[0].code, "gantry-welder.wire-feed.long-conduit");
  Expect.equal(heavy.findings[0].severity, Warning);
  Expect.that(heavy.facet("machinekit.welder-spec")?.fields?.get("cooling") == Value.Text("water-cooled"));
  final heavyWelding = WeldingFacet.allFrom(heavy).unwrap();
  Expect.equal(heavyWelding.length, 1);
  Expect.that(heavyWelding[0].role.match(ArcTorch(_, _, _, _, _)));

  // Deterministic hash & generator drift detection without version bump.
  final repeat = GantryWelderBlueprint.descriptor().build(Map()).unwrap();
  Expect.equal(bp.hash().byteLength(), 64);
  Expect.equal(bp.hash(), repeat.hash());
  final drifted = GantryWelderBlueprint.descriptor("1.0.0", 10.0).build(Map()).unwrap();
  Expect.equal(drifted.version, bp.version);
  Expect.that(drifted.hash() != bp.hash());
}

@:test function gantryWelderSplitInFixedGrammarAssembly():Void {
  final reg = ComponentRegistry(CadPartFormatProvider());
  reg.register(GantryWelderBlueprint.descriptor()).unwrap();
  reg.register(weldingTableDescriptor()).unwrap();
  reg.register(fixtureClampDescriptor()).unwrap();
  reg.register(gasCylinderDescriptor()).unwrap();
  reg.register(powerSourceDescriptor()).unwrap();

  var source =
    '// ADR-006 GantryWelder split: coded gantry + user-authored cell\nassembly "Welding Workcell" {\n  length_unit = "mm"\n}\n';

  // 1. Place coded GantryWelderBlueprint as ONE occurrence.
  source = ComponentAssembly.insertComponent(source, reg, GantryWelderBlueprint.ID, "Welding Gantry",
    InsertComponentOptions("gantry", "gantry_welder")).unwrap().source;

  // 2. Place user-authored table, two fixtures, gas cylinder, and power source alongside it in HXON.
  source = ComponentAssembly.insertComponent(source, reg, "user.welding-table", "Welding Table",
    InsertComponentOptions("table", "table", null, null, null, 600.0, 200.0, 0.0)).unwrap().source;
  source = ComponentAssembly.insertComponent(source, reg, "user.plate-fixture", "Near Edge Fixture",
    InsertComponentOptions("fixture_near", "fixture", null, null, null, 450.0, 120.0, 800.0)).unwrap().source;
  source = ComponentAssembly.insertComponent(source, reg, "user.plate-fixture", "Far Edge Fixture",
    InsertComponentOptions("fixture_far", "fixture", null, null, null, 450.0, 280.0, 800.0)).unwrap().source;
  source = ComponentAssembly.insertComponent(source, reg, "supplier.gas-cylinder", "Shielding Gas Bottle",
    InsertComponentOptions("gas", "gas_cylinder", null, null, null, -800.0, 500.0, 0.0)).unwrap().source;
  source = ComponentAssembly.insertComponent(source, reg, "supplier.mig-power-source", "MIG Power Source",
    InsertComponentOptions("psu", "power_source", null, null, null, -800.0, 100.0, 0.0)).unwrap().source;

  // 3. Route service connections (shielding gas hose & weld power cable).
  source = ComponentAssembly.addConnection(source, "Shielding Gas Hose", "fluid.gas", "gas.outlet", "gantry.gas_in", {
    spec: "6mm PU hose",
    lengthMm: 3000.0,
    id: "gas_hose"
  }).unwrap().source;
  source = ComponentAssembly.addConnection(source, "MIG Power Cable", "electrical.power", "psu.weld_out",
    "gantry.power_in", {spec: "35mm2 Cu weld cable", lengthMm: 3500.0, id: "weld_cable"}).unwrap().source;

  // 4. Add parts-list-only consumable bomItems (ER70S-6 wire spool + M6 contact tips).
  source = ComponentAssembly.addBomItem(source, "ER70S-6 1.2mm MIG Wire Spool (15kg)", "WLD-WIRE-ER70S6-1.2-15KG",
    2.0, {
      unit: "spool",
      category: "consumable",
      manufacturer: "ESAB",
      forOccurrence: "gantry",
      id: "wire_spool"
    }).unwrap().source;
  source = ComponentAssembly.addBomItem(source, "M6 Contact Tip 1.2mm (Pack)", "WLD-TIP-M6-1.2", 10.0, {
    unit: "ea",
    category: "consumable",
    manufacturer: "Binzel",
    forOccurrence: "gantry",
    id: "tips_primary"
  }).unwrap().source;
  source = ComponentAssembly.addBomItem(source, "M6 Contact Tip 1.2mm (Spares)", "WLD-TIP-M6-1.2", 5.0, {
    unit: "ea",
    category: "consumable",
    manufacturer: "Binzel",
    forOccurrence: "gantry",
    id: "tips_spare"
  }).unwrap().source;

  // Evaluate initial split cell.
  final before = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!before.hasErrors());
  Expect.equal(before.resolved.length, 6);
  Expect.equal(before.unresolved.length, 0);
  Expect.equal(before.connections.length, 2);
  Expect.equal(before.bomItems.length, 3);

  final gantryBefore = requireBlueprint(before, "gantry");
  final tableHashBefore = requireBlueprint(before, "table").hash();
  final fixNearHashBefore = requireBlueprint(before, "fixture_near").hash();
  final fixFarHashBefore = requireBlueprint(before, "fixture_far").hash();
  final gasHashBefore = requireBlueprint(before, "gas").hash();
  final psuHashBefore = requireBlueprint(before, "psu").hash();
  final gantryHashBefore = gantryBefore.hash();
  final tipBefore = requirePose(gantryBefore.port("torch_tip"));

  // Verify unified BOM includes BOTH coded/cell purchasing facets AND consumable bomItems (with grouping!).
  final bomBefore = before.billOfMaterials();
  Expect.equal(bomBefore.length, 7);
  Expect.equal(findBomLine(bomBefore, "MK-GWL-1200X1000X600-350A-INT")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bomBefore, "CELL-TBL-900X500")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bomBefore, "CELL-FIX-STOP-240")?.quantity ?? 0.0, 2.0); // grouped near + far fixtures
  Expect.equal(findBomLine(bomBefore, "GAS-CYL-50L-ARCO2")?.quantity ?? 0.0, 1.0); // supplykit.item facet
  Expect.equal(findBomLine(bomBefore, "WLD-PSU-350A")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bomBefore, "WLD-WIRE-ER70S6-1.2-15KG")?.quantity ?? 0.0, 2.0);
  Expect.equal(findBomLine(bomBefore, "WLD-TIP-M6-1.2")?.quantity ?? 0.0, 15.0); // 10 + 5 grouped

  // 5. Resize coded gantry spanX: 1200mm -> 1800mm (+600mm).
  final resizedSource = ComponentAssembly.setInput(source, "gantry", "spanX", Number(1800.0, "length")).unwrap();
  Expect.that(resizedSource.startsWith("// ADR-006 GantryWelder split: coded gantry + user-authored cell"));

  final after = ComponentAssembly.open(resizedSource, reg).unwrap();
  Expect.that(!after.hasErrors());
  Expect.equal(after.resolved.length, 6);
  Expect.equal(after.connections.length, 2);
  Expect.equal(after.bomItems.length, 3);

  // Gantry blueprint hash & torch_tip port update cleanly (+300mm in X).
  final gantryAfter = requireBlueprint(after, "gantry");
  final tipAfter = requirePose(gantryAfter.port("torch_tip"));
  Expect.that(gantryAfter.hash() != gantryHashBefore);
  Expect.equal(tipAfter.ox - tipBefore.ox, 300.0);
  Expect.equal(tipAfter.oy, tipBefore.oy);
  Expect.equal(tipAfter.oz, tipBefore.oz);

  // All user-authored table, fixtures, gas cylinder, power source, hoses, and consumables remain intact!
  Expect.equal(requireBlueprint(after, "table").hash(), tableHashBefore);
  Expect.equal(requireBlueprint(after, "fixture_near").hash(), fixNearHashBefore);
  Expect.equal(requireBlueprint(after, "fixture_far").hash(), fixFarHashBefore);
  Expect.equal(requireBlueprint(after, "gas").hash(), gasHashBefore);
  Expect.equal(requireBlueprint(after, "psu").hash(), psuHashBefore);
  Expect.equal(after.connections[0].from, "gas.outlet");
  Expect.equal(after.connections[0].to, "gantry.gas_in");
  Expect.equal(after.connections[1].from, "psu.weld_out");
  Expect.equal(after.connections[1].to, "gantry.power_in");

  // Updated BOM reflects the new 1800mm gantry part number while preserving all cell & consumable lines.
  final bomAfter = after.billOfMaterials();
  Expect.equal(bomAfter.length, 7);
  Expect.that(findBomLine(bomAfter, "MK-GWL-1200X1000X600-350A-INT") == null);
  Expect.equal(findBomLine(bomAfter, "MK-GWL-1800X1000X600-350A-INT")?.quantity ?? 0.0, 1.0);
  Expect.equal(findBomLine(bomAfter, "CELL-FIX-STOP-240")?.quantity ?? 0.0, 2.0);
  Expect.equal(findBomLine(bomAfter, "WLD-WIRE-ER70S6-1.2-15KG")?.quantity ?? 0.0, 2.0);
  Expect.equal(findBomLine(bomAfter, "WLD-TIP-M6-1.2")?.quantity ?? 0.0, 15.0);

  // Verify incompatible connection (fluid.gas into electrical.power) is rejected by diagnostics.
  final badConnSource = ComponentAssembly.addConnection(resizedSource, "Misrouted Gas", "fluid.gas", "gas.outlet",
    "gantry.power_in").unwrap().source;
  final badConnEval = ComponentAssembly.open(badConnSource, reg).unwrap();
  Expect.that(badConnEval.hasErrors());
  Expect.that(badConnEval.diagnostics.exists(d -> d.code == "assembly.connectionKindMismatch"));
}

function main():Int {
  return TestRun.run([
    TestCase("gantryWelderBlueprintPortsFacetsWarningsAndHashDrift",
      gantryWelderBlueprintPortsFacetsWarningsAndHashDrift),
    TestCase("gantryWelderSplitInFixedGrammarAssembly", gantryWelderSplitInFixedGrammarAssembly)
  ]);
}

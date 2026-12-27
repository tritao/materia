import archkit.WindowBlueprint;
import componentkit.Blueprint;
import componentkit.ComponentContract;
import componentkit.ComponentDiagnostic;
import std.document.Document;
import std.expression.Context;
import std.expression.Value;
import std.test.Expect;

function facetSignature(facet:BlueprintFacet):String {
  final keys = [for (k in facet.fields.keys()) k];
  keys.sort((a, b) -> std.Comparison.compare(a, b));
  final parts:Array<String> = [facet.kind];
  for (key in keys) {
    final value = facet.fields.get(key);
    parts.push('$key=$value');
  }
  return parts.join("|");
}

function featureById(blueprint:Blueprint, id:String):Null<BlueprintFeature> {
  return switch blueprint.body {
    case FeatureGraph(features):
      for (f in features) {
        if (f.id == id) return f;
      }
      null;
    default: null;
  };
}

function featureLength(feature:BlueprintFeature, key:String):Float {
  return switch feature.fields.get(key) {
    case Number(n, _): n;
    default: throw new Exception('Missing numeric field "$key" on feature "${feature.id}"');
  };
}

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

@:test function missingOrInvalidWallDepthFailsCleanly():Void {
  final descriptor = WindowBlueprint.descriptor();
  Expect.equal(descriptor.id, "archkit.window");
  Expect.equal(descriptor.hostInputs.length, 4);
  Expect.that(descriptor.hostInputs[0].name == "wallDepth" && descriptor.hostInputs[0].required);

  // Missing required host input
  final missing = descriptor.build(new Map());
  Expect.that(missing.isErr());
  switch missing {
    case Err(msg): Expect.that(msg.contains("wallDepth"));
    case Ok(_): Expect.that(false);
  }

  // Empty host map also fails cleanly
  Expect.that(descriptor.build(new Map(), new Map()).isErr());

  // Non-positive wallDepth fails cleanly
  Expect.that(descriptor.build(new Map(), WindowBlueprint.host(0.0)).isErr());
  Expect.that(descriptor.build(new Map(), WindowBlueprint.host(-120.0)).isErr());
}

@:test function oneAuthoredWindowAcrossWallDepthsPreservesScheduleAndAdaptsGeometry():Void {
  final descriptor = WindowBlueprint.descriptor();
  final authored:Map<String, Value> = [
    "width" => Number(1600.0, "length"),
    "height" => Number(1200.0, "length"),
    "sill" => Number(900.0, "length"),
    "frameWidth" => Number(55.0, "length"),
    "frameDepth" => Number(90.0, "length"),
    "framePosition" => Text("centre"),
    "sillThickness" => Number(40.0, "length"),
    "sillProjection" => Number(50.0, "length"),
    "mullions" => Number(1.0, ""),
    "transoms" => Number(1.0, ""),
    "operation" => Text("fixed"),
    "frameFinish" => Text("timber")
  ];

  final bp150 = descriptor.build(authored, WindowBlueprint.host(150.0, null, null, "south")).unwrap();
  final bp250 = descriptor.build(authored, WindowBlueprint.host(250.0, null, null, "south")).unwrap();
  final bp400 = descriptor.build(authored, WindowBlueprint.host(400.0, null, null, "south")).unwrap();

  Expect.that(!bp150.hasErrors());
  Expect.that(!bp250.hasErrors());
  Expect.that(!bp400.hasErrors());

  // ADR-001 schedule grouping: opening-schedule facet is identical across all wall depths.
  final sched150 = bp150.facet("archkit.opening-schedule") ?? throw new Exception("Missing schedule facet");
  final sched250 = bp250.facet("archkit.opening-schedule") ?? throw new Exception("Missing schedule facet");
  final sched400 = bp400.facet("archkit.opening-schedule") ?? throw new Exception("Missing schedule facet");
  Expect.equal(facetSignature(sched150), facetSignature(sched250));
  Expect.equal(facetSignature(sched250), facetSignature(sched400));
  expectNumber(sched150.fields.get("paneCount"), 4.0, "");
  expectText(sched150.fields.get("operation"), "fixed");

  // Material facet reflects timber finish and stays identical across walls.
  final mat = bp150.facet("materialkit.material") ?? throw new Exception("Missing material facet");
  expectText(mat.fields.get("id"), "plywood-birch");
  expectText(mat.fields.get("finish"), "timber");

  // Blueprint hashes are deterministic and strictly distinct per host wall depth.
  final bp250Again = descriptor.build(authored, WindowBlueprint.host(250.0, null, null, "south")).unwrap();
  Expect.equal(bp250.hash(), bp250Again.hash());
  Expect.that(bp150.hash() != bp250.hash());
  Expect.that(bp250.hash() != bp400.hash());
  Expect.that(bp150.hash() != bp400.hash());

  // Frame placement (oy) and sill depth (y) adapt to each wall depth.
  final frame150 = featureById(bp150, "frame") ?? throw new Exception("Missing frame");
  final frame250 = featureById(bp250, "frame") ?? throw new Exception("Missing frame");
  final frame400 = featureById(bp400, "frame") ?? throw new Exception("Missing frame");
  Expect.equal(featureLength(frame150, "oy"), 30.0);
  Expect.equal(featureLength(frame250, "oy"), 80.0);
  Expect.equal(featureLength(frame400, "oy"), 155.0);

  final sill150 = featureById(bp150, "sill") ?? throw new Exception("Missing sill");
  final sill250 = featureById(bp250, "sill") ?? throw new Exception("Missing sill");
  final sill400 = featureById(bp400, "sill") ?? throw new Exception("Missing sill");
  Expect.equal(featureLength(sill150, "y"), 200.0);
  Expect.equal(featureLength(sill250, "y"), 300.0);
  Expect.equal(featureLength(sill400, "y"), 450.0);

  // Pure declarative FeatureGraph includes frame cut, mullion, transom, and glazing.
  Expect.that(featureById(bp150, "frame_opening")?.kind == "cut");
  Expect.that(featureById(bp150, "mullion_1")?.kind == "box");
  Expect.that(featureById(bp150, "transom_1")?.kind == "box");
  Expect.that(featureById(bp150, "glazing")?.kind == "box");

  // Wall-fit facet differs per host wall depth.
  final fit150 = bp150.facet("archkit.wall-fit") ?? throw new Exception("Missing wall-fit");
  final fit400 = bp400.facet("archkit.wall-fit") ?? throw new Exception("Missing wall-fit");
  expectNumber(fit150.fields.get("wallDepth"), 150.0, "length");
  expectNumber(fit150.fields.get("exteriorReveal"), 30.0, "length");
  expectNumber(fit400.fields.get("wallDepth"), 400.0, "length");
  expectNumber(fit400.fields.get("exteriorReveal"), 155.0, "length");
  expectText(fit150.fields.get("wallFace"), "south");
  Expect.that(facetSignature(fit150) != facetSignature(fit400));

  // Ports: opening (DatumFrame), sill_seat (DatumFrame), exterior_face (TopologyAnchor on frame/Face/front).
  final openingPort = bp250.port("opening") ?? throw new Exception("Missing opening port");
  Expect.equal(openingPort.kind, "archkit.wall-opening");
  expectNumber(openingPort.metadata.get("wallDepth"), 250.0, "length");
  expectText(openingPort.metadata.get("wallFace"), "south");
  switch openingPort.anchor {
    case DatumFrame(pose):
      Expect.that(pose.isValid());
      Expect.equal(pose.ox, 800.0);
      Expect.equal(pose.oy, 125.0);
      Expect.equal(pose.oz, 600.0);
    default: Expect.that(false);
  }

  final sillPort = bp250.port("sill_seat") ?? throw new Exception("Missing sill_seat port");
  Expect.equal(sillPort.kind, "archkit.sill-seat");
  switch sillPort.anchor {
    case DatumFrame(pose):
      Expect.that(pose.isValid());
      Expect.equal(pose.oz, -40.0);
    default: Expect.that(false);
  }

  final extPort = bp250.port("exterior_face") ?? throw new Exception("Missing exterior_face port");
  Expect.equal(extPort.kind, "archkit.exterior-face");
  switch extPort.anchor {
    case TopologyAnchor(target):
      Expect.equal(target.feature, "frame");
      Expect.equal(target.kind, TopologyKind.Face);
      Expect.equal(target.selector, "front");
    default: Expect.that(false);
  }
}

@:test function windowContractSupportsInheritanceOverrideResetAndFormulaProtection():Void {
  final descriptor = WindowBlueprint.descriptor();
  final contract = descriptor.contract("windowType", "window").unwrap();
  Expect.equal(contract.parameters.length, descriptor.inputs.length);

  // Verify contract preserves @:Range and @:Choice hints and Int field types from WindowBlueprintParams.
  final opSpec = [for (p in contract.parameters) if (p.key == "operation") p][0];
  Expect.that(opSpec != null && opSpec.hints.choices.contains("tilt-and-turn"));
  final widthSpec = [for (p in contract.parameters) if (p.key == "width") p][0];
  Expect.that(widthSpec != null && widthSpec.hints.minimum == 400.0 && widthSpec.hints.maximum == 3600.0);
  final mullionsSpec = [for (p in descriptor.inputs) if (p.name == "mullions") p][0];
  final transomsSpec = [for (p in descriptor.inputs) if (p.name == "transoms") p][0];
  Expect.that(mullionsSpec != null && mullionsSpec.type == "Int");
  Expect.that(transomsSpec != null && transomsSpec.type == "Int");
  Expect.that(descriptor.build(["mullions" => Number(1.5, "")], WindowBlueprint.host(250.0)).isErr());
  Expect.that(descriptor.build(["transoms" => Number(0.5, "")], WindowBlueprint.host(250.0)).isErr());

  final ctx = new Context();
  ctx.units.set("mm", {factor: 1.0, dimension: "length"});
  ctx.units.set("m", {factor: 1000.0, dimension: "length"});

  final source =
    'component {
  windowType "Studio" #a1 {
    width = 1600mm
    height = 1200mm
    frameFinish = "white"
    operation = "fixed"
  }
  window "North" #b1 {
    type = "a1"
  }
  window "West" #b2 {
    type = "a1"
    width = 600mm + 600mm
  }
}';

  final doc = Document.parse(source).unwrap();
  function inspect(d:Document, id:String, key:String):ParameterState {
    final model = contract.schema.validate(d, ctx, ComponentContract.path).unwrap();
    return contract.inspect(d, model, id, key).unwrap();
  }

  // Inheritance: #b1 inherits width and frameFinish from windowType #a1.
  final inheritedWidth = inspect(doc, "b1", "width");
  Expect.that(inheritedWidth.source.match(Inherited("a1")));
  expectNumber(inheritedWidth.value, 1600.0, "length");
  Expect.that(!inheritedWidth.canReset);
  Expect.that(!inheritedWidth.formula);

  final inheritedFinish = inspect(doc, "b1", "frameFinish");
  Expect.that(inheritedFinish.source.match(Inherited("a1")));
  expectText(inheritedFinish.value, "white");

  // Local override on #b1 changes only #b1 and marks it resettable.
  final overridden = contract.edit(doc, "b1", ["width" => Number(1800.0, "length")]).unwrap();
  final localWidth = inspect(overridden, "b1", "width");
  Expect.that(localWidth.source.match(Authored));
  expectNumber(localWidth.value, 1800.0, "length");
  Expect.that(localWidth.canReset);

  // Updating windowType #a1 does not clobber #b1's local override, but propagates to non-overridden fields.
  final typeUpdated = contract.edit(overridden, "a1", [
    "width" => Number(1400.0, "length"),
    "frameFinish" => Text("black")
  ]).unwrap();
  expectNumber(inspect(typeUpdated, "b1", "width").value, 1800.0, "length");
  expectText(inspect(typeUpdated, "b1", "frameFinish").value, "black");

  // Reset #b1 width reverts cleanly to inherited #a1 width (1400mm).
  final resetDoc = contract.reset(typeUpdated, "b1", "width").unwrap();
  final afterReset = inspect(resetDoc, "b1", "width");
  Expect.that(afterReset.source.match(Inherited("a1")));
  expectNumber(afterReset.value, 1400.0, "length");
  Expect.that(!afterReset.canReset);

  // Formula protection: #b2 has `width = 600mm + 600mm`.
  final formulaState = inspect(resetDoc, "b2", "width");
  Expect.that(formulaState.formula);
  Expect.that(!formulaState.canReset);
  expectNumber(formulaState.value, 1200.0, "length");
  Expect.that(contract.edit(resetDoc, "b2", ["width" => Number(1500.0, "length")]).isErr());
  Expect.that(contract.reset(resetDoc, "b2", "width").isErr());
}

@:test function describeDynamicBoundsAndOpeningValidationDiagnostics():Void {
  final descriptor = WindowBlueprint.descriptor();
  final host250 = WindowBlueprint.host(250.0);

  // describe() dynamic bounds: fixed allows wider widths and more mullions than casement.
  final fixedState = descriptor.describe(["operation" => Text("fixed")], host250);
  final casementState = descriptor.describe(["operation" => Text("casement")], host250);
  Expect.that(fixedState.controls.get("width")?.hints?.maximum == 3600.0);
  Expect.that(casementState.controls.get("width")?.hints?.maximum == 1800.0);
  Expect.that(fixedState.controls.get("mullions")?.hints?.maximum == 6.0);
  Expect.that(casementState.controls.get("mullions")?.hints?.maximum == 2.0);

  // setback control is visible/enabled only when framePosition == "custom".
  Expect.that(fixedState.controls.get("setback")?.visible == false);
  final customState = descriptor.describe(["framePosition" => Text("custom")], host250);
  Expect.that(customState.controls.get("setback")?.visible == true);
  Expect.that(customState.controls.get("setback")?.enabled == true);

  // Dynamic bounds enforced on build(): 2400mm width rejected for casement, accepted for fixed.
  Expect.that(descriptor.build([
    "operation" => Text("casement"),
    "width" => Number(2400.0, "length")
  ], host250).isErr());
  Expect.that(descriptor.build([
    "operation" => Text("fixed"),
    "width" => Number(2400.0, "length")
  ], host250).isOk());

  // Diagnostic when frameDepth exceeds wallDepth.
  final deepFrame:Map<String, Value> = [
    "width" => Number(1200.0, "length"),
    "height" => Number(1200.0, "length"),
    "frameDepth" => Number(180.0, "length")
  ];
  final tooThin = descriptor.build(deepFrame, WindowBlueprint.host(150.0)).unwrap();
  Expect.that(tooThin.hasErrors());
  Expect.that(tooThin.findings.exists(f -> f.code == "window.frame-depth" && f.severity == Error));
  final tooThinFit = tooThin.facet("archkit.wall-fit") ?? throw new Exception("Missing wall-fit");
  expectBool(tooThinFit.fields.get("fitsWall"), false);

  final fitsDeeper = descriptor.build(deepFrame, WindowBlueprint.host(250.0)).unwrap();
  Expect.that(!fitsDeeper.hasErrors());
  Expect.equal(fitsDeeper.findings.length, 0);
  final fitsDeeperFit = fitsDeeper.facet("archkit.wall-fit") ?? throw new Exception("Missing wall-fit");
  expectBool(fitsDeeperFit.fields.get("fitsWall"), true);

  // Diagnostic when custom setback + frameDepth exceeds wallDepth (matches WindowHostTests scenario).
  final setbackParams:Map<String, Value> = [
    "frameDepth" => Number(120.0, "length"),
    "framePosition" => Text("custom"),
    "setback" => Number(40.0, "length")
  ];
  final setbackFail = descriptor.build(setbackParams, WindowBlueprint.host(150.0)).unwrap();
  Expect.that(setbackFail.hasErrors());
  Expect.that(setbackFail.findings.exists(f -> f.code == "window.wall-fit"));
  final setbackOk = descriptor.build(setbackParams, WindowBlueprint.host(200.0)).unwrap();
  Expect.that(!setbackOk.hasErrors());

  // Diagnostic when bimkit.core.Opening.specificationProblem() reports an issue (no clear opening left).
  final badFrame:Map<String, Value> = [
    "width" => Number(450.0, "length"),
    "height" => Number(1200.0, "length"),
    "frameWidth" => Number(160.0, "length"),
    "mullions" => Number(1.0, "")
  ];
  final badDescribe = descriptor.describe(badFrame, host250);
  Expect.that(badDescribe.findings.exists(f -> f.code == "window.specification"));
  final badBuild = descriptor.build(badFrame, host250).unwrap();
  Expect.that(badBuild.hasErrors());
  Expect.that(badBuild.findings.exists(f -> f.code == "window.specification" && f.severity == Error));

  // Auto frameDepth (0mm) adapts cleanly to a thin 75mm wall; explicit 90mm flags frame-depth finding.
  final autoThin = descriptor.build(["frameDepth" => Number(0.0, "length")], WindowBlueprint.host(75.0)).unwrap();
  Expect.that(!autoThin.hasErrors());
  final autoThinFrame = featureById(autoThin, "frame") ?? throw new Exception("Missing frame");
  Expect.equal(featureLength(autoThinFrame, "y"), 75.0);

  // Diagnostic when optional wallOpeningWidth / wallOpeningHeight host constraints are exceeded,
  // and lintel feature + lintelClearance facet when lintelHeight is set.
  final tightOpening = descriptor.build([
    "width" => Number(1200.0, "length"),
    "height" => Number(1200.0, "length"),
    "lintelHeight" => Number(150.0, "length")
  ], WindowBlueprint.host(250.0, 1000.0, 1300.0)).unwrap();
  Expect.that(tightOpening.hasErrors());
  Expect.that(tightOpening.findings.exists(f -> f.code == "window.host-width"));
  Expect.that(tightOpening.findings.exists(f -> f.code == "window.host-height"));
  Expect.that(featureById(tightOpening, "lintel")?.kind == "box");
  final tightFit = tightOpening.facet("archkit.wall-fit") ?? throw new Exception("Missing wall-fit");
  expectNumber(tightFit.fields.get("lintelClearance"), 100.0, "length");
}

@:test function windowEmitsThermalIfcSupplyFacetsAndWallCutMetadata():Void {
  final descriptor = WindowBlueprint.descriptor();
  final bp = descriptor.build([
    "width" => Number(1600.0, "length"),
    "height" => Number(1200.0, "length"),
    "sill" => Number(900.0, "length"),
    "frameWidth" => Number(55.0, "length"),
    "sillThickness" => Number(40.0, "length"),
    "lintelHeight" => Number(120.0, "length"),
    "mullions" => Number(1.0, ""),
    "transoms" => Number(0.0, ""),
    "operation" => Text("casement"),
    "frameFinish" => Text("timber")
  ], WindowBlueprint.host(250.0, null, null, "west")).unwrap();

  Expect.that(!bp.hasErrors());

  // Thermal facet
  final thermal = bp.facet("archkit.thermal") ?? throw new Exception("Missing archkit.thermal facet");
  expectNumber(thermal.fields.get("uValue"), 1.35, "");
  expectText(thermal.fields.get("glazingType"), "double-low-e");
  expectNumber(thermal.fields.get("gValue"), 0.50, "");
  final glazingArea = switch thermal.fields.get("glazingArea") {
    case Number(a, "area"): a;
    default: throw new Exception("Missing glazingArea");
  };
  Expect.that(Math.abs(glazingArea - 1.49 * 1.09) < 1e-6);

  // IFC facet
  final ifc = bp.facet("archkit.ifc") ?? throw new Exception("Missing archkit.ifc facet");
  expectText(ifc.fields.get("entity"), "IfcWindow");
  expectText(ifc.fields.get("predefinedType"), "WINDOW");
  expectText(ifc.fields.get("partitioningType"), "DOUBLE_PANEL_VERTICAL");
  expectText(ifc.fields.get("operation"), "casement");
  expectNumber(ifc.fields.get("overallWidth"), 1600.0, "length");
  expectNumber(ifc.fields.get("overallHeight"), 1200.0, "length");

  // Supply / BOM facet
  final supply = bp.facet("archkit.supply") ?? throw new Exception("Missing archkit.supply facet");
  expectText(supply.fields.get("category"), "window");
  expectText(supply.fields.get("nominalSize"), "1600x1200");
  expectText(supply.fields.get("finish"), "timber");
  expectText(supply.fields.get("operation"), "casement");
  expectNumber(supply.fields.get("paneCount"), 2.0, "");
  expectText(supply.fields.get("unit"), "un");
  expectNumber(supply.fields.get("quantity"), 1.0, "");

  // Wall-cut opening metadata on opening port
  final openingPort = bp.port("opening") ?? throw new Exception("Missing opening port");
  expectNumber(openingPort.metadata.get("cutWidth"), 1600.0, "length");
  expectNumber(openingPort.metadata.get("cutHeight"), 1240.0, "length");
  expectNumber(openingPort.metadata.get("cutDepth"), 252.0, "length");
  expectNumber(openingPort.metadata.get("cutBelow"), 40.0, "length");
  expectNumber(openingPort.metadata.get("lintelHeight"), 120.0, "length");

  // Same window across different wall depths keeps thermal, IFC, and supply facets identical.
  final bpThick = descriptor.build([
    "width" => Number(1600.0, "length"),
    "height" => Number(1200.0, "length"),
    "sill" => Number(900.0, "length"),
    "frameWidth" => Number(55.0, "length"),
    "sillThickness" => Number(40.0, "length"),
    "lintelHeight" => Number(120.0, "length"),
    "mullions" => Number(1.0, ""),
    "transoms" => Number(0.0, ""),
    "operation" => Text("casement"),
    "frameFinish" => Text("timber")
  ], WindowBlueprint.host(400.0, null, null, "west")).unwrap();
  Expect.equal(facetSignature(thermal),
    facetSignature(bpThick.facet("archkit.thermal") ?? throw new Exception("Missing thermal")));
  Expect.equal(facetSignature(ifc),
    facetSignature(bpThick.facet("archkit.ifc") ?? throw new Exception("Missing ifc")));
  Expect.equal(facetSignature(supply),
    facetSignature(bpThick.facet("archkit.supply") ?? throw new Exception("Missing supply")));
}

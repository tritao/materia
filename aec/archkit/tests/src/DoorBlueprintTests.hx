import archkit.DoorBlueprint;
import componentkit.Blueprint;
import componentkit.BlueprintHash;
import componentkit.ComponentContract;
import componentkit.ComponentDiagnostic;
import std.document.Document;
import std.expression.Context;
import std.expression.Value;
import std.test.Expect;

function doorFacetSignature(facet:BlueprintFacet):String {
  final keys = [for (k in facet.fields.keys()) k];
  keys.sort((a, b) -> std.Comparison.compare(a, b));
  final parts:Array<String> = [facet.kind];
  for (key in keys) {
    final value = facet.fields.get(key);
    parts.push('$key=$value');
  }
  return parts.join("|");
}

function doorFeatureById(blueprint:Blueprint, id:String):Null<BlueprintFeature> {
  return switch blueprint.body {
    case FeatureGraph(features):
      for (f in features) {
        if (f.id == id) return f;
      }
      null;
    default: null;
  };
}

function doorFeatureLength(feature:BlueprintFeature, key:String):Float {
  return switch feature.fields.get(key) {
    case Number(n, _): n;
    default: throw new Exception('Missing numeric field "$key" on feature "${feature.id}"');
  };
}

function expectDoorNumber(value:Null<Value>, expected:Float, dimension:String):Void {
  switch value {
    case Number(n, dim):
      Expect.equal(n, expected);
      Expect.equal(dim, dimension);
    default:
      throw new Exception('Expected Number($expected, "$dimension"), got $value');
  }
}

function expectDoorText(value:Null<Value>, expected:String):Void {
  switch value {
    case Text(s): Expect.equal(s, expected);
    default: throw new Exception('Expected Text("$expected"), got $value');
  }
}

function expectDoorBool(value:Null<Value>, expected:Bool):Void {
  switch value {
    case Boolean(b): Expect.equal(b, expected);
    default: throw new Exception('Expected Boolean($expected), got $value');
  }
}

@:test function doorDescriptorMetadataAndHostValidation():Void {
  final descriptor = DoorBlueprint.descriptor();
  Expect.equal(descriptor.id, "archkit.door");
  Expect.equal(descriptor.version, "1.0");
  Expect.equal(descriptor.inputs.length, 12);
  Expect.equal(descriptor.hostInputs.length, 4);
  Expect.that(descriptor.hostInputs[0].name == "wallDepth" && descriptor.hostInputs[0].required);

  // Verify StructDescriptor ranges and choices.
  final widthSpec = descriptor.input("width") ?? throw new Exception("Missing width spec");
  Expect.that(widthSpec.hints.minimum == 600.0 && widthSpec.hints.maximum == 2600.0);
  final opSpec = descriptor.input("operation") ?? throw new Exception("Missing operation spec");
  Expect.equal(opSpec.hints.choices.join(","), "hinged,sliding,double");
  final swingSpec = descriptor.input("swing") ?? throw new Exception("Missing swing spec");
  Expect.equal(swingSpec.hints.choices.join(","), "inward,outward");

  // Missing or invalid host wallDepth fails cleanly.
  Expect.that(descriptor.build(new Map()).isErr());
  Expect.that(descriptor.build(new Map(), new Map()).isErr());
  Expect.that(descriptor.build(new Map(), DoorBlueprint.host(0.0)).isErr());
  Expect.that(descriptor.build(new Map(), DoorBlueprint.host(-100.0)).isErr());
}

@:test function oneAuthoredDoorAcrossWallDepthsPreservesFacetsAndAdaptsGeometry():Void {
  final descriptor = DoorBlueprint.descriptor();
  final authored:Map<String, Value> = [
    "width" => Number(900.0, "length"),
    "height" => Number(2100.0, "length"),
    "frameWidth" => Number(55.0, "length"),
    "frameDepth" => Number(90.0, "length"),
    "framePosition" => Text("centre"),
    "thresholdHeight" => Number(16.0, "length"),
    "operation" => Text("hinged"),
    "hingeSide" => Text("right"),
    "swing" => Text("inward"),
    "finish" => Text("timber")
  ];

  final bp150 = descriptor.build(authored, DoorBlueprint.host(150.0, null, null, "east")).unwrap();
  final bp250 = descriptor.build(authored, DoorBlueprint.host(250.0, null, null, "east")).unwrap();
  final bp350 = descriptor.build(authored, DoorBlueprint.host(350.0, null, null, "east")).unwrap();

  Expect.that(!bp150.hasErrors());
  Expect.that(!bp250.hasErrors());
  Expect.that(!bp350.hasErrors());
  Expect.equal(bp150.findings.length, 0);

  // Schedule, thermal, IFC, supply, and material facets are identical across wall depths.
  for (kind in ["archkit.opening-schedule", "archkit.thermal", "archkit.ifc", "archkit.supply",
    "materialkit.material"]) {
    final f150 = bp150.facet(kind) ?? throw new Exception('Missing $kind facet');
    final f250 = bp250.facet(kind) ?? throw new Exception('Missing $kind facet');
    final f350 = bp350.facet(kind) ?? throw new Exception('Missing $kind facet');
    Expect.equal(doorFacetSignature(f150), doorFacetSignature(f250));
    Expect.equal(doorFacetSignature(f250), doorFacetSignature(f350));
  }

  // Verify IFC, thermal, and supply facet payloads.
  final ifc = bp250.facet("archkit.ifc") ?? throw new Exception("Missing ifc");
  expectDoorText(ifc.fields.get("entity"), "IfcDoor");
  expectDoorText(ifc.fields.get("predefinedType"), "DOOR");
  expectDoorText(ifc.fields.get("operationType"), "SINGLE_SWING_RIGHT");
  expectDoorText(ifc.fields.get("operation"), "hinged");
  expectDoorNumber(ifc.fields.get("overallWidth"), 900.0, "length");
  expectDoorNumber(ifc.fields.get("overallHeight"), 2100.0, "length");
  expectDoorNumber(ifc.fields.get("clearWidth"), 790.0, "length");

  final thermal = bp250.facet("archkit.thermal") ?? throw new Exception("Missing thermal");
  expectDoorNumber(thermal.fields.get("uValue"), 1.4, "");
  expectDoorText(thermal.fields.get("coreType"), "solid-timber");
  expectDoorNumber(thermal.fields.get("leafThickness"), 40.0, "length");

  final supply = bp250.facet("archkit.supply") ?? throw new Exception("Missing supply");
  expectDoorText(supply.fields.get("category"), "door");
  expectDoorText(supply.fields.get("nominalSize"), "900x2100");
  expectDoorText(supply.fields.get("finish"), "timber");
  expectDoorNumber(supply.fields.get("leafCount"), 1.0, "");
  expectDoorText(supply.fields.get("unit"), "un");

  // BlueprintHash is deterministic and changes whenever host wall depth or authored inputs change.
  final bp250Again = descriptor.build(authored, DoorBlueprint.host(250.0, null, null, "east")).unwrap();
  Expect.equal(bp250.hash(), bp250Again.hash());
  Expect.equal(bp250.hash(), BlueprintHash.digest(bp250));
  Expect.that(bp150.hash() != bp250.hash());
  Expect.that(bp250.hash() != bp350.hash());

  final mutated = [for (k => v in authored) k => v];
  mutated.set("finish", Text("aluminium"));
  final bpAlum = descriptor.build(mutated, DoorBlueprint.host(250.0, null, null, "east")).unwrap();
  Expect.that(bpAlum.hash() != bp250.hash());

  // Jamb placement (oy) and threshold depth (y) adapt cleanly to wall depth.
  final jamb150 = doorFeatureById(bp150, "jamb_left") ?? throw new Exception("Missing jamb_left");
  final jamb250 = doorFeatureById(bp250, "jamb_left") ?? throw new Exception("Missing jamb_left");
  final jamb350 = doorFeatureById(bp350, "jamb_left") ?? throw new Exception("Missing jamb_left");
  Expect.equal(doorFeatureLength(jamb150, "oy"), 30.0);
  Expect.equal(doorFeatureLength(jamb250, "oy"), 80.0);
  Expect.equal(doorFeatureLength(jamb350, "oy"), 130.0);
  Expect.equal(doorFeatureLength(doorFeatureById(bp150, "threshold") ?? throw new Exception("Missing threshold"), "y"),
    150.0);
  Expect.equal(doorFeatureLength(doorFeatureById(bp350, "threshold") ?? throw new Exception("Missing threshold"), "y"),
    350.0);

  // Wall-fit facet adapts per wall depth.
  final fit150 = bp150.facet("archkit.wall-fit") ?? throw new Exception("Missing wall-fit");
  final fit350 = bp350.facet("archkit.wall-fit") ?? throw new Exception("Missing wall-fit");
  expectDoorNumber(fit150.fields.get("exteriorReveal"), 30.0, "length");
  expectDoorNumber(fit350.fields.get("exteriorReveal"), 130.0, "length");
  expectDoorText(fit150.fields.get("wallFace"), "east");
  expectDoorBool(fit150.fields.get("fitsWall"), true);

  // Ports: opening, threshold, exterior_face.
  final openingPort = bp250.port("opening") ?? throw new Exception("Missing opening port");
  Expect.equal(openingPort.kind, "archkit.wall-opening");
  expectDoorNumber(openingPort.metadata.get("cutWidth"), 900.0, "length");
  expectDoorNumber(openingPort.metadata.get("cutHeight"), 2100.0, "length");
  expectDoorNumber(openingPort.metadata.get("cutDepth"), 252.0, "length");
  final extPort = bp250.port("exterior_face") ?? throw new Exception("Missing exterior_face port");
  switch extPort.anchor {
    case TopologyAnchor(target):
      Expect.equal(target.feature, "jamb_left");
      Expect.equal(target.kind, TopologyKind.Face);
      Expect.equal(target.selector, "front");
    default: Expect.that(false);
  }
}

@:test function doorOperationsClearWidthAndDynamicControls():Void {
  final descriptor = DoorBlueprint.descriptor();
  final host200 = DoorBlueprint.host(200.0);

  // Dynamic controls: hingeSide hidden for double & sliding; swing hidden for sliding; setback only when custom.
  final hingedState = descriptor.describe(["operation" => Text("hinged")], host200);
  final doubleState = descriptor.describe(["operation" => Text("double")], host200);
  final slidingState = descriptor.describe(["operation" => Text("sliding")], host200);
  Expect.that(hingedState.controls.get("hingeSide")?.visible == true);
  Expect.that(hingedState.controls.get("swing")?.visible == true);
  Expect.that(doubleState.controls.get("hingeSide")?.visible == false);
  Expect.that(doubleState.controls.get("swing")?.visible == true);
  Expect.that(slidingState.controls.get("hingeSide")?.visible == false);
  Expect.that(slidingState.controls.get("swing")?.visible == false);
  Expect.that(hingedState.controls.get("setback")?.visible == false);
  Expect.that(descriptor.describe(["framePosition" => Text("custom")], host200).controls.get("setback")?.visible
    == true);

  // Dynamic width bounds enforced on build(): 1800mm rejected for hinged, accepted for double & sliding.
  Expect.that(descriptor.build([
    "operation" => Text("hinged"),
    "width" => Number(1800.0, "length")
  ], host200).isErr());
  final doubleBp = descriptor.build([
    "operation" => Text("double"),
    "width" => Number(1800.0, "length")
  ], host200).unwrap();
  Expect.that(!doubleBp.hasErrors());
  Expect.that(doorFeatureById(doubleBp, "leaf_1") != null && doorFeatureById(doubleBp, "leaf_2") != null);
  expectDoorText((doubleBp.facet("archkit.ifc") ?? throw new Exception("Missing ifc")).fields.get("operationType"),
    "DOUBLE_DOOR_SINGLE_SWING");

  final slidingBp = descriptor.build([
    "operation" => Text("sliding"),
    "width" => Number(1600.0, "length")
  ], host200).unwrap();
  Expect.that(!slidingBp.hasErrors());
  final slidingLeaf1 = doorFeatureById(slidingBp, "leaf_1") ?? throw new Exception("Missing leaf_1");
  final slidingLeaf2 = doorFeatureById(slidingBp, "leaf_2") ?? throw new Exception("Missing leaf_2");
  Expect.equal(doorFeatureLength(slidingLeaf1, "y"), 30.0);
  Expect.that(doorFeatureLength(slidingLeaf1, "oy") != doorFeatureLength(slidingLeaf2, "oy"));

  // Clear-passage width validation:
  // 900mm width - 110mm frame = 790mm >= 770mm -> no findings.
  final accessible = descriptor.build(["width" => Number(900.0, "length")], host200).unwrap();
  Expect.equal(accessible.findings.length, 0);

  // 800mm width - 110mm frame = 690mm (between 600mm and 770mm) -> Warning door.accessible-width, no Error.
  final narrowWarn = descriptor.build(["width" => Number(800.0, "length")], host200).unwrap();
  Expect.that(!narrowWarn.hasErrors());
  Expect.that(narrowWarn.findings.exists(f -> f.code == "door.accessible-width" && f.severity == Warning));

  // 650mm width - 110mm frame = 540mm (< 600mm) -> Error door.clear-width.
  final tooNarrow = descriptor.build(["width" => Number(650.0, "length")], host200).unwrap();
  Expect.that(tooNarrow.hasErrors());
  Expect.that(tooNarrow.findings.exists(f -> f.code == "door.clear-width" && f.severity == Error));

  // Frame depth & host opening constraints.
  final deepFrame = descriptor.build(["frameDepth" => Number(220.0, "length")], DoorBlueprint.host(150.0)).unwrap();
  Expect.that(deepFrame.hasErrors());
  Expect.that(deepFrame.findings.exists(f -> f.code == "door.frame-depth" && f.severity == Error));

  final tightHost = descriptor.build([
    "width" => Number(1000.0, "length"),
    "height" => Number(2200.0, "length")
  ], DoorBlueprint.host(200.0, 900.0, 2100.0)).unwrap();
  Expect.that(tightHost.hasErrors());
  Expect.that(tightHost.findings.exists(f -> f.code == "door.host-width"));
  Expect.that(tightHost.findings.exists(f -> f.code == "door.host-height"));
}

@:test function doorContractInheritanceOverrideAndReset():Void {
  final descriptor = DoorBlueprint.descriptor();
  final contract = descriptor.contract("doorType", "door").unwrap();
  Expect.equal(contract.parameters.length, descriptor.inputs.length);

  final ctx = new Context();
  ctx.units.set("mm", {factor: 1.0, dimension: "length"});
  ctx.units.set("m", {factor: 1000.0, dimension: "length"});

  final source =
    'component {
  doorType "Entry" #t1 {
    width = 1000mm
    height = 2100mm
    finish = "timber"
    operation = "hinged"
  }
  door "Front" #d1 {
    type = "t1"
  }
}';

  final doc = Document.parse(source).unwrap();
  function inspect(d:Document, id:String, key:String):ParameterState {
    final model = contract.schema.validate(d, ctx, ComponentContract.path).unwrap();
    return contract.inspect(d, model, id, key).unwrap();
  }

  final inherited = inspect(doc, "d1", "width");
  Expect.that(inherited.source.match(Inherited("t1")));
  expectDoorNumber(inherited.value, 1000.0, "length");

  final edited = contract.edit(doc, "d1", ["width" => Number(900.0, "length")]).unwrap();
  expectDoorNumber(inspect(edited, "d1", "width").value, 900.0, "length");
  Expect.that(inspect(edited, "d1", "width").canReset);

  final reset = contract.reset(edited, "d1", "width").unwrap();
  expectDoorNumber(inspect(reset, "d1", "width").value, 1000.0, "length");
  Expect.that(inspect(reset, "d1", "width").source.match(Inherited("t1")));
}

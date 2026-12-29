import materia.component.Blueprint;
import materia.component.BlueprintHash;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.component.StructDescriptor;
import std.document.Document;
import std.expression.Units;
import std.expression.Value;
import std.json.Json;
import std.schema.Hxon;
import std.schema.Schema;
import std.test.Expect;
import std.units.Angle;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Pressure;
import std.units.Torque;
import std.units.Voltage;

struct SampleServoParams {
  @:Quantity(dimension: "power", unit: "W") @:Range(min: 50.0, max: 5000.0) @:Doc(text: "Rated shaft power")
  public final power:Float = 400.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 6.0, max: 60.0)
  public final shaft:Float = 14.0;
  @:Choice(values: "IP54,IP65,IP67")
  public final sealing:String = "IP65";
  @:Catalog(enabled: true)
  public final frame:String = "60mm";
  public final poles:Int = 8;
  public final brake:Bool = false;
  @:Quantity(dimension: "length", unit: "mm")
  public final cableLength:Null<Float> = null;
}

struct TypedPhysicalParams {
  @:Range(min: 6mm, max: 60mm) @:Doc(text: "Output shaft diameter")
  public final shaftDiameter:Length = 14mm;
  @:Range(min: -180deg, max: 180deg) @:Doc(text: "Joint travel limit")
  public final travelLimit:Angle = 90deg;
  @:Range(min: 50W, max: 2kW) @:Doc(text: "Rated shaft power")
  public final power:Power = 400W;
  @:Range(min: 0.2Nm, max: 25Nm)
  public final torque:Torque = 1.27Nm;
  @:Range(min: 0.5kg, max: 100kg)
  public final payload:Mass = 8kg;
  @:Range(min: 10kPa, max: 95kPa)
  public final vacuum:Pressure = 65kPa;
  @:Range(min: 10N, max: 2000N)
  public final gripForce:Force = 140N;
  @:Range(min: 6000rpm, max: 36000rpm)
  public final maxSpeed:AngularVelocity = 24000rpm;
  @:Range(min: 24V, max: 400V)
  public final busVoltage:Voltage = 230V;
  @:Range(min: 5A, max: 500A)
  public final maxCurrent:Current = 350A;
  @:Range(min: 0.15mm, max: 1.2mm)
  public final wireDia:Length = 0.35mm;
  public final clearance:Null<Length> = null;
  @:Range(min: 1, max: 8)
  public final poles:Int = 4;
  @:Choice(values: "IP54,IP65,IP67")
  public final sealing:String = "IP65";
}

@:test function blueprintHashDetectsChangesAndNormalizesOrder():Void {
  final bp1 = Blueprint("acme.servo", "1.0", Blueprint.featuresBody([
    BlueprintFeature("body", "box", [
      "x" => Number(60.0, "length"),
      "y" => Number(60.0, "length"),
      "z" => Number(-0.0, "length")
    ])
  ]), [
    BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0, 0, 120)),
    BlueprintPort.topology("flange", "machinekit.flange", "body", Face, "front")
  ], [
    BlueprintFacet("machinekit.motor-rating",
      ["power" => Number(400, "power"), "torque" => Number(1.27, "torque")]),
    BlueprintFacet("materialkit.material", ["id" => Text("aluminum-6061")])
  ], []);

  // Reversed port, facet and map key order + positive 0.0 must hash identically
  final bp2 = Blueprint("acme.servo", "1.0", Blueprint.featuresBody([
    BlueprintFeature("body", "box", [
      "z" => Number(0.0, "length"),
      "y" => Number(60.0, "length"),
      "x" => Number(60.0, "length")
    ])
  ]), [
    BlueprintPort.topology("flange", "machinekit.flange", "body", Face, "front"),
    BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0, 0, 120))
  ], [
    BlueprintFacet("materialkit.material", ["id" => Text("aluminum-6061")]),
    BlueprintFacet("machinekit.motor-rating", ["torque" => Number(1.27, "torque"), "power" => Number(400, "power")])
  ], []);

  Expect.equal(bp1.hash(), bp2.hash());
  Expect.equal(bp1.hash().codePointCount(), 64);

  // Changing feature geometry without bumping version MUST change hash
  final bp3 = Blueprint("acme.servo", "1.0", Blueprint.featuresBody([
    BlueprintFeature("body", "box", [
      "x" => Number(62.0, "length"),
      "y" => Number(60.0, "length"),
      "z" => Number(0.0, "length")
    ])
  ]), bp1.ports, bp1.facets, []);
  Expect.that(bp1.hash() != bp3.hash());
  Expect.that(bp1.port("flange") != null);
  Expect.that(bp1.facet("machinekit.motor-rating") != null);
  Expect.that(!bp1.hasErrors());
}

@:test function descriptorDescribeBuildAndHostInputs():Void {
  final window = ComponentDescriptor({id: "archkit.window", label: "Studio Window", version: "1.0", sourceKind: Code}, [
    InputSpec("width", "quantity:length", Number(1200, "length"), "mm", ParameterHints([], 400, 3000)),
    InputSpec("style", "String", Text("fixed"), null, ParameterHints(["fixed", "casement"]))
  ], [
    HostInputSpec("wallDepth", "quantity:length", true, "Thickness of hosting wall")
  ], (inputs, host) -> {
    final w = switch inputs.get("width") {
      case Number(n, _): n;
      default: 1200.0;
    };
    final wallDepth = switch host.get("wallDepth") {
      case Number(n, _): n;
      default: 200.0;
    };
    Ok(Blueprint("archkit.window", "1.0", Blueprint.featuresBody([
      BlueprintFeature("frame", "box", ["x" => Number(w, "length"), "y" => Number(wallDepth, "length")])
    ]), [
      BlueprintPort.datum("opening", "archkit.wall-opening", BlueprintPose.identity())
    ], [
      BlueprintFacet("archkit.schedule", [
        "width" => Number(w, "length"),
        "wallDepth" => Number(wallDepth, "length")
      ])
    ], []));
  }, (inputs, _) -> {
    final style = switch inputs.get("style") {
      case Text(s): s;
      default: "fixed";
    };
    final maxWidth = style == "casement" ? 1800.0 : 3000.0;
    InterfaceState([
      "width" => FieldControl(ParameterHints([], 400, maxWidth), true, true, Number(1200, "length"))
    ], []);
  });

  // Missing required host input is rejected
  Expect.that(window.build(Map()).isErr());

  // Dynamic bound from describe() rejects casement width 2200mm, allows fixed width 2200mm
  final host250:Map<String, Value> = ["wallDepth" => Number(250, "length")];
  Expect.that(window.build(["style" => Text("casement"), "width" => Number(2200, "length")], host250).isErr());
  final ok250 = window.build(["style" => Text("fixed"), "width" => Number(2200, "length")], host250).unwrap();
  final ok400 = window.build(["style" => Text("fixed"), "width" => Number(2200, "length")],
    ["wallDepth" => Number(400, "length")]).unwrap();
  Expect.that(ok250.hash() != ok400.hash());

  // Contract derivation works cleanly with ComponentContract (both custom and default block kinds)
  final contract = window.contract("windowType", "window").unwrap();
  Expect.equal(contract.parameters.length, 2);
  final defaultContract = window.contract().unwrap();
  Expect.equal(defaultContract.parameters.length, 2);
}

@:test function descriptorAppliesDynamicDefaultsForUnauthoredFields():Void {
  final motor = ComponentDescriptor({id: "acme.motor", label: "Motor", version: "1.0", sourceKind: Code}, [
    InputSpec("series", "String", Text("60mm"), null, ParameterHints(["40mm", "60mm"], null, null, true)),
    InputSpec("power", "quantity:power", Number(400, "power"), "W", ParameterHints([], 50, 1000))
  ], [], (inputs, _) -> Ok(Blueprint("acme.motor", "1.0", Blueprint.featuresBody([]), [], [
    BlueprintFacet("rating", ["power" => inputs.get("power") ?? Nil])
  ], [])), (inputs, _) -> {
    final series = switch inputs.get("series") {
      case Text(s): s;
      default: "60mm";
    };
    final isSmall = series == "40mm";
    InterfaceState([
      "power" => FieldControl(ParameterHints([], isSmall ? 50 : 200, isSmall ? 200 : 1000), true, true,
        Number(isSmall ? 100 : 400, "power"))
    ], []);
  });
  // Switching series to "40mm" without authoring "power" adopts dynamic default 100 W instead of failing at 400 W
  final small = motor.build(["series" => Text("40mm")]).unwrap();
  Expect.that(small.facet("rating")?.fields?.get("power") == Number(100, "power"));
  // Explicitly authoring an out-of-range power still fails validation
  Expect.that(motor.build(["series" => Text("40mm"), "power" => Number(400, "power")]).isErr());
}

@:test function valueEquatableComparesScalarsListsAndRecords():Void {
  Expect.that(Value.Number(100.0, "power") == Value.Number(100.0, "power"));
  Expect.that(Value.Number(100.0, "power") != Value.Number(100.0, "length"));
  Expect.that(Value.List([Text("a"), Number(1.0, "")]) == Value.List([Text("a"), Number(1.0, "")]));
  final recA = Value.Record(["a" => Number(1.0, "length"), "b" => Boolean(true)]);
  final recB = Value.Record(["b" => Boolean(true), "a" => Number(1.0, "length")]);
  Expect.that(recA == recB);
  Expect.that(recA != Value.Record(["a" => Number(2.0, "length"), "b" => Boolean(true)]));
}

@:test function structDescriptorDerivesInputsAndDecodesTypedStruct():Void {
  final inputs = StructDescriptor.inputsFrom(typeInfo<SampleServoParams>()).unwrap();
  Expect.equal(inputs.length, 7);

  final byName = Map<String, InputSpec>();
  for (s in inputs) byName.set(s.name, s);

  final power = byName.get("power");
  Expect.that(power != null);
  if (power != null) {
    Expect.equal(power.type, "quantity:power");
    Expect.equal(power.unit ?? "", "W");
    Expect.that(power.hints.minimum == 50.0);
    Expect.that(power.hints.maximum == 5000.0);
    Expect.equal(power.description, "Rated shaft power");
  }

  final sealing = byName.get("sealing");
  Expect.that(sealing != null && sealing.hints.choices.length == 3 && sealing.hints.choices[1] == "IP65");

  final frame = byName.get("frame");
  Expect.that(frame != null && frame.hints.catalog);

  final cable = byName.get("cableLength");
  Expect.that(cable != null && cable.type == "Null<quantity:length>" && !cable.required);

  // Decode resolved values back into strongly-typed Haxeon struct
  final resolved:Map<String, Value> = [
    "power" => Number(750.0, "power"),
    "shaft" => Number(19.0, "length"),
    "sealing" => Text("IP67"),
    "frame" => Text("80mm"),
    "poles" => Number(10.0, ""),
    "brake" => Boolean(true),
    "cableLength" => Number(3000.0, "length")
  ];
  final json = StructDescriptor.valuesToJson(resolved).unwrap();
  final decoded = Json.decode<SampleServoParams>(json).unwrap();
  Expect.equal(decoded.power, 750.0);
  Expect.equal(decoded.shaft, 19.0);
  Expect.equal(decoded.sealing, "IP67");
  Expect.equal(decoded.frame, "80mm");
  Expect.equal(decoded.poles, 10);
  Expect.that(decoded.brake);
  Expect.that(decoded.cableLength == 3000.0);
}

@:test function scopedRegistryIsolatesForksAndVersions():Void {
  final base = ComponentRegistry();
  final d1 = ComponentDescriptor({id: "acme.lug", label: "Lug", version: "1.0", sourceKind: HxonPart}, [], [],
    (_, _) -> Ok(Blueprint("acme.lug", "1.0",
    Blueprint.hxonBody("lug", 'part "Lug" { import "Body" #a1 { asset = "lug.step" sha256 = "abc" } }', Map()),
    [], [], [], [PinnedAssetRef("lug.step", "abc", "step")])));
  Expect.that(base.register(d1).isOk());
  Expect.that(base.register(d1).isErr());

  final projectA = base.fork();
  final projectB = base.fork();
  final d2 = ComponentDescriptor({id: "acme.lug", label: "Lug", version: "2.0", sourceKind: HxonPart}, [], [],
    (_, _) -> Ok(Blueprint("acme.lug", "2.0",
    Blueprint.hxonBody("lug2", 'part "Lug" { import "Body" #a1 { asset = "lug2.step" sha256 = "def" } }', Map()),
    [], [], [], [PinnedAssetRef("lug2.step", "def", "step")])));
  Expect.that(projectA.register(d2).isOk());

  Expect.equal(projectA.resolve("acme.lug", "2.0").unwrap().version, "2.0");
  Expect.that(projectB.resolve("acme.lug", "2.0").isErr());
  Expect.equal(projectB.resolve("acme.lug").unwrap().version, "1.0");
}

@:test function hxonPartHashIsFormatInvariantAndDetectsSemanticChanges():Void {
  final compact =
    'part "Mount Plate" #p0 {
  material = "aluminum-6061"
  param "thickness" #p1 { value = 12mm export = true min = 6 max = 40 }
  block "Body" #b1 { x = 100mm y = 80mm z = param.thickness.value }
  port "base" #pt1 { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm axis = [0, 0, 1] }
  facet "machinekit.purchasing" #f1 { key = "partNumber" text = "PLT-100X80X12" }
}';

  final reformatted =
    '// Leading comment added by author
part "Mount Plate" #p0 {
    material = "aluminum-6061"

    // Extra blank lines, multi-line fields, tabs/spaces, trailing comma, CRLF, and comments
    param "thickness" #p1 {
        export = true
        max = 40
        min = 6
        value = 12mm
    }


    block "Body" #b1 {
        x = 100mm
        y = 80mm
        z = param.thickness.value
    }

    port "base" #pt1 {
        kind = "cadkit.frame"
        anchor = "datum"
        x = 0mm
        y = 0mm
        z = 0mm
        axis = [0,0,1,]
    }

    facet "machinekit.purchasing" #f1 {
        text = "PLT-100X80X12"
        key = "partNumber"
    }
}
';
  final crlfReformatted = reformatted.replace("\n", "\r\n");
  final docFormatted = Document.parse(compact).unwrap().format().unwrap().source;

  final bpCompact = Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", compact, Map()), [], [], []);
  final bpReformatted = Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", reformatted, Map()), [], [],
    []);
  final bpCrlf = Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", crlfReformatted, Map()), [], [],
    []);
  final bpDocFmt = Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", docFormatted, Map()), [], [],
    []);

  final baseHash = bpCompact.hash();
  Expect.equal(baseHash.codePointCount(), 64);
  Expect.equal(bpReformatted.hash(), baseHash);
  Expect.equal(bpCrlf.hash(), baseHash);
  Expect.equal(bpDocFmt.hash(), baseHash);

  // Semantic changes must all produce distinct hashes:
  // 1. Param value change
  final paramChanged = compact.replace("value = 12mm", "value = 14mm");
  Expect.that(Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", paramChanged, Map()), [], [], [])
    .hash() != baseHash);
  // 2. Material change
  final materialChanged = compact.replace("aluminum-6061", "steel-304");
  Expect.that(Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", materialChanged, Map()), [], [], [])
    .hash() != baseHash);
  // 3. Block dimension change
  final dimChanged = compact.replace("x = 100mm", "x = 105mm");
  Expect.that(Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", dimChanged, Map()), [], [], [])
    .hash() != baseHash);
  // 4. Port change
  final portChanged = compact.replace("z = 0mm", "z = 5mm");
  Expect.that(Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", portChanged, Map()), [], [], [])
    .hash() != baseHash);
  // 5. Facet change
  final facetChanged = compact.replace("PLT-100X80X12", "PLT-100X80X14");
  Expect.that(Blueprint("parts/plate", "1.0.0", Blueprint.hxonBody("parts/plate", facetChanged, Map()), [], [], [])
    .hash() != baseHash);

  // Unparseable source falls back safely without throwing and remains sensitive to edits.
  final invalidA = Blueprint("parts/raw", "1.0.0", Blueprint.hxonBody("parts/raw", "not { valid hxon", Map()), [], [],
    []);
  final invalidB = Blueprint("parts/raw", "1.0.0", Blueprint.hxonBody("parts/raw", "not { valid hxon!", Map()), [], [],
    []);
  Expect.equal(invalidA.hash().codePointCount(), 64);
  Expect.that(invalidA.hash() != invalidB.hash());
}

@:test function structDescriptorAutoDerivesPhysicalQuantitiesAndRoundTrips():Void {
  final inputs = StructDescriptor.inputsFrom(typeInfo<TypedPhysicalParams>()).unwrap();
  Expect.equal(inputs.length, 14);
  final byName = Map<String, InputSpec>();
  for (s in inputs) byName.set(s.name, s);

  function expectQuantitySpec(name:String, expectedType:String, expectedUnit:String, expectedDefault:Float,
      expectedMin:Float, expectedMax:Float):Void {
    final spec = byName.get(name);
    Expect.that(spec != null);
    if (spec == null) return;
    Expect.equal(spec.type, expectedType);
    Expect.equal(spec.unit ?? "", expectedUnit);
    Expect.that(!spec.required);
    Expect.that(spec.hints.minimum != null && Math.abs(spec.hints.minimum - expectedMin) < 1e-9);
    Expect.that(spec.hints.maximum != null && Math.abs(spec.hints.maximum - expectedMax) < 1e-9);
    switch spec.defaultValue {
      case Number(n, dim):
        Expect.that(Math.abs(n - expectedDefault) < 1e-9);
        Expect.equal(dim, expectedType.removePrefix("quantity:"));
      default:
        Expect.that(false);
    }
  }

  expectQuantitySpec("shaftDiameter", "quantity:length", "mm", 14.0, 6.0, 60.0);
  expectQuantitySpec("travelLimit", "quantity:angle", "deg", 90.0, -180.0, 180.0);
  expectQuantitySpec("power", "quantity:power", "W", 400.0, 50.0, 2000.0);
  expectQuantitySpec("torque", "quantity:torque", "Nm", 1.27, 0.2, 25.0);
  expectQuantitySpec("payload", "quantity:mass", "kg", 8.0, 0.5, 100.0);
  expectQuantitySpec("vacuum", "quantity:pressure", "kPa", 65.0, 10.0, 95.0);
  expectQuantitySpec("gripForce", "quantity:force", "N", 140.0, 10.0, 2000.0);
  expectQuantitySpec("maxSpeed", "quantity:angular_velocity", "rpm", 24000.0, 6000.0, 36000.0);
  expectQuantitySpec("busVoltage", "quantity:voltage", "V", 230.0, 24.0, 400.0);
  expectQuantitySpec("maxCurrent", "quantity:current", "A", 350.0, 5.0, 500.0);
  expectQuantitySpec("wireDia", "quantity:length", "mm", 0.35, 0.15, 1.2);

  final clearance = byName.get("clearance");
  Expect.that(clearance != null && clearance.type == "Null<quantity:length>" && clearance.unit == "mm"
    && !clearance.required);

  final poles = byName.get("poles");
  Expect.that(poles != null && poles.type == "Int" && poles.hints.minimum == 1.0 && poles.hints.maximum == 8.0);

  // fromValueMap handles BOTH dimensioned display values (14mm -> 14.0 "length") AND legacy unitless display numbers (65 -> 65.0 "")
  final authored:Map<String, Value> = [
    "shaftDiameter" => Number(19.0, "length"),
    "travelLimit" => Number(-45.0, "angle"),
    "power" => Number(750.0, "power"),
    "torque" => Number(2.39, "torque"),
    "payload" => Number(12.5, "mass"),
    "vacuum" => Number(70.0, ""), // legacy unitless display kPa
    "gripForce" => Number(250.0, "force"),
    "maxSpeed" => Number(18000.0, ""), // legacy unitless display rpm
    "busVoltage" => Number(48.0, "voltage"),
    "maxCurrent" => Number(400.0, "current"),
    "wireDia" => Number(0.5, "length"),
    "clearance" => Number(2.5, "length"),
    "poles" => Number(6.0, ""),
    "sealing" => Text("IP67")
  ];
  final decoded = StructDescriptor.fromValueMap<TypedPhysicalParams>(authored).unwrap();
  Expect.that(decoded.shaftDiameter.approxEqual(19mm, 1e-6mm));
  Expect.that(decoded.travelLimit.approxEqual(-45deg, 1e-9rad));
  Expect.that(decoded.power.approxEqual(750W, 1e-6W));
  Expect.that(decoded.torque.approxEqual(2.39Nm, 1e-6Nm));
  Expect.that(decoded.payload.approxEqual(12.5kg, 1e-6kg));
  Expect.that(decoded.vacuum.approxEqual(70kPa, 1e-3Pa));
  Expect.that(decoded.gripForce.approxEqual(250N, 1e-6N));
  Expect.that(decoded.maxSpeed.approxEqual(18000rpm, 1e-3rpm));
  Expect.that(decoded.busVoltage.approxEqual(48V, 1e-6V));
  Expect.that(decoded.maxCurrent.approxEqual(400A, 1e-6A));
  Expect.that(decoded.wireDia.approxEqual(0.5mm, 1e-6mm));
  Expect.that(decoded.clearance != null && decoded.clearance.approxEqual(2.5mm, 1e-6mm));
  Expect.equal(decoded.poles, 6);
  Expect.equal(decoded.sealing, "IP67");

  // Round-trip back via toValueMap<T> produces canonical display-unit Value entries
  final roundTripped = StructDescriptor.toValueMap(decoded).unwrap();
  Expect.that(roundTripped.get("shaftDiameter") == Value.Number(19.0, "length"));
  Expect.that(roundTripped.get("travelLimit") == Value.Number(-45.0, "angle"));
  Expect.that(roundTripped.get("power") == Value.Number(750.0, "power"));
  Expect.that(roundTripped.get("vacuum") == Value.Number(70.0, "pressure"));
  Expect.that(roundTripped.get("maxSpeed") == Value.Number(18000.0, "angular_velocity"));
  Expect.that(roundTripped.get("clearance") == Value.Number(2.5, "length"));

  // Dimension mismatch is explicitly rejected
  final wrongDim:Map<String, Value> = ["shaftDiameter" => Number(30.0, "angle")];
  Expect.that(StructDescriptor.fromValueMap<TypedPhysicalParams>(wrongDim).isErr());

  // Nullable quantity decodes Nil to null
  final withNullClearance = StructDescriptor.fromValueMap<TypedPhysicalParams>(["clearance" => Nil]).unwrap();
  Expect.that(withNullClearance.clearance == null);
  Expect.that(withNullClearance.shaftDiameter.approxEqual(14mm, 1e-6mm));

  // Schema.derive<T>() and ComponentDescriptor.contract() both work seamlessly with the same struct
  final derived = Schema.derive<TypedPhysicalParams>().unwrap();
  final shaftRule = derived.fieldRule("TypedPhysicalParams", "shaftDiameter");
  Expect.that(shaftRule != null && shaftRule.type == "quantity:length" && shaftRule.range != null);
  final encodedHxon = Hxon.encode(decoded, null, Units.metricMm()).unwrap();
  final decodedHxon = Hxon.decode<TypedPhysicalParams>(encodedHxon, null, Units.metricMm()).unwrap();
  Expect.that(decodedHxon.shaftDiameter.approxEqual(19mm, 1e-6mm));
  Expect.that(decodedHxon.vacuum.approxEqual(70kPa, 1e-3Pa));

  final desc = ComponentDescriptor({id: "test.typed", label: "Typed", version: "1.0", sourceKind: Code}, inputs, [],
    (_, _) -> Ok(Blueprint("test.typed", "1.0", Blueprint.featuresBody([]), [], [], [])));
  final contract = desc.contract("typedType", "typed").unwrap();
  Expect.equal(contract.parameters.length, 14);
  Expect.equal(contract.unitSuffix("length") ?? "", "mm");
  Expect.equal(contract.unitSuffix("angle") ?? "", "deg");
  Expect.equal(contract.unitSuffix("pressure") ?? "", "kPa");
  Expect.equal(contract.unitSuffix("angular_velocity") ?? "", "rpm");
}

@:test function unifiedPartBodyHelpersAndCanonicalHashBitExact():Void {
  final featuresBp = Blueprint("acme.block", "1.0.0", Blueprint.featuresBody([
    BlueprintFeature("b1", "box", [
      "x" => Number(20.0, "length"),
      "y" => Number(10.0, "length"),
      "z" => Number(5.0, "length")
    ])
  ]), [], [], []);
  Expect.that(featuresBp.isPart());
  Expect.that(featuresBp.partSource() != null);
  final fs = featuresBp.partFeatures();
  Expect.that(fs != null && fs.length == 1);
  Expect.that(featuresBp.hxonSource() == null);
  Expect.that(BlueprintHash.canonical(featuresBp).contains("|body=features["));

  final hxonBp = Blueprint("parts/block", "1.0.0",
    Blueprint.hxonBody("parts/block", 'part "Block" { block "B" #b1 { x = 20mm y = 10mm z = 5mm } }', Map()), [], [],
    []);
  Expect.that(hxonBp.isPart());
  Expect.that(hxonBp.partSource() != null);
  Expect.that(hxonBp.partFeatures() == null);
  final hxon = hxonBp.hxonSource();
  Expect.that(hxon != null && hxon.documentId == "parts/block");
  Expect.that(BlueprintHash.canonical(hxonBp).contains("|body=hxonPart{doc="));

  final subBp = Blueprint("acme.sub", "1.0.0", SubAssembly([]), [], [], []);
  Expect.that(!subBp.isPart());
  Expect.that(subBp.partSource() == null);
  Expect.that(subBp.partFeatures() == null);
  Expect.that(subBp.hxonSource() == null);
  Expect.that(BlueprintHash.canonical(subBp).contains("|body=sub["));
}

@:test function hxonBodyNameChangesTheHashOnlyWhenSet():Void {
  final source = 'part "P" { block "B" #b1 { x = 20mm y = 10mm z = 5mm } }';
  function digest(body:BlueprintBody):String return Blueprint("parts/p", "1.0.0", body, [], [], []).hash();
  final whole = digest(Blueprint.hxonBody("parts/p", source, Map()));
  // Pinned before bodies existed: a whole part must keep its digest.
  Expect.equal(whole, "0a51e7b5d9563eeca395e716236b272031e6ccb680b4ad644bad86b7dc426674");
  Expect.equal(digest(Part(HxonSource("parts/p", source, Map()))), whole);
  final lid = digest(Blueprint.hxonBody("parts/p", source, Map(), "lid"));
  Expect.that(lid != whole && lid != digest(Blueprint.hxonBody("parts/p", source, Map(), "base")));
}

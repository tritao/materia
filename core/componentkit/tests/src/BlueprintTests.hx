import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.ComponentRegistry;
import componentkit.StructDescriptor;
import std.document.Document;
import std.expression.Value;
import std.json.Json;
import std.test.Expect;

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

@:test function blueprintHashDetectsChangesAndNormalizesOrder():Void {
  final bp1 = new Blueprint("acme.servo", "1.0", FeatureGraph([
    new BlueprintFeature("body", "box", [
      "x" => Number(60.0, "length"),
      "y" => Number(60.0, "length"),
      "z" => Number(-0.0, "length")
    ])
  ]), [
    BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0, 0, 120)),
    BlueprintPort.topology("flange", "machinekit.flange", "body", Face, "front")
  ], [
    new BlueprintFacet("machinekit.motor-rating",
      ["power" => Number(400, "power"), "torque" => Number(1.27, "torque")]),
    new BlueprintFacet("materialkit.material", ["id" => Text("aluminum-6061")])
  ], []);

  // Reversed port, facet and map key order + positive 0.0 must hash identically
  final bp2 = new Blueprint("acme.servo", "1.0", FeatureGraph([
    new BlueprintFeature("body", "box", [
      "z" => Number(0.0, "length"),
      "y" => Number(60.0, "length"),
      "x" => Number(60.0, "length")
    ])
  ]), [
    BlueprintPort.topology("flange", "machinekit.flange", "body", Face, "front"),
    BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0, 0, 120))
  ], [
    new BlueprintFacet("materialkit.material", ["id" => Text("aluminum-6061")]),
    new BlueprintFacet("machinekit.motor-rating", ["torque" => Number(1.27, "torque"), "power" => Number(400, "power")])
  ], []);

  Expect.equal(bp1.hash(), bp2.hash());
  Expect.equal(bp1.hash().codePointCount(), 64);

  // Changing feature geometry without bumping version MUST change hash
  final bp3 = new Blueprint("acme.servo", "1.0", FeatureGraph([
    new BlueprintFeature("body", "box", [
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
  final window = new ComponentDescriptor("archkit.window", "Studio Window", "1.0", Code, [
    new InputSpec("width", "quantity:length", Number(1200, "length"), "mm", new ParameterHints([], 400, 3000)),
    new InputSpec("style", "String", Text("fixed"), null, new ParameterHints(["fixed", "casement"]))
  ], [
    new HostInputSpec("wallDepth", "quantity:length", true, "Thickness of hosting wall")
  ], (inputs, host) -> {
    final w = switch inputs.get("width") {
      case Number(n, _): n;
      default: 1200.0;
    };
    final wallDepth = switch host.get("wallDepth") {
      case Number(n, _): n;
      default: 200.0;
    };
    Ok(new Blueprint("archkit.window", "1.0", FeatureGraph([
      new BlueprintFeature("frame", "box", ["x" => Number(w, "length"), "y" => Number(wallDepth, "length")])
    ]), [
      BlueprintPort.datum("opening", "archkit.wall-opening", BlueprintPose.identity())
    ], [
      new BlueprintFacet("archkit.schedule", [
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
    new InterfaceState([
      "width" => new FieldControl(new ParameterHints([], 400, maxWidth), true, true, Number(1200, "length"))
    ], []);
  });

  // Missing required host input is rejected
  Expect.that(window.build(new Map()).isErr());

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
  final motor = new ComponentDescriptor("acme.motor", "Motor", "1.0", Code, [
    new InputSpec("series", "String", Text("60mm"), null, new ParameterHints(["40mm", "60mm"], null, null, true)),
    new InputSpec("power", "quantity:power", Number(400, "power"), "W", new ParameterHints([], 50, 1000))
  ], [], (inputs, _) -> Ok(new Blueprint("acme.motor", "1.0", FeatureGraph([]), [], [
    new BlueprintFacet("rating", ["power" => inputs.get("power") ?? Nil])
  ], [])), (inputs, _) -> {
    final series = switch inputs.get("series") {
      case Text(s): s;
      default: "60mm";
    };
    final isSmall = series == "40mm";
    new InterfaceState([
      "power" => new FieldControl(new ParameterHints([], isSmall ? 50 : 200, isSmall ? 200 : 1000), true, true,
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

  final byName = new Map<String, InputSpec>();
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
  final base = new ComponentRegistry();
  final d1 = new ComponentDescriptor("acme.lug", "Lug", "1.0", HxonPart, [], [],
    (_, _) -> Ok(new Blueprint("acme.lug", "1.0", PinnedAsset("lug.step", "abc", "step"), [], [], [])));
  Expect.that(base.register(d1).isOk());
  Expect.that(base.register(d1).isErr());

  final projectA = base.fork();
  final projectB = base.fork();
  final d2 = new ComponentDescriptor("acme.lug", "Lug", "2.0", HxonPart, [], [],
    (_, _) -> Ok(new Blueprint("acme.lug", "2.0", PinnedAsset("lug2.step", "def", "step"), [], [], [])));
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

  final bpCompact = new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", compact, new Map()), [], [], []);
  final bpReformatted = new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", reformatted, new Map()), [], [],
    []);
  final bpCrlf = new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", crlfReformatted, new Map()), [], [], []);
  final bpDocFmt = new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", docFormatted, new Map()), [], [], []);

  final baseHash = bpCompact.hash();
  Expect.equal(baseHash.codePointCount(), 64);
  Expect.equal(bpReformatted.hash(), baseHash);
  Expect.equal(bpCrlf.hash(), baseHash);
  Expect.equal(bpDocFmt.hash(), baseHash);

  // Semantic changes must all produce distinct hashes:
  // 1. Param value change
  final paramChanged = compact.replace("value = 12mm", "value = 14mm");
  Expect.that(new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", paramChanged, new Map()), [], [], [])
    .hash() != baseHash);
  // 2. Material change
  final materialChanged = compact.replace("aluminum-6061", "steel-304");
  Expect.that(new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", materialChanged, new Map()), [], [], [])
    .hash() != baseHash);
  // 3. Block dimension change
  final dimChanged = compact.replace("x = 100mm", "x = 105mm");
  Expect.that(new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", dimChanged, new Map()), [], [], [])
    .hash() != baseHash);
  // 4. Port change
  final portChanged = compact.replace("z = 0mm", "z = 5mm");
  Expect.that(new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", portChanged, new Map()), [], [], [])
    .hash() != baseHash);
  // 5. Facet change
  final facetChanged = compact.replace("PLT-100X80X12", "PLT-100X80X14");
  Expect.that(new Blueprint("parts/plate", "1.0.0", HxonPart("parts/plate", facetChanged, new Map()), [], [], [])
    .hash() != baseHash);

  // Unparseable source falls back safely without throwing and remains sensitive to edits.
  final invalidA = new Blueprint("parts/raw", "1.0.0", HxonPart("parts/raw", "not { valid hxon", new Map()), [], [],
    []);
  final invalidB = new Blueprint("parts/raw", "1.0.0", HxonPart("parts/raw", "not { valid hxon!", new Map()), [], [],
    []);
  Expect.equal(invalidA.hash().codePointCount(), 64);
  Expect.that(invalidA.hash() != invalidB.hash());
}

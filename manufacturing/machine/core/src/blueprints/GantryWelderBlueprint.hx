package materia.machine.blueprints;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.WeldingFacet;
import std.expression.Value;
import std.units.Current;
import std.units.Length;
import std.units.Power;
import std.units.Speed;
import std.units.Voltage;
import std.units.Volume;

/** Single-source parameter struct for the ADR-006 coded gantry welder blueprint. */
struct GantryWelderParams {
  @:Range(min: 600mm, max: 3000mm) @:Doc(text: "Gantry X-axis bridge span")
  public final spanX:Length = 1200mm;
  @:Range(min: 400mm, max: 2500mm) @:Doc(text: "Gantry Y-axis carriage travel")
  public final travelY:Length = 1000mm;
  @:Range(min: 200mm, max: 1200mm) @:Doc(text: "Vertical Z-axis torch stroke")
  public final zStroke:Length = 600mm;
  @:Range(min: 150A, max: 500A) @:Doc(text: "MIG welding torch continuous current rating")
  public final torchAmpRating:Current = 350A;
  @:Choice(values: "integrated,external,push-pull") @:Doc(text: "MIG wire feed configuration")
  public final wireFeed:String = "integrated";
}

/**
 * ADR-006 Order of Work #4: Coded Gantry Welder Blueprint (pure data, zero CadKit/collisionkit imports).
 *
 * Represents ONLY the calculated gantry machine (bridge, carriage, Z column, CA welding head, and
 * optional on-bridge wire feeder). User-authored cell items — work table, fixtures, gas cylinder,
 * welding power source, hoses, power cables, and consumables — live alongside this single occurrence
 * in the fixed-grammar `.assembly.hxon` file with zero overlay reconciliation.
 */
class GantryWelderBlueprint {
  public static inline final ID = "machinekit.welding.gantry-welder";
  public static inline final LABEL = "Gantry Welder";
  public static inline final DEFAULT_VERSION = "1.0.0";

  static final FRAME_END_MARGIN:Length = Length.mm(120.0);
  static final WORK_PLANE_Z:Length = Length.mm(800.0);
  static final TORCH_CLEARANCE_Z:Length = Length.mm(180.0);
  static final TORCH_FORWARD_REACH:Length = Length.mm(120.0);
  static final HEAVY_SPAN_THRESHOLD:Length = Length.mm(2000.0);
  static final WATER_COOLED_AMP_THRESHOLD:Current = Current.amps(350.0);
  static final NOMINAL_ARC_VOLTAGE:Voltage = Voltage.volts(28.0);
  static final WIRE_DIAMETER:Length = Length.mm(1.2);
  static final NOMINAL_STICKOUT:Length = Length.mm(15.0);
  static final MAX_WIRE_SPEED:Speed = Speed.mps(18.0 / 60.0);

  public static function wireFeedChoices():Array<String> return ["integrated", "external", "push-pull"];

  /** Whether the torch current rating requires water cooling (`> 350 A`). */
  public static function requiresWaterCooling(torchCurrent:Current):Bool
    return torchCurrent > WATER_COOLED_AMP_THRESHOLD;

  /** Nominal continuous MIG arc power at 28 V (`NOMINAL_ARC_VOLTAGE * torchCurrent`). */
  public static function nominalArcPower(torchCurrent:Current):Power
    return NOMINAL_ARC_VOLTAGE * torchCurrent;

  /** Usable welding work envelope volume `spanX * travelY * zStroke`. */
  public static function workEnvelopeVolume(spanX:Length, travelY:Length, zStroke:Length):Volume
    return (spanX * travelY) * zStroke;

  /** Create a pure-data `ComponentDescriptor` for the coded gantry welder.
      `frameMarginDeltaMm` simulates a generator layout change for blueprint-hash drift tests. */
  public static function descriptor(?version:String, ?frameMarginDeltaMm:Float):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final delta = Length.mm(frameMarginDeltaMm ?? 0.0);
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<GantryWelderParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid GantryWelderParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Assembly}, inputs, [],
      (resolved, host) -> build(ver, delta,
      resolved, host), (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final spanX = Length.mm(readNumber(inputs, "spanX", 1200.0));
    final wireFeed = switch inputs.get("wireFeed") {
      case Text(s): s;
      default: "integrated";
    };

    final choices = wireFeedChoices();
    final controls:Map<String, FieldControl> = [
      "spanX" => FieldControl(ParameterHints([], 600.0, 3000.0, false), true, true,
        Number(1200.0, Length.DIMENSION)),
      "travelY" => FieldControl(ParameterHints([], 400.0, 2500.0, false), true, true,
        Number(1000.0, Length.DIMENSION)),
      "zStroke" => FieldControl(ParameterHints([], 200.0, 1200.0, false), true, true,
        Number(600.0, Length.DIMENSION)),
      "torchAmpRating" => FieldControl(ParameterHints([], 150.0, 500.0, false), true, true,
        Number(350.0, Current.DIMENSION)),
      "wireFeed" => FieldControl(ParameterHints(choices, null, null, false), true, true,
        Text("integrated"))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (!choices.contains(wireFeed)) {
      findings.push(ComponentDiagnostic("gantry-welder.wire-feed.unknown", "wireFeed",
        'Unknown wireFeed configuration "$wireFeed"', Error));
    }
    final conduitWarn = longConduitFinding(spanX, wireFeed);
    if (conduitWarn != null) findings.push(conduitWarn);
    return InterfaceState(controls, findings);
  }

  static function build(version:String, frameMarginDelta:Length, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<GantryWelderParams>(inputs)
      .mapErr(e -> 'Invalid gantry welder parameters: $e');

    if (!wireFeedChoices().contains(params.wireFeed)) {
      return Err('Unknown wireFeed configuration "${params.wireFeed}"');
    }

    final spanX = params.spanX;
    final travelY = params.travelY;
    final zStroke = params.zStroke;
    final torchCurrent = params.torchAmpRating;

    final endMargin = FRAME_END_MARGIN + frameMarginDelta;
    final footprintXLen = spanX + endMargin * 2.0;
    final footprintYLen = travelY + endMargin * 2.0;
    final footprintX = round3(footprintXLen.toMm());
    final footprintY = round3(footprintYLen.toMm());
    final frameProfile = spanX >= HEAVY_SPAN_THRESHOLD ? "HFS8-8080" : "HFS5-4040";
    final gantryBridgeZLen = WORK_PLANE_Z + zStroke + TORCH_CLEARANCE_Z;
    final gantryBridgeZ = round3(gantryBridgeZLen.toMm());
    final cooling = requiresWaterCooling(torchCurrent) ? "water-cooled" : "air-cooled";
    final arcPower = nominalArcPower(torchCurrent);

    // Nominal mid-travel torch TCP pose (responds directly to spanX, travelY, and zStroke).
    final torchTipX = round3((footprintXLen / 2.0).toMm());
    final torchTipY = round3((footprintYLen / 2.0 + TORCH_FORWARD_REACH).toMm());
    final torchTipZ = round3((WORK_PLANE_Z + zStroke / 2.0).toMm());
    final torchTipPose = BlueprintPose(torchTipX, torchTipY, torchTipZ, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0,
      -1.0);

    final midY = round3((footprintYLen / 2.0).toMm());
    final children:Array<BlueprintChild> = [
      BlueprintChild("gantry_frame", "machinekit.gantry.frame", "1.0.0", [
        "footprintX" => Number(footprintX, Length.DIMENSION),
        "footprintY" => Number(footprintY, Length.DIMENSION),
        "bridgeZ" => Number(gantryBridgeZ, Length.DIMENSION),
        "profile" => Text(frameProfile)
      ], BlueprintPose.identity()),
      BlueprintChild("x_bridge", "machinekit.gantry.ball-screw-axis", "1.0.0", [
        "travel" => Number(spanX.toMm(), Length.DIMENSION),
        "lead" => Number(10.0, Length.DIMENSION),
        "screwDiameter" => Number(16.0, Length.DIMENSION)
      ], BlueprintPose.translate(torchTipX, midY, gantryBridgeZ)),
      BlueprintChild("y_carriage", "machinekit.gantry.ball-screw-axis", "1.0.0", [
        "travel" => Number(travelY.toMm(), Length.DIMENSION),
        "lead" => Number(10.0, Length.DIMENSION),
        "screwDiameter" => Number(16.0, Length.DIMENSION)
      ], BlueprintPose.translate(torchTipX, midY, 40.0)),
      BlueprintChild("z_torch_head", "machinekit.welding.ca-torch-head", "1.0.0", [
        "stroke" => Number(zStroke.toMm(), Length.DIMENSION),
        "ampRating" => Number(torchCurrent.toAmps(), Current.DIMENSION),
        "cooling" => Text(cooling)
      ], torchTipPose)
    ];

    if (params.wireFeed != "external") {
      children.push(BlueprintChild("wire_feeder", "machinekit.welding.wire-feeder", "1.0.0", [
        "mode" => Text(params.wireFeed),
        "wireDiameter" => Number(WIRE_DIAMETER.toMm(), Length.DIMENSION)
      ], BlueprintPose.translate(round3(endMargin.toMm()), midY, gantryBridgeZ)));
    }

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("base_mount", "machinekit.mount", BlueprintPose.identity(), [
        "footprintX" => Number(footprintX, Length.DIMENSION),
        "footprintY" => Number(footprintY, Length.DIMENSION),
        "frameProfile" => Text(frameProfile)
      ]),
      BlueprintPort.datum("torch_tip", "welding.tcp", torchTipPose, [
        "spanX" => Number(spanX.toMm(), Length.DIMENSION),
        "travelY" => Number(travelY.toMm(), Length.DIMENSION),
        "zStroke" => Number(zStroke.toMm(), Length.DIMENSION),
        "ampRating" => Number(torchCurrent.toAmps(), Current.DIMENSION)
      ]),
      BlueprintPort.datum("gas_in", "fluid.gas",
        BlueprintPose.translate(0.0, round3((footprintYLen * 0.25).toMm()), 900.0), [
          "service" => Text("fluid.gas"),
          "fitting" => Text("G1/4-BSP"),
          "nominalFlowLpm" => Number(18.0, "")
        ]),
      BlueprintPort.datum("power_in", "electrical.power",
        BlueprintPose.translate(0.0, midY, 900.0), [
          "service" => Text("electrical.power"),
          "ratedCurrent" => Number(torchCurrent.toAmps(), Current.DIMENSION),
          "connector" => Text("Dinse-50")
        ]),
      BlueprintPort.datum("wire_in", "welding.wire",
        BlueprintPose.translate(0.0, round3((footprintYLen * 0.75).toMm()), 900.0), [
          "service" => Text("welding.wire"),
          "wireFeed" => Text(params.wireFeed),
          "wireDiameter" => Number(WIRE_DIAMETER.toMm(), Length.DIMENSION)
        ])
    ];

    final sku = partNumber(params);
    final baseAnchorFace = BoltedFaceFacet.clamped("base_mount", BlueprintPose.translate(torchTipX, midY, 0.0),
      BoltedFaceFacet.rectangularHoles(spanX, travelY), Length.mm(11.0), Length.mm(16.0), {
        size: "M10",
        washer: true,
        portName: "base_mount"
      });
    final arcTorchFacet = WeldingFacet.arcTorch("torch_tip", "power_in", NOMINAL_STICKOUT, torchCurrent, cooling);

    final facets:Array<BlueprintFacet> = [
      BlueprintFacet("machinekit.purchasing", [
        "policy" => Text("make-assembly"),
        "category" => Text("machine"),
        "manufacturer" => Text("MachineKit Welding"),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "description"
          => Text('Gantry Welder (${Math.round(spanX.toMm())}x${Math.round(travelY.toMm())}x${Math.round(zStroke.toMm())}mm, ${Math.round(torchCurrent.toAmps())}A)'),
        "quantity" => Number(1.0, ""),
        "unit" => Text("ea")
      ]),
      BlueprintFacet("machinekit.welder-spec", [
        "spanX" => Number(spanX.toMm(), Length.DIMENSION),
        "travelY" => Number(travelY.toMm(), Length.DIMENSION),
        "zStroke" => Number(zStroke.toMm(), Length.DIMENSION),
        "footprintX" => Number(footprintX, Length.DIMENSION),
        "footprintY" => Number(footprintY, Length.DIMENSION),
        "gantryBridgeZ" => Number(gantryBridgeZ, Length.DIMENSION),
        "torchAmpRating" => Number(torchCurrent.toAmps(), Current.DIMENSION),
        "nominalArcPower" => Number(round3(arcPower.toWatts()), Power.DIMENSION),
        "wireFeed" => Text(params.wireFeed),
        "cooling" => Text(cooling),
        "frameProfile" => Text(frameProfile),
        "headType" => Text("CA")
      ]),
      baseAnchorFace.toFacet(),
      arcTorchFacet.toFacet()
    ];

    if (params.wireFeed != "external") {
      facets.push(WeldingFacet.wireFeed(WIRE_DIAMETER, MAX_WIRE_SPEED, 0.95, params.wireFeed).toFacet());
    }

    final findings:Array<ComponentDiagnostic> = [];
    final conduitWarn = longConduitFinding(spanX, params.wireFeed);
    if (conduitWarn != null) findings.push(conduitWarn);

    return Ok(Blueprint(ID, version, SubAssembly(children), ports, facets, findings));
  }

  /** Return pure-data subcomponent descriptors referenced by `GantryWelderBlueprint`'s `SubAssembly`. */
  public static function subcomponentDescriptors():Array<ComponentDescriptor> {
    final readFloat = (inputs:Map<String, Value>, key:String, fallback:Float) -> switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
    return [ComponentDescriptor({
      id: "machinekit.gantry.frame",
      label: "Gantry Frame",
      version: DEFAULT_VERSION,
      sourceKind: Code
    }, [], [],
      (inputs, _h) -> {
        final fx = readFloat(inputs, "footprintX", 1440.0);
        final fy = readFloat(inputs, "footprintY", 1240.0);
        Ok(Blueprint("machinekit.gantry.frame", DEFAULT_VERSION, Blueprint.featuresBody([
          BlueprintFeature("base", "box", [
            "x" => Number(fx, Length.DIMENSION),
            "y" => Number(fy, Length.DIMENSION),
            "z" => Number(40.0, Length.DIMENSION)
          ])
        ]), [
          BlueprintPort.datum("mount", "machinekit.mount", BlueprintPose.identity())
        ], [], []));
      }),
        ComponentDescriptor({
          id: "machinekit.gantry.ball-screw-axis",
          label: "Ball Screw Axis",
          version: DEFAULT_VERSION,
          sourceKind: Code
        }, [], [],
        (inputs, _h) -> {
      final travel = readFloat(inputs, "travel", 1000.0);
      final dia = readFloat(inputs, "screwDiameter", 16.0);
      Ok(Blueprint("machinekit.gantry.ball-screw-axis", DEFAULT_VERSION, Blueprint.featuresBody([
        BlueprintFeature("screw", "cylinder", [
          "diameter" => Number(dia, Length.DIMENSION),
          "length" => Number(travel, Length.DIMENSION)
        ])
      ]), [
        BlueprintPort.datum("drive_end", "machinekit.shaft", BlueprintPose.identity())
      ], [], []));
    }),
      ComponentDescriptor({
        id: "machinekit.welding.ca-torch-head",
        label: "CA Torch Head",
        version: DEFAULT_VERSION,
        sourceKind: Code
      }, [], [],
      (_inputs, _h) -> {
      Ok(Blueprint("machinekit.welding.ca-torch-head", DEFAULT_VERSION, Blueprint.featuresBody([
        BlueprintFeature("nozzle", "cylinder", [
          "diameter" => Number(20.0, Length.DIMENSION),
          "length" => Number(120.0, Length.DIMENSION)
        ])
      ]), [
        BlueprintPort.datum("tcp", "welding.tcp", BlueprintPose.translate(0.0, 0.0, 120.0))
      ], [], []));
    }),
      ComponentDescriptor({
        id: "machinekit.welding.wire-feeder",
        label: "Wire Feeder",
        version: DEFAULT_VERSION,
        sourceKind: Code
      }, [], [],
      (_inputs, _h) -> {
      Ok(Blueprint("machinekit.welding.wire-feeder", DEFAULT_VERSION, Blueprint.featuresBody([
        BlueprintFeature("housing", "box", [
          "x" => Number(160.0, Length.DIMENSION),
          "y" => Number(120.0, Length.DIMENSION),
          "z" => Number(140.0, Length.DIMENSION)
        ])
      ]), [
        BlueprintPort.datum("wire_out", "welding.wire", BlueprintPose.translate(0.0, 0.0, 70.0))
      ], [], []));
    })];
  }

  static function partNumber(params:GantryWelderParams):String {
    final feedCode = switch params.wireFeed {
      case "integrated": "INT";
      case "push-pull": "PP";
      default: "EXT";
    };
    return 'MK-GWL-${Math.round(params.spanX.toMm())}X${Math.round(params.travelY.toMm())}X${Math.round(params.zStroke.toMm())}-${Math.round(params.torchAmpRating.toAmps())}A-$feedCode';
  }

  static function longConduitFinding(spanX:Length, wireFeed:String):Null<ComponentDiagnostic> {
    if (spanX < HEAVY_SPAN_THRESHOLD || wireFeed != "external") return null;
    return ComponentDiagnostic("gantry-welder.wire-feed.long-conduit", "wireFeed",
      'External wire feed over ${spanX.toMm()} mm span risks conduit drag; consider "integrated" or "push-pull"',
      Warning);
  }

  static function readNumber(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function round3(value:Float):Float return value.roundTo(3);
}

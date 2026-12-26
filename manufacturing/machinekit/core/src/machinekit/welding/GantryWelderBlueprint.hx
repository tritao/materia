package machinekit.welding;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.json.Json;

/** Single-source parameter struct for the ADR-006 coded gantry welder blueprint. */
struct GantryWelderParams {
  @:Quantity("length", "mm") @:Range(600.0, 3000.0) @:Doc("Gantry X-axis bridge span")
  public final spanX:Float = 1200.0;
  @:Quantity("length", "mm") @:Range(400.0, 2500.0) @:Doc("Gantry Y-axis carriage travel")
  public final travelY:Float = 1000.0;
  @:Quantity("length", "mm") @:Range(200.0, 1200.0) @:Doc("Vertical Z-axis torch stroke")
  public final zStroke:Float = 600.0;
  @:Quantity("current", "A") @:Range(150.0, 500.0) @:Doc("MIG welding torch continuous current rating")
  public final torchAmpRating:Float = 350.0;
  @:Choice("integrated,external,push-pull") @:Doc("MIG wire feed configuration")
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

  static inline final FRAME_END_MARGIN_MM = 120.0;
  static inline final WORK_PLANE_Z_MM = 800.0;
  static inline final TORCH_CLEARANCE_Z_MM = 180.0;
  static inline final TORCH_FORWARD_REACH_MM = 120.0;
  static inline final HEAVY_SPAN_THRESHOLD_MM = 2000.0;
  static inline final WATER_COOLED_AMP_THRESHOLD = 350.0;

  public static function wireFeedChoices():Array<String> return ["integrated", "external", "push-pull"];

  /** Create a pure-data `ComponentDescriptor` for the coded gantry welder.
      `frameMarginDeltaMm` simulates a generator layout change for blueprint-hash drift tests. */
  public static function descriptor(?version:String, ?frameMarginDeltaMm:Float):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final delta = frameMarginDeltaMm ?? 0.0;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<GantryWelderParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid GantryWelderParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Assembly, inputs, [], (resolved, host) -> build(ver, delta,
      resolved, host), (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final spanX = readNumber(inputs, "spanX", 1200.0);
    final wireFeed = switch inputs.get("wireFeed") {
      case Text(s): s;
      default: "integrated";
    };

    final choices = wireFeedChoices();
    final controls:Map<String, FieldControl> = [
      "spanX" => new FieldControl(new ParameterHints([], 600.0, 3000.0, false), true, true,
        Number(1200.0, "length")),
      "travelY" => new FieldControl(new ParameterHints([], 400.0, 2500.0, false), true, true,
        Number(1000.0, "length")),
      "zStroke" => new FieldControl(new ParameterHints([], 200.0, 1200.0, false), true, true,
        Number(600.0, "length")),
      "torchAmpRating" => new FieldControl(new ParameterHints([], 150.0, 500.0, false), true, true,
        Number(350.0, "current")),
      "wireFeed" => new FieldControl(new ParameterHints(choices, null, null, false), true, true,
        Text("integrated"))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (!choices.contains(wireFeed)) {
      findings.push(new ComponentDiagnostic("gantry-welder.wire-feed.unknown", "wireFeed",
        'Unknown wireFeed configuration "$wireFeed"', Error));
    }
    final conduitWarn = longConduitFinding(spanX, wireFeed);
    if (conduitWarn != null) findings.push(conduitWarn);
    return new InterfaceState(controls, findings);
  }

  static function build(version:String, frameMarginDeltaMm:Float, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<GantryWelderParams>(json)
      .mapErr(e -> 'Invalid gantry welder parameters: $e');

    if (!wireFeedChoices().contains(params.wireFeed)) {
      return Err('Unknown wireFeed configuration "${params.wireFeed}"');
    }

    final endMargin = FRAME_END_MARGIN_MM + frameMarginDeltaMm;
    final footprintX = round3(params.spanX + 2.0 * endMargin);
    final footprintY = round3(params.travelY + 2.0 * endMargin);
    final frameProfile = params.spanX >= HEAVY_SPAN_THRESHOLD_MM ? "HFS8-8080" : "HFS5-4040";
    final gantryBridgeZ = round3(WORK_PLANE_Z_MM + params.zStroke + TORCH_CLEARANCE_Z_MM);
    final cooling = params.torchAmpRating > WATER_COOLED_AMP_THRESHOLD ? "water-cooled" : "air-cooled";

    // Nominal mid-travel torch TCP pose (responds directly to spanX, travelY, and zStroke).
    final torchTipX = round3(footprintX / 2.0);
    final torchTipY = round3(footprintY / 2.0 + TORCH_FORWARD_REACH_MM);
    final torchTipZ = round3(WORK_PLANE_Z_MM + params.zStroke / 2.0);
    final torchTipPose = new BlueprintPose(torchTipX, torchTipY, torchTipZ, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0,
      -1.0);

    final children:Array<BlueprintChild> = [
      new BlueprintChild("gantry_frame", "machinekit.gantry.frame", "1.0.0", [
        "footprintX" => Number(footprintX, "length"),
        "footprintY" => Number(footprintY, "length"),
        "bridgeZ" => Number(gantryBridgeZ, "length"),
        "profile" => Text(frameProfile)
      ], BlueprintPose.identity()),
      new BlueprintChild("x_bridge", "machinekit.gantry.ball-screw-axis", "1.0.0", [
        "travel" => Number(params.spanX, "length"),
        "lead" => Number(10.0, "length"),
        "screwDiameter" => Number(16.0, "length")
      ], BlueprintPose.translate(torchTipX, round3(footprintY / 2.0), gantryBridgeZ)),
      new BlueprintChild("y_carriage", "machinekit.gantry.ball-screw-axis", "1.0.0", [
        "travel" => Number(params.travelY, "length"),
        "lead" => Number(10.0, "length"),
        "screwDiameter" => Number(16.0, "length")
      ], BlueprintPose.translate(torchTipX, round3(footprintY / 2.0), 40.0)),
      new BlueprintChild("z_torch_head", "machinekit.welding.ca-torch-head", "1.0.0", [
        "stroke" => Number(params.zStroke, "length"),
        "ampRating" => Number(params.torchAmpRating, "current"),
        "cooling" => Text(cooling)
      ], torchTipPose)
    ];

    if (params.wireFeed != "external") {
      children.push(new BlueprintChild("wire_feeder", "machinekit.welding.wire-feeder", "1.0.0", [
        "mode" => Text(params.wireFeed),
        "wireDiameter" => Number(1.2, "length")
      ], BlueprintPose.translate(round3(endMargin), round3(footprintY / 2.0), gantryBridgeZ)));
    }

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("base_mount", "machinekit.mount", BlueprintPose.identity(), [
        "footprintX" => Number(footprintX, "length"),
        "footprintY" => Number(footprintY, "length"),
        "frameProfile" => Text(frameProfile)
      ]),
      BlueprintPort.datum("torch_tip", "welding.tcp", torchTipPose, [
        "spanX" => Number(params.spanX, "length"),
        "travelY" => Number(params.travelY, "length"),
        "zStroke" => Number(params.zStroke, "length"),
        "ampRating" => Number(params.torchAmpRating, "current")
      ]),
      BlueprintPort.datum("gas_in", "fluid.gas",
        BlueprintPose.translate(0.0, round3(footprintY * 0.25), 900.0), [
          "service" => Text("fluid.gas"),
          "fitting" => Text("G1/4-BSP"),
          "nominalFlowLpm" => Number(18.0, "")
        ]),
      BlueprintPort.datum("power_in", "electrical.power",
        BlueprintPose.translate(0.0, round3(footprintY * 0.5), 900.0), [
          "service" => Text("electrical.power"),
          "ratedCurrent" => Number(params.torchAmpRating, "current"),
          "connector" => Text("Dinse-50")
        ]),
      BlueprintPort.datum("wire_in", "welding.wire",
        BlueprintPose.translate(0.0, round3(footprintY * 0.75), 900.0), [
          "service" => Text("welding.wire"),
          "wireFeed" => Text(params.wireFeed),
          "wireDiameter" => Number(1.2, "length")
        ])
    ];

    final sku = partNumber(params);
    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("machinekit.purchasing", [
        "policy" => Text("make-assembly"),
        "category" => Text("machine"),
        "manufacturer" => Text("MachineKit Welding"),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "description"
          => Text('Gantry Welder (${Math.round(params.spanX)}x${Math.round(params.travelY)}x${Math.round(params.zStroke)}mm, ${Math.round(params.torchAmpRating)}A)'),
        "quantity" => Number(1.0, ""),
        "unit" => Text("ea")
      ]),
      new BlueprintFacet("machinekit.welder-spec", [
        "spanX" => Number(params.spanX, "length"),
        "travelY" => Number(params.travelY, "length"),
        "zStroke" => Number(params.zStroke, "length"),
        "footprintX" => Number(footprintX, "length"),
        "footprintY" => Number(footprintY, "length"),
        "gantryBridgeZ" => Number(gantryBridgeZ, "length"),
        "torchAmpRating" => Number(params.torchAmpRating, "current"),
        "wireFeed" => Text(params.wireFeed),
        "cooling" => Text(cooling),
        "frameProfile" => Text(frameProfile),
        "headType" => Text("CA")
      ])
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final conduitWarn = longConduitFinding(params.spanX, params.wireFeed);
    if (conduitWarn != null) findings.push(conduitWarn);

    return Ok(new Blueprint(ID, version, SubAssembly(children), ports, facets, findings));
  }

  static function partNumber(params:GantryWelderParams):String {
    final feedCode = switch params.wireFeed {
      case "integrated": "INT";
      case "push-pull": "PP";
      default: "EXT";
    };
    return 'MK-GWL-${Math.round(params.spanX)}X${Math.round(params.travelY)}X${Math.round(params.zStroke)}-${Math.round(params.torchAmpRating)}A-$feedCode';
  }

  static function longConduitFinding(spanX:Float, wireFeed:String):Null<ComponentDiagnostic> {
    if (spanX < HEAVY_SPAN_THRESHOLD_MM || wireFeed != "external") return null;
    return new ComponentDiagnostic("gantry-welder.wire-feed.long-conduit", "wireFeed",
      'External wire feed over ${spanX} mm span risks conduit drag; consider "integrated" or "push-pull"', Warning);
  }

  static function readNumber(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function round3(value:Float):Float return Math.round(value * 1000.0) / 1000.0;
}

package machinekit.component;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import machinekit.component.ServoBlueprint.ServoFrameCatalogRow;
import std.expression.Value;
import std.json.Json;

/** Single-source parameter struct for the ADR-006 coded XYZ stage SubAssembly blueprint. */
struct XyzStageBlueprintParams {
  @:Quantity("length", "mm") @:Range(100.0, 1000.0) @:Doc("X-axis usable stroke")
  public final travelX:Float = 200.0;
  @:Quantity("length", "mm") @:Range(100.0, 800.0) @:Doc("Y-axis usable stroke")
  public final travelY:Float = 150.0;
  @:Quantity("length", "mm") @:Range(50.0, 400.0) @:Doc("Z-axis usable stroke")
  public final travelZ:Float = 100.0;
  @:Catalog(true) @:Choice("40mm,60mm,80mm") @:Doc("Drive servo frame size series")
  public final servoSeries:String = "60mm";
  @:Doc("Include holding brake on the vertical Z-axis servo")
  public final brake:Bool = false;
}

/**
 * ADR-006 Order of Work #3: Coded Assembly as a pure-data `SubAssembly` Blueprint.
 *
 * Modeled on `XyzStage.hx` (`travelX`, `travelY`, `travelZ`, `servoSeries`, `brake`), with
 * ZERO CadKit or collisionkit imports. Emits a `BlueprintBody.SubAssembly` placing X, Y, Z
 * `ServoBlueprint` child occurrences at calculated poses, promoted named `BlueprintPort`s
 * (`base_mount`, `tool_head`, `power_in`), and typed envelope/BOM facets so the entire
 * generated stage can be placed as ONE occurrence inside a fixed-grammar `.assembly.hxon`
 * with zero overlay reconciliation.
 */
class XyzStageBlueprint {
  public static inline final ID = "machinekit.gantry.xyz-stage";
  public static inline final LABEL = "XYZ Stage";
  public static inline final DEFAULT_VERSION = "1.0.0";
  static inline final FRAME_PROFILE_MM = 40.0;
  static inline final MEDIUM_TRAVEL_THRESHOLD_MM = 300.0;
  static inline final HEAVY_TRAVEL_THRESHOLD_MM = 600.0;
  static inline final Z_BRAKE_RECOMMENDED_TRAVEL_MM = 200.0;

  /** Allowed servo frame series for the given axis travels. */
  public static function allowedSeries(travelX:Float, travelY:Float, travelZ:Float):Array<String> {
    final maxTravel = Math.max(travelX, Math.max(travelY, travelZ));
    if (maxTravel > HEAVY_TRAVEL_THRESHOLD_MM) return ["80mm"];
    if (maxTravel > MEDIUM_TRAVEL_THRESHOLD_MM) return ["60mm", "80mm"];
    return ServoBlueprint.seriesChoices();
  }

  /** Recommended default servo series for the given axis travels. */
  public static function recommendedSeries(travelX:Float, travelY:Float, travelZ:Float):String {
    final maxTravel = Math.max(travelX, Math.max(travelY, travelZ));
    if (maxTravel > HEAVY_TRAVEL_THRESHOLD_MM) return "80mm";
    return "60mm";
  }

  /** Create a pure-data `ComponentDescriptor` for the coded XYZ stage.
      `frameMarginDeltaMm` simulates a generator layout change for blueprint-hash drift tests. */
  public static function descriptor(?version:String, ?frameMarginDeltaMm:Float):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final delta = frameMarginDeltaMm ?? 0.0;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<XyzStageBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid XyzStageBlueprintParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Assembly, inputs, [], (resolved, host) -> build(ver, delta,
      resolved, host), (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final travelX = readNumber(inputs, "travelX", 200.0);
    final travelY = readNumber(inputs, "travelY", 150.0);
    final travelZ = readNumber(inputs, "travelZ", 100.0);
    final series = switch inputs.get("servoSeries") {
      case Text(s): s;
      default: "60mm";
    };
    final brake = switch inputs.get("brake") {
      case Boolean(b): b;
      default: false;
    };

    final choices = allowedSeries(travelX, travelY, travelZ);
    final defaultSeries = recommendedSeries(travelX, travelY, travelZ);

    final controls:Map<String, FieldControl> = [
      "travelX" => new FieldControl(new ParameterHints([], 100.0, 1000.0, false), true, true,
        Number(200.0, "length")),
      "travelY" => new FieldControl(new ParameterHints([], 100.0, 800.0, false), true, true,
        Number(150.0, "length")),
      "travelZ" => new FieldControl(new ParameterHints([], 50.0, 400.0, false), true, true,
        Number(100.0, "length")),
      "servoSeries" => new FieldControl(new ParameterHints(choices, null, null, true), true, true,
        Text(defaultSeries)),
      "brake" => new FieldControl(new ParameterHints(), true, true, Boolean(false))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (ServoBlueprint.frame(series) == null) {
      findings.push(new ComponentDiagnostic("xyz-stage.servo-series.unknown", "servoSeries",
        'Unknown servo frame series "$series"', Error));
    }
    final brakeWarn = zBrakeFinding(travelZ, brake);
    if (brakeWarn != null) findings.push(brakeWarn);
    return new InterfaceState(controls, findings);
  }

  static function build(version:String, frameMarginDeltaMm:Float, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<XyzStageBlueprintParams>(json).mapErr(e -> 'Invalid XYZ stage parameters: $e');

    final row = ServoBlueprint.frame(params.servoSeries);
    if (row == null) return Err('Unknown servo frame series "${params.servoSeries}"');

    final carriageAllowance = Math.max(80.0, row.face + 20.0);
    final endMargin = FRAME_PROFILE_MM + carriageAllowance / 2.0 + frameMarginDeltaMm;
    final footprintX = round3(params.travelX + 2.0 * endMargin);
    final footprintY = round3(params.travelY + 2.0 * endMargin);
    final gantryClearanceZ = round3(FRAME_PROFILE_MM + params.travelZ + 60.0);
    final overallHeight = round3(gantryClearanceZ + params.travelZ + row.face + 40.0);

    // Nominal center-of-travel pose of the Z tool head (depends directly on travelX, travelY, travelZ).
    final headX = round3(footprintX / 2.0);
    final headY = round3(footprintY / 2.0);
    final headZ = round3(FRAME_PROFILE_MM + params.travelZ);

    final xyInputs = servoInputs(row, false);
    final zInputs = servoInputs(row, params.brake);

    // Verify child drive specs against ServoBlueprint to keep BOM SKUs and ratings consistent.
    final servoDesc = ServoBlueprint.descriptor();
    final xyBlueprint = try servoDesc.build(xyInputs);
    final zBlueprint = try servoDesc.build(zInputs);
    final xySku = facetText(xyBlueprint, "machinekit.purchasing", "sku") ?? "";
    final zSku = facetText(zBlueprint, "machinekit.purchasing", "sku") ?? "";

    // X-axis servo: mounted on the +X gantry bridge end, shaft pointing along -X into X lead screw.
    final xDrivePose = new BlueprintPose(footprintX, headY, gantryClearanceZ, 0.0, 0.0, 1.0, 0.0, 1.0, 0.0, -1.0, 0.0,
      0.0);
    // Y-axis servo: mounted on the +Y base rail end, shaft pointing along -Y into Y lead screw.
    final yDrivePose = new BlueprintPose(headX, footprintY, round3(FRAME_PROFILE_MM / 2.0), 1.0, 0.0, 0.0, 0.0, 0.0,
      1.0, 0.0, -1.0, 0.0);
    // Z-axis servo: mounted atop the Z column, shaft pointing along -Z into Z lead screw.
    final zDrivePose = new BlueprintPose(headX, headY, overallHeight, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0);

    final children:Array<BlueprintChild> = [
      new BlueprintChild("x_drive", ServoBlueprint.ID, ServoBlueprint.DEFAULT_VERSION, xyInputs, xDrivePose),
      new BlueprintChild("y_drive", ServoBlueprint.ID, ServoBlueprint.DEFAULT_VERSION, xyInputs, yDrivePose),
      new BlueprintChild("z_drive", ServoBlueprint.ID, ServoBlueprint.DEFAULT_VERSION, zInputs, zDrivePose)
    ];

    // Tool head mounting flange faces downward (-Z) at the calculated Z-head pose.
    final toolHeadPose = new BlueprintPose(headX, headY, headZ, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0);
    final totalPower = round3(row.defaultPower * 3.0);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("base_mount", "machinekit.mount", BlueprintPose.identity(), [
        "footprintX" => Number(footprintX, "length"),
        "footprintY" => Number(footprintY, "length"),
        "frameProfile" => Number(FRAME_PROFILE_MM, "length")
      ]),
      BlueprintPort.datum("tool_head", "machinekit.tool-mount", toolHeadPose, [
        "travelX" => Number(params.travelX, "length"),
        "travelY" => Number(params.travelY, "length"),
        "travelZ" => Number(params.travelZ, "length"),
        "flangeDiameter" => Number(row.face, "length")
      ]),
      BlueprintPort.datum("power_in", "machinekit.electrical.power",
        BlueprintPose.translate(0.0, footprintY, round3(FRAME_PROFILE_MM / 2.0)), [
          "voltage" => Number(230.0, "voltage"),
          "totalPower" => Number(totalPower, "power"),
          "driveCount" => Number(3.0, "")
        ])
    ];

    final workVolumeLiters = round3((params.travelX * params.travelY * params.travelZ) / 1000000.0);
    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("machinekit.stage-envelope", [
        "travelX" => Number(params.travelX, "length"),
        "travelY" => Number(params.travelY, "length"),
        "travelZ" => Number(params.travelZ, "length"),
        "footprintX" => Number(footprintX, "length"),
        "footprintY" => Number(footprintY, "length"),
        "overallHeight" => Number(overallHeight, "length"),
        "workVolumeLiters" => Number(workVolumeLiters, ""),
        "servoSeries" => Text(row.series)
      ]),
      new BlueprintFacet("machinekit.bom-summary", [
        "axisCount" => Number(3.0, ""),
        "driveCount" => Number(3.0, ""),
        "servoComponentId" => Text(ServoBlueprint.ID),
        "servoSeries" => Text(row.series),
        "xyDriveSku" => Text(xySku),
        "zDriveSku" => Text(zSku),
        "totalRatedPower" => Number(totalPower, "power"),
        "zBrake" => Boolean(params.brake),
        "frameProfile" => Text("HFS5-4040")
      ])
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final brakeWarn = zBrakeFinding(params.travelZ, params.brake);
    if (brakeWarn != null) findings.push(brakeWarn);

    return Ok(new Blueprint(ID, version, SubAssembly(children), ports, facets, findings));
  }

  static function servoInputs(row:ServoFrameCatalogRow, brake:Bool):Map<String, Value> {
    return [
      "series" => Text(row.series),
      "power" => Number(row.defaultPower, "power"),
      "shaft" => Number(row.nominalShaft, "length"),
      "sealing" => Text("IP65"),
      "brake" => Boolean(brake)
    ];
  }

  static function facetText(bp:Blueprint, facetKind:String, fieldName:String):Null<String> {
    final facet = bp.facet(facetKind);
    if (facet == null) return null;
    return switch facet.fields.get(fieldName) {
      case Text(s): s;
      default: null;
    };
  }

  static function zBrakeFinding(travelZ:Float, brake:Bool):Null<ComponentDiagnostic> {
    if (brake || travelZ < Z_BRAKE_RECOMMENDED_TRAVEL_MM) return null;
    return new ComponentDiagnostic("xyz-stage.z-brake.recommended", "brake",
      'Holding brake recommended when travelZ (${travelZ} mm) >= ${Z_BRAKE_RECOMMENDED_TRAVEL_MM} mm', Warning);
  }

  static function readNumber(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function round3(value:Float):Float return Math.round(value * 1000.0) / 1000.0;
}

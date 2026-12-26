package machinekit.component;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import machinekit.component.ServoBlueprint.ServoFrameCatalogRow;
import machinekit.facets.BoltedFaceFacet;
import machinekit.facets.BoltedFaceFacet.BoltHole2D;
import machinekit.facets.PinnedFaceFacet;
import std.expression.Value;
import std.json.Json;
import std.units.Area;
import std.units.Current;
import std.units.Length;
import std.units.Power;
import std.units.Voltage;
import std.units.Volume;

/** Single-source parameter struct for the ADR-006 coded XYZ stage SubAssembly blueprint. */
struct XyzStageBlueprintParams {
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 100.0, max: 1000.0) @:Doc(text: "X-axis usable stroke")
  public final travelX:Float = 200.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 100.0, max: 800.0) @:Doc(text: "Y-axis usable stroke")
  public final travelY:Float = 150.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 50.0, max: 400.0) @:Doc(text: "Z-axis usable stroke")
  public final travelZ:Float = 100.0;
  @:Catalog(enabled: true) @:Choice(values: "40mm,60mm,80mm") @:Doc(text: "Drive servo frame size series")
  public final servoSeries:String = "60mm";
  @:Doc(text: "Include holding brake on the vertical Z-axis servo")
  public final brake:Bool = false;
}

/**
 * ADR-006 Order of Work #3: Coded Assembly as a pure-data `SubAssembly` Blueprint.
 *
 * Modeled on `XyzStage.hx` (`travelX`, `travelY`, `travelZ`, `servoSeries`, `brake`), with
 * ZERO CadKit or collisionkit imports. Emits a `BlueprintBody.SubAssembly` placing X, Y, Z
 * `ServoBlueprint` child occurrences at calculated poses, promoted named `BlueprintPort`s
 * (`base_mount`, `tool_head`, `power_in`), and typed envelope/BOM/mounting facets so the entire
 * generated stage can be placed as ONE occurrence inside a fixed-grammar `.assembly.hxon`
 * with zero overlay reconciliation.
 */
class XyzStageBlueprint {
  public static inline final ID = "machinekit.gantry.xyz-stage";
  public static inline final LABEL = "XYZ Stage";
  public static inline final DEFAULT_VERSION = "1.0.0";

  static final FRAME_PROFILE:Length = Length.mm(40.0);
  static final MEDIUM_TRAVEL_THRESHOLD:Length = Length.mm(300.0);
  static final HEAVY_TRAVEL_THRESHOLD:Length = Length.mm(600.0);
  static final Z_BRAKE_RECOMMENDED_TRAVEL:Length = Length.mm(200.0);
  static final SUPPLY_VOLTAGE:Voltage = Voltage.volts(230.0);

  /** Allowed servo frame series for the given typed axis travels. */
  public static function allowedSeriesFor(travelX:Length, travelY:Length, travelZ:Length):Array<String> {
    final maxTravel = travelX.max(travelY.max(travelZ));
    if (maxTravel > HEAVY_TRAVEL_THRESHOLD) return ["80mm"];
    if (maxTravel > MEDIUM_TRAVEL_THRESHOLD) return ["60mm", "80mm"];
    return ServoBlueprint.seriesChoices();
  }

  /** Allowed servo frame series for the given axis travels (mm). */
  public static function allowedSeries(travelX:Float, travelY:Float, travelZ:Float):Array<String>
    return allowedSeriesFor(Length.mm(travelX), Length.mm(travelY), Length.mm(travelZ));

  /** Recommended default servo series for the given typed axis travels. */
  public static function recommendedSeriesFor(travelX:Length, travelY:Length, travelZ:Length):String {
    final maxTravel = travelX.max(travelY.max(travelZ));
    if (maxTravel > HEAVY_TRAVEL_THRESHOLD) return "80mm";
    return "60mm";
  }

  /** Recommended default servo series for the given axis travels (mm). */
  public static function recommendedSeries(travelX:Float, travelY:Float, travelZ:Float):String
    return recommendedSeriesFor(Length.mm(travelX), Length.mm(travelY), Length.mm(travelZ));

  /** Usable work envelope volume `travelX * travelY * travelZ`. */
  public static function workVolume(travelX:Length, travelY:Length, travelZ:Length):Volume
    return (travelX * travelY) * travelZ;

  /** Overall stage footprint `(x, y, area)` for the given travels and servo frame. */
  public static function footprint(travelX:Length, travelY:Length, row:ServoFrameCatalogRow,
      ?marginDelta:Length):{
        x:Length,
        y:Length,
        area:Area
      } {
    final carriageAllowance = Length.mm(80.0).max(row.face + Length.mm(20.0));
    final endMargin = FRAME_PROFILE + carriageAllowance / 2.0 + (marginDelta ?? Length.zero());
    final fx = travelX + endMargin * 2.0;
    final fy = travelY + endMargin * 2.0;
    return {x: fx, y: fy, area: fx * fy};
  }

  /** Combined continuous rated shaft power of all three axis drives. */
  public static function totalRatedPower(row:ServoFrameCatalogRow):Power return row.defaultPower * 3;

  /** Combined nominal supply current `totalRatedPower / 230 V`. */
  public static function totalSupplyCurrent(row:ServoFrameCatalogRow):Current
    return totalRatedPower(row) / SUPPLY_VOLTAGE;

  /** Create a pure-data `ComponentDescriptor` for the coded XYZ stage.
      `frameMarginDeltaMm` simulates a generator layout change for blueprint-hash drift tests. */
  public static function descriptor(?version:String, ?frameMarginDeltaMm:Float):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final delta = Length.mm(frameMarginDeltaMm ?? 0.0);
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<XyzStageBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid XyzStageBlueprintParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Assembly, inputs, [], (resolved, host) -> build(ver, delta,
      resolved, host), (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final travelX = Length.mm(readNumber(inputs, "travelX", 200.0));
    final travelY = Length.mm(readNumber(inputs, "travelY", 150.0));
    final travelZ = Length.mm(readNumber(inputs, "travelZ", 100.0));
    final series = switch inputs.get("servoSeries") {
      case Text(s): s;
      default: "60mm";
    };
    final brake = switch inputs.get("brake") {
      case Boolean(b): b;
      default: false;
    };

    final choices = allowedSeriesFor(travelX, travelY, travelZ);
    final defaultSeries = recommendedSeriesFor(travelX, travelY, travelZ);

    final controls:Map<String, FieldControl> = [
      "travelX" => new FieldControl(new ParameterHints([], 100.0, 1000.0, false), true, true,
        Number(200.0, Length.DIMENSION)),
      "travelY" => new FieldControl(new ParameterHints([], 100.0, 800.0, false), true, true,
        Number(150.0, Length.DIMENSION)),
      "travelZ" => new FieldControl(new ParameterHints([], 50.0, 400.0, false), true, true,
        Number(100.0, Length.DIMENSION)),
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

  static function build(version:String, frameMarginDelta:Length, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<XyzStageBlueprintParams>(json).mapErr(e -> 'Invalid XYZ stage parameters: $e');

    final row = ServoBlueprint.frame(params.servoSeries);
    if (row == null) return Err('Unknown servo frame series "${params.servoSeries}"');

    final travelX = Length.mm(params.travelX);
    final travelY = Length.mm(params.travelY);
    final travelZ = Length.mm(params.travelZ);

    final fp = footprint(travelX, travelY, row, frameMarginDelta);
    final footprintX = round3(fp.x.toMm());
    final footprintY = round3(fp.y.toMm());
    final gantryClearanceZ = round3((FRAME_PROFILE + travelZ + Length.mm(60.0)).toMm());
    final overallHeight = round3((Length.mm(gantryClearanceZ) + travelZ + row.face + Length.mm(40.0)).toMm());

    // Nominal center-of-travel pose of the Z tool head (depends directly on travelX, travelY, travelZ).
    final headX = round3((fp.x / 2.0).toMm());
    final headY = round3((fp.y / 2.0).toMm());
    final headZ = round3((FRAME_PROFILE + travelZ).toMm());
    final frameMidZ = round3((FRAME_PROFILE / 2.0).toMm());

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
    final yDrivePose = new BlueprintPose(headX, footprintY, frameMidZ, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0);
    // Z-axis servo: mounted atop the Z column, shaft pointing along -Z into Z lead screw.
    final zDrivePose = new BlueprintPose(headX, headY, overallHeight, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0);

    final children:Array<BlueprintChild> = [
      new BlueprintChild("x_drive", ServoBlueprint.ID, ServoBlueprint.DEFAULT_VERSION, xyInputs, xDrivePose),
      new BlueprintChild("y_drive", ServoBlueprint.ID, ServoBlueprint.DEFAULT_VERSION, xyInputs, yDrivePose),
      new BlueprintChild("z_drive", ServoBlueprint.ID, ServoBlueprint.DEFAULT_VERSION, zInputs, zDrivePose)
    ];

    // Tool head mounting flange faces downward (-Z) at the calculated Z-head pose.
    final toolHeadPose = new BlueprintPose(headX, headY, headZ, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0);
    final totalPower = totalRatedPower(row);
    final supplyCurrent = totalSupplyCurrent(row);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("base_mount", "machinekit.mount", BlueprintPose.identity(), [
        "footprintX" => Number(footprintX, Length.DIMENSION),
        "footprintY" => Number(footprintY, Length.DIMENSION),
        "frameProfile" => Number(FRAME_PROFILE.toMm(), Length.DIMENSION)
      ]),
      BlueprintPort.datum("tool_head", "machinekit.tool-mount", toolHeadPose, [
        "travelX" => Number(travelX.toMm(), Length.DIMENSION),
        "travelY" => Number(travelY.toMm(), Length.DIMENSION),
        "travelZ" => Number(travelZ.toMm(), Length.DIMENSION),
        "flangeDiameter" => Number(row.face.toMm(), Length.DIMENSION)
      ]),
      BlueprintPort.datum("power_in", "machinekit.electrical.power",
        BlueprintPose.translate(0.0, footprintY, frameMidZ), [
          "voltage" => Number(SUPPLY_VOLTAGE.toVolts(), Voltage.DIMENSION),
          "totalPower" => Number(round3(totalPower.toWatts()), Power.DIMENSION),
          "ratedCurrent" => Number(round3(supplyCurrent.toAmps()), Current.DIMENSION),
          "driveCount" => Number(3.0, "")
        ])
    ];

    final workVolumeLiters = round3(workVolume(travelX, travelY, travelZ).toLitres());
    final baseBoltSpanX = fp.x - FRAME_PROFILE;
    final baseBoltSpanY = fp.y - FRAME_PROFILE;
    final baseBoltedFace = BoltedFaceFacet.clamped("base_mount", BlueprintPose.translate(headX, headY, 0.0),
      BoltedFaceFacet.rectangularHoles(baseBoltSpanX, baseBoltSpanY), Length.mm(6.6), Length.mm(12.0), "M6", null,
      true, true, null, "base_mount");

    final headBoltPitch = row.face * 0.65;
    final toolHeadBoltedFace = BoltedFaceFacet.tapped("tool_head", toolHeadPose,
      BoltedFaceFacet.rectangularHoles(headBoltPitch, headBoltPitch), "M5", Length.mm(10.0), Length.mm(14.0), false,
      Aluminium, false, "tool_head");
    final toolHeadPinOffset = headBoltPitch / 2.0;
    final toolHeadPinnedFace = new PinnedFaceFacet("tool_head_pins", toolHeadPose, [
      new BoltHole2D(-toolHeadPinOffset, Length.zero()),
      new BoltHole2D(toolHeadPinOffset, Length.zero())
    ], Length.mm(5.0), Length.mm(8.0), false, true, "H7", "tool_head");

    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("machinekit.stage-envelope", [
        "travelX" => Number(travelX.toMm(), Length.DIMENSION),
        "travelY" => Number(travelY.toMm(), Length.DIMENSION),
        "travelZ" => Number(travelZ.toMm(), Length.DIMENSION),
        "footprintX" => Number(footprintX, Length.DIMENSION),
        "footprintY" => Number(footprintY, Length.DIMENSION),
        "overallHeight" => Number(overallHeight, Length.DIMENSION),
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
        "totalRatedPower" => Number(round3(totalPower.toWatts()), Power.DIMENSION),
        "zBrake" => Boolean(params.brake),
        "frameProfile" => Text("HFS5-4040")
      ]),
      baseBoltedFace.toFacet(),
      toolHeadBoltedFace.toFacet(),
      toolHeadPinnedFace.toFacet()
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final brakeWarn = zBrakeFinding(travelZ, params.brake);
    if (brakeWarn != null) findings.push(brakeWarn);

    return Ok(new Blueprint(ID, version, SubAssembly(children), ports, facets, findings));
  }

  static function servoInputs(row:ServoFrameCatalogRow, brake:Bool):Map<String, Value> {
    return [
      "series" => Text(row.series),
      "power" => Number(row.defaultPower.toWatts(), Power.DIMENSION),
      "shaft" => Number(row.nominalShaft.toMm(), Length.DIMENSION),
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

  static function zBrakeFinding(travelZ:Length, brake:Bool):Null<ComponentDiagnostic> {
    if (brake || travelZ < Z_BRAKE_RECOMMENDED_TRAVEL) return null;
    return new ComponentDiagnostic("xyz-stage.z-brake.recommended", "brake",
      'Holding brake recommended when travelZ (${travelZ.toMm()} mm) >= ${Z_BRAKE_RECOMMENDED_TRAVEL.toMm()} mm',
      Warning);
  }

  static function readNumber(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function round3(value:Float):Float return Math.round(value * 1000.0) / 1000.0;
}

package machinekit.component;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import machinekit.facets.BoltedFaceFacet;
import machinekit.facets.MotorDriveFacet;
import std.expression.Value;
import std.json.Json;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Speed;
import std.units.Torque;
import std.units.Voltage;

/** Single-source parameter struct for the reusable linear actuator stage blueprint. */
struct LinearStageParams {
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 50.0,
    max: 2000.0) @:Doc(text: "Usable linear carriage stroke")
  public final travel:Float = 500.0;
  @:Choice(values: "ballscrew,belt") @:Doc(text: "Linear actuation drive mechanism")
  public final drive:String = "ballscrew";
  @:Catalog(enabled: true) @:Choice(values: "nema17,nema23,60mm,80mm") @:Doc(text: "Drive motor frame size series")
  public final series:String = "nema23";
  @:Quantity(dimension: "mass", unit: "kg") @:Range(min: 0.5,
    max: 100.0) @:Doc(text: "Nominal moving payload mass")
  public final payloadKg:Float = 8.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 0.0,
    max: 2000.0) @:Doc(text: "Current carriage position along travel axis (0..travel)")
  public final position:Float = 0.0;
}

/** Catalog row for a linear stage motor / rail frame family. */
struct LinearStageSeriesRow {
  public final series:String;
  public final motorFace:Length;
  public final motorLength:Length;
  public final railWidth:Length;
  public final railHeight:Length;
  public final carriageLength:Length;
  public final carriageHeight:Length;
  public final endBlockLength:Length;
  public final screwDiameter:Length;
  public final ballscrewLead:Length;
  public final beltPitchPerRev:Length;
  public final ratedPower:Power;
  public final ratedSpeed:AngularVelocity;
  public final maxSpeed:AngularVelocity;
  public final busVoltage:Voltage;
  public final maxPayload:Mass;
  public final baseMass:Mass;
  public final massPerMeter:Mass;
  public final boltSize:String;
  public final holeClearance:Length;
}

/**
 * Reusable pure-data single-axis linear stage (`machinekit:linear-stage`).
 *
 * Emits non-overlapping `FeatureGraph` solid geometry (base rail extrusion, left/right end blocks,
 * moving carriage positioned dynamically at `position`, motor housing, and exposed ballscrew or belt
 * spans on either side of the carriage), moving `carriage` `DatumFrame` port, `MotorDriveFacet`,
 * and `BoltedFaceFacet`s on both `base_mount` and `carriage`.
 */
class LinearStageBlueprint {
  public static inline final ID = "machinekit:linear-stage";
  public static inline final LABEL = "Linear Stage";
  public static inline final DEFAULT_VERSION = "1";

  static final BALLSCREW_WHIP_THRESHOLD:Length = Length.mm(1200.0);

  static final SERIES:Array<LinearStageSeriesRow> = [
    new LinearStageSeriesRow("nema17", Length.mm(42.0), Length.mm(48.0), Length.mm(50.0), Length.mm(26.0),
      Length.mm(70.0), Length.mm(18.0), Length.mm(32.0), Length.mm(12.0), Length.mm(5.0), Length.mm(40.0),
      Power.watts(60.0), AngularVelocity.rpm(1000.0), AngularVelocity.rpm(2500.0), Voltage.volts(24.0),
      Mass.kg(5.0), Mass.kg(1.8), Mass.kg(3.2), "M4", Length.mm(4.5)),
    new LinearStageSeriesRow("nema23", Length.mm(57.0), Length.mm(76.0), Length.mm(65.0), Length.mm(34.0),
      Length.mm(90.0), Length.mm(24.0), Length.mm(40.0), Length.mm(16.0), Length.mm(10.0), Length.mm(60.0),
      Power.watts(180.0), AngularVelocity.rpm(1500.0), AngularVelocity.rpm(3000.0), Voltage.volts(48.0),
      Mass.kg(20.0), Mass.kg(3.4), Mass.kg(4.8), "M5", Length.mm(5.5)),
    new LinearStageSeriesRow("60mm", Length.mm(60.0), Length.mm(88.0), Length.mm(80.0), Length.mm(38.0),
      Length.mm(110.0), Length.mm(24.0), Length.mm(46.0), Length.mm(16.0), Length.mm(10.0), Length.mm(75.0),
      Power.watts(400.0), AngularVelocity.rpm(3000.0), AngularVelocity.rpm(5000.0), Voltage.volts(230.0),
      Mass.kg(45.0), Mass.kg(5.2), Mass.kg(6.5), "M6", Length.mm(6.6)),
    new LinearStageSeriesRow("80mm", Length.mm(80.0), Length.mm(105.0), Length.mm(100.0), Length.mm(48.0),
      Length.mm(130.0), Length.mm(34.0), Length.mm(54.0), Length.mm(20.0), Length.mm(20.0), Length.mm(90.0),
      Power.watts(1000.0), AngularVelocity.rpm(3000.0), AngularVelocity.rpm(5000.0), Voltage.volts(230.0),
      Mass.kg(100.0), Mass.kg(8.5), Mass.kg(9.2), "M8", Length.mm(9.0))
  ];

  public static function seriesRow(series:String):Null<LinearStageSeriesRow> {
    for (row in SERIES) if (row.series == series) return row;
    return null;
  }

  public static function seriesChoices():Array<String> return [for (row in SERIES) row.series];

  public static function driveChoices():Array<String> return ["ballscrew", "belt"];

  /** Continuous rated motor torque `ratedPower / ratedSpeed`. */
  public static function ratedTorque(row:LinearStageSeriesRow):Torque return row.ratedPower / row.ratedSpeed;

  /** Peak motor torque (2.5x continuous). */
  public static function peakTorque(row:LinearStageSeriesRow):Torque return ratedTorque(row) * 2.5;

  /** Nominal motor line current `ratedPower / busVoltage`. */
  public static function ratedCurrent(row:LinearStageSeriesRow):Current return row.ratedPower / row.busVoltage;

  /** Maximum linear carriage speed derived from rated speed and drive lead/pitch. */
  public static function maxLinearSpeed(row:LinearStageSeriesRow, drive:String):Speed {
    final leadPerRev = drive == "belt" ? row.beltPitchPerRev : row.ballscrewLead;
    final revsPerSecond = row.ratedSpeed.toRpm() / 60.0;
    return Speed.mps((leadPerRev.toMm() * revsPerSecond) / 1000.0);
  }

  /** Overall stage base length excluding the protruding motor housing. */
  public static function baseLength(travel:Length, row:LinearStageSeriesRow):Length
    return travel + row.carriageLength + row.endBlockLength * 2.0;

  /** Estimated stage mass in `std.units.Mass`. */
  public static function estimatedMass(travel:Length, row:LinearStageSeriesRow):Mass {
    final totalLen = baseLength(travel, row);
    return row.baseMass + row.massPerMeter * (totalLen / Length.mm(1000.0));
  }

  /** Create a pure-data `ComponentDescriptor` for the linear stage. */
  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<LinearStageParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid LinearStageParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Code, inputs, [], (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final travel = Math.max(50.0, Math.min(2000.0, readNumber(inputs, "travel", 500.0)));
    final drive = switch inputs.get("drive") {
      case Text(s): s;
      default: "ballscrew";
    };
    final series = switch inputs.get("series") {
      case Text(s): s;
      default: "nema23";
    };
    final payloadKg = readNumber(inputs, "payloadKg", 8.0);
    final row = seriesRow(series);

    final controls:Map<String, FieldControl> = [
      "travel" => new FieldControl(new ParameterHints([], 50.0, 2000.0, false), true, true,
        Number(500.0, Length.DIMENSION)),
      "drive" => new FieldControl(new ParameterHints(driveChoices(), null, null, false), true, true,
        Text("ballscrew")),
      "series" => new FieldControl(new ParameterHints(seriesChoices(), null, null, true), true, true,
        Text("nema23")),
      "payloadKg" => new FieldControl(new ParameterHints([], 0.5, 100.0, false), true, true,
        Number(8.0, Mass.DIMENSION)),
      "position" => new FieldControl(new ParameterHints([], 0.0, travel, false), true, true,
        Number(0.0, Length.DIMENSION))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (!driveChoices().contains(drive)) {
      findings.push(new ComponentDiagnostic("linear-stage.drive.unknown", "drive",
        'Unknown linear stage drive "$drive"', Error));
    }
    if (row == null) {
      findings.push(new ComponentDiagnostic("linear-stage.series.unknown", "series",
        'Unknown linear stage motor series "$series"', Error));
    } else {
      final payloadWarn = payloadFinding(Mass.kg(payloadKg), row);
      if (payloadWarn != null) findings.push(payloadWarn);
      final whipWarn = ballscrewWhipFinding(Length.mm(travel), drive);
      if (whipWarn != null) findings.push(whipWarn);
    }
    return new InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<LinearStageParams>(json)
      .mapErr(e -> 'Invalid linear stage parameters: $e');

    if (!driveChoices().contains(params.drive)) {
      return Err('Unknown linear stage drive "${params.drive}"');
    }
    final row = seriesRow(params.series);
    if (row == null) return Err('Unknown linear stage motor series "${params.series}"');
    if (params.position < 0.0 || params.position > params.travel) {
      return Err('Linear stage position (${params.position} mm) is outside [0, ${params.travel}] mm');
    }

    final travel = Length.mm(params.travel);
    final payload = Mass.kg(params.payloadKg);
    final railW = row.railWidth.toMm();
    final railH = row.railHeight.toMm();
    final carLen = row.carriageLength.toMm();
    final carH = row.carriageHeight.toMm();
    final endLen = row.endBlockLength.toMm();
    final motorFace = row.motorFace.toMm();
    final motorLen = row.motorLength.toMm();

    final innerSpan = params.travel + carLen;
    final totalBaseLen = innerSpan + 2.0 * endLen;
    final topHeight = railH + carH;
    final endCenterX = round3(innerSpan * 0.5 + endLen * 0.5);
    final motorOz = round3(Math.max(0.0, (topHeight - motorFace) * 0.5));
    final motorCenterX = round3(totalBaseLen * 0.5 + motorLen * 0.5);
    final carriageCenterX = round3(-params.travel * 0.5 + params.position);

    final features:Array<BlueprintFeature> = [
      // Base extrusion rail: X in [-innerSpan/2, +innerSpan/2], Z in [0, railH].
      box("base_rail", innerSpan, railW, railH, 0.0, 0.0, 0.0),
      // Left and right end blocks: Z in [0, railH + carH], flush against base_rail ends.
      box("left_end_block", endLen, railW, topHeight, -endCenterX, 0.0, 0.0),
      box("right_end_block", endLen, railW, topHeight, endCenterX, 0.0, 0.0),
      // Moving carriage: rests cleanly on base_rail at Z in [railH, railH + carH].
      box("carriage", carLen, railW, carH, carriageCenterX, 0.0, railH),
      // Drive motor housing: mounted flush on the +X outer face of right_end_block.
      box("motor_housing", motorLen, motorFace, motorFace, motorCenterX, 0.0, motorOz)
    ];

    // Exposed drive element segments on left and right of carriage (strictly non-overlapping).
    final leftGapStart = -innerSpan * 0.5;
    final leftGapEnd = carriageCenterX - carLen * 0.5;
    final rightGapStart = carriageCenterX + carLen * 0.5;
    final rightGapEnd = innerSpan * 0.5;
    final driveAxisZ = round3(railH + carH * 0.5);

    if (params.drive == "ballscrew") {
      final screwDia = row.screwDiameter.toMm();
      if (leftGapEnd - leftGapStart > 0.5) {
        features.push(cylinderX("ballscrew_left", leftGapStart, leftGapEnd, 0.0, driveAxisZ, screwDia));
      }
      if (rightGapEnd - rightGapStart > 0.5) {
        features.push(cylinderX("ballscrew_right", rightGapStart, rightGapEnd, 0.0, driveAxisZ, screwDia));
      }
    } else {
      final beltW = Math.min(20.0, railW * 0.25);
      final beltH = 6.0;
      final beltOz = round3(railH + (carH - beltH) * 0.5);
      if (leftGapEnd - leftGapStart > 0.5) {
        final segLen = leftGapEnd - leftGapStart;
        features.push(box("belt_left", segLen, beltW, beltH, (leftGapStart + leftGapEnd) * 0.5, 0.0, beltOz));
      }
      if (rightGapEnd - rightGapStart > 0.5) {
        final segLen = rightGapEnd - rightGapStart;
        features.push(box("belt_right", segLen, beltW, beltH, (rightGapStart + rightGapEnd) * 0.5, 0.0, beltOz));
      }
    }

    // Named DatumFrame ports (exact outer faces; carriage moves with `position`).
    final baseMountPose = BlueprintPose.identity();
    final carriagePose = BlueprintPose.translate(carriageCenterX, 0.0, round3(topHeight));
    final leftEndPose = new BlueprintPose(round3(-totalBaseLen * 0.5), 0.0, round3(topHeight * 0.5), 0.0, -1.0, 0.0,
      0.0, 0.0, 1.0, -1.0, 0.0, 0.0);
    final rightEndPose = new BlueprintPose(round3(totalBaseLen * 0.5), 0.0, round3(topHeight * 0.5), 0.0, 1.0, 0.0,
      0.0, 0.0, 1.0, 1.0, 0.0, 0.0);
    final motorPowerPose = new BlueprintPose(round3(totalBaseLen * 0.5 + motorLen), 0.0,
      round3(motorOz + motorFace * 0.5), 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0);

    final ratedT = ratedTorque(row);
    final peakT = peakTorque(row);
    final current = ratedCurrent(row);
    final maxLinSpeed = maxLinearSpeed(row, params.drive);
    final mass = estimatedMass(travel, row);
    final sku = partNumber(params);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("base_mount", "machinekit.mount", baseMountPose, [
        "overallLength" => Number(round3(totalBaseLen), Length.DIMENSION),
        "width" => Number(railW, Length.DIMENSION)
      ]),
      BlueprintPort.datum("carriage", "machinekit.carriage-mount", carriagePose, [
        "travel" => Number(round3(params.travel), Length.DIMENSION),
        "position" => Number(round3(params.position), Length.DIMENSION),
        "carriageLength" => Number(carLen, Length.DIMENSION),
        "carriageWidth" => Number(railW, Length.DIMENSION)
      ]),
      BlueprintPort.datum("left_end", "machinekit.end-face", leftEndPose, [
        "width" => Number(railW, Length.DIMENSION),
        "height" => Number(round3(topHeight), Length.DIMENSION)
      ]),
      BlueprintPort.datum("right_end", "machinekit.end-face", rightEndPose, [
        "width" => Number(railW, Length.DIMENSION),
        "height" => Number(round3(topHeight), Length.DIMENSION)
      ]),
      BlueprintPort.datum("motor_power", "machinekit.electrical.power", motorPowerPose, [
        "voltage" => Number(row.busVoltage.toVolts(), Voltage.DIMENSION),
        "ratedCurrent" => Number(round3(current.toAmps()), Current.DIMENSION),
        "power" => Number(row.ratedPower.toWatts(), Power.DIMENSION)
      ])
    ];

    final motorFacet = new MotorDriveFacet(row.series, row.ratedPower, ratedT, peakT, row.ratedSpeed, row.maxSpeed,
      false, "IP54", row.busVoltage, current, "carriage", "right_end");

    final baseBoltSpanX = Length.mm(Math.max(40.0, innerSpan * 0.8));
    final baseBoltSpanY = Length.mm(Math.max(24.0, railW - 18.0));
    final baseBoltedFace = BoltedFaceFacet.clamped("base_mount", baseMountPose,
      BoltedFaceFacet.rectangularHoles(baseBoltSpanX, baseBoltSpanY), row.holeClearance, Length.mm(12.0),
      row.boltSize, null, true, true, null, "base_mount");

    final carBoltSpanX = Length.mm(carLen * 0.65);
    final carBoltSpanY = Length.mm(railW * 0.65);
    final carriageBoltedFace = BoltedFaceFacet.tapped("carriage", carriagePose,
      BoltedFaceFacet.rectangularHoles(carBoltSpanX, carBoltSpanY), row.boltSize, Length.mm(10.0),
      row.carriageHeight, false, Aluminium, false, "carriage");

    final facets:Array<BlueprintFacet> = [
      motorFacet.toFacet(),
      baseBoltedFace.toFacet(),
      carriageBoltedFace.toFacet(),
      new BlueprintFacet("machinekit.linear-stage-spec", [
        "travel" => Number(round3(params.travel), Length.DIMENSION),
        "position" => Number(round3(params.position), Length.DIMENSION),
        "drive" => Text(params.drive),
        "series" => Text(row.series),
        "payloadKg" => Number(round3(params.payloadKg), Mass.DIMENSION),
        "overallBaseLength" => Number(round3(totalBaseLen), Length.DIMENSION),
        "overallLengthWithMotor" => Number(round3(totalBaseLen + motorLen), Length.DIMENSION),
        "carriageHeight" => Number(round3(topHeight), Length.DIMENSION),
        "maxLinearSpeed" => Number(round3(maxLinSpeed.toMps()), Speed.DIMENSION),
        "estimatedMass" => Number(round3(mass.toKg()), Mass.DIMENSION)
      ]),
      new BlueprintFacet("machinekit.purchasing", [
        "policy" => Text("buy"),
        "category" => Text("linear-actuator"),
        "manufacturer" => Text("MachineKit Motion"),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "drive" => Text(params.drive),
        "series" => Text(row.series),
        "mass" => Number(round3(mass.toKg()), Mass.DIMENSION)
      ]),
      new BlueprintFacet("materialkit.material", [
        "id" => Text("aluminum-6061"),
        "rail" => Text("aluminum-6061"),
        "driveElement" => Text(params.drive == "ballscrew" ? "steel-52100" : "polyurethane-steel-cord")
      ])
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final payloadWarn = payloadFinding(payload, row);
    if (payloadWarn != null) findings.push(payloadWarn);
    final whipWarn = ballscrewWhipFinding(travel, params.drive);
    if (whipWarn != null) findings.push(whipWarn);

    return Ok(new Blueprint(ID, version, FeatureGraph(features), ports, facets, findings));
  }

  static function payloadFinding(payload:Mass, row:LinearStageSeriesRow):Null<ComponentDiagnostic> {
    if (payload <= row.maxPayload) return null;
    return new ComponentDiagnostic("linear-stage.payload.exceeds-series", "payloadKg",
      'Payload ${payload.toKg()} kg exceeds ${row.series} recommended limit (${row.maxPayload.toKg()} kg)',
      Warning);
  }

  static function ballscrewWhipFinding(travel:Length, drive:String):Null<ComponentDiagnostic> {
    if (drive != "ballscrew" || travel <= BALLSCREW_WHIP_THRESHOLD) return null;
    return new ComponentDiagnostic("linear-stage.ballscrew.whip-risk", "drive",
      'Ballscrew travel ${travel.toMm()} mm > 1200 mm risks critical-speed whip; consider "belt" drive', Warning);
  }

  static function partNumber(params:LinearStageParams):String {
    final driveCode = params.drive == "ballscrew" ? "BS" : "BLT";
    final ser = params.series.toUpperCase();
    return 'MK-LIN-$driveCode-$ser-${Math.round(params.travel)}';
  }

  static function box(id:String, x:Float, y:Float, z:Float, ox:Float, oy:Float, oz:Float):BlueprintFeature {
    return new BlueprintFeature(id, "box", [
      "x" => Number(round3(x), Length.DIMENSION),
      "y" => Number(round3(y), Length.DIMENSION),
      "z" => Number(round3(z), Length.DIMENSION),
      "ox" => Number(round3(ox), Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "oz" => Number(round3(oz), Length.DIMENSION)
    ]);
  }

  static function cylinderX(id:String, fromX:Float, toX:Float, oy:Float, oz:Float,
      diameter:Float):BlueprintFeature {
    return new BlueprintFeature(id, "cylinder", [
      "diameter" => Number(round3(diameter), Length.DIMENSION),
      "ox" => Number(0.0, Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "oz" => Number(round3(oz), Length.DIMENSION),
      "axis" => List([Number(1.0, ""), Number(0.0, ""), Number(0.0, "")]),
      "from" => Number(round3(fromX), Length.DIMENSION),
      "to" => Number(round3(toX), Length.DIMENSION)
    ]);
  }

  static function readNumber(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function round3(value:Float):Float return Math.fround(value * 1000.0) / 1000.0;
}

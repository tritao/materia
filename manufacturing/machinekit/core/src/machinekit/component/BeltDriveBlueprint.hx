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
import std.units.Voltage;

/** Single-source parameter struct for the reusable CoreXY belt-drive XY gantry blueprint. */
struct BeltDriveParams {
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 100.0,
    max: 1500.0) @:Doc(text: "Usable X-axis gantry travel span")
  public final spanX:Float = 350.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 100.0,
    max: 1500.0) @:Doc(text: "Usable Y-axis gantry travel span")
  public final spanY:Float = 350.0;
  @:Catalog(enabled: true) @:Choice(values: "GT2-6,GT2-10,HTD3M") @:Doc(text: "Timing belt profile and width")
  public final beltType:String = "GT2-6";
  @:Range(min: 16.0, max: 40.0) @:Doc(text: "Drive pulley tooth count")
  public final pulleyTeeth:Int = 20;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 0.0,
    max: 1500.0) @:Doc(text: "Current toolhead X position (0..spanX)")
  public final headX:Float = 0.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 0.0,
    max: 1500.0) @:Doc(text: "Current toolhead Y position (0..spanY)")
  public final headY:Float = 0.0;
}

/** Catalog row for a timing belt drive specification. */
struct BeltSpecRow {
  public final beltType:String;
  public final pitch:Length;
  public final beltWidth:Length;
  public final maxRecommendedSpan:Length;
  public final motorSeries:String;
  public final motorSize:Length;
  public final motorHeight:Length;
  public final motorPower:Power;
  public final ratedSpeed:AngularVelocity;
  public final maxSpeed:AngularVelocity;
  public final busVoltage:Voltage;
  public final beltMassPerMeter:Mass;
}

/**
 * Reusable pure-data CoreXY belt-drive XY gantry (`machinekit:belt-drive`).
 *
 * Emits non-overlapping `FeatureGraph` geometry (perimeter frame, rear-mounted A/B drive motors
 * and pulleys, moving X-gantry rail at `headY`, and moving toolhead carriage at `(headX, headY)`),
 * `base_mount` / `head_carriage` / `motor_a_power` / `motor_b_power` ports, dual `MotorDriveFacet`s,
 * and `BoltedFaceFacet`s on `base_mount` and `head_carriage`.
 */
class BeltDriveBlueprint {
  public static inline final ID = "machinekit:belt-drive";
  public static inline final LABEL = "CoreXY Belt Drive";
  public static inline final DEFAULT_VERSION = "1";

  static final FRAME_PROFILE:Length = Length.mm(30.0);
  static final GANTRY_BAR_WIDTH:Length = Length.mm(24.0);
  static final GANTRY_BAR_HEIGHT:Length = Length.mm(24.0);
  static final CARRIAGE_WIDTH:Length = Length.mm(50.0);
  static final CARRIAGE_DEPTH:Length = Length.mm(50.0);
  static final CARRIAGE_HEIGHT:Length = Length.mm(22.0);

  static final BELTS:Array<BeltSpecRow> = [
    new BeltSpecRow("GT2-6", Length.mm(2.0), Length.mm(6.0), Length.mm(500.0), "nema17", Length.mm(42.0),
      Length.mm(48.0), Power.watts(60.0), AngularVelocity.rpm(1200.0), AngularVelocity.rpm(2500.0),
      Voltage.volts(24.0), Mass.kg(0.015)),
    new BeltSpecRow("GT2-10", Length.mm(2.0), Length.mm(10.0), Length.mm(900.0), "nema23", Length.mm(56.0),
      Length.mm(56.0), Power.watts(150.0), AngularVelocity.rpm(1500.0), AngularVelocity.rpm(3000.0),
      Voltage.volts(48.0), Mass.kg(0.025)),
    new BeltSpecRow("HTD3M", Length.mm(3.0), Length.mm(15.0), Length.mm(1500.0), "nema23", Length.mm(56.0),
      Length.mm(76.0), Power.watts(250.0), AngularVelocity.rpm(1800.0), AngularVelocity.rpm(3500.0),
      Voltage.volts(48.0), Mass.kg(0.045))
  ];

  public static function beltSpec(beltType:String):Null<BeltSpecRow> {
    for (row in BELTS) if (row.beltType == beltType) return row;
    return null;
  }

  public static function beltChoices():Array<String> return [for (row in BELTS) row.beltType];

  /** Pulley pitch diameter `(pitch * teeth) / pi`. */
  public static function pulleyPitchDiameter(row:BeltSpecRow, pulleyTeeth:Int):Length
    return (row.pitch * pulleyTeeth) / Math.PI;

  /** Outer perimeter frame X length for a given usable X travel span. */
  public static function outerLengthX(spanX:Length):Length
    return spanX + CARRIAGE_WIDTH + FRAME_PROFILE * 2.0;

  /** Outer perimeter frame Y length for a given usable Y travel span. */
  public static function outerLengthY(spanY:Length):Length
    return spanY + CARRIAGE_DEPTH + FRAME_PROFILE * 2.0;

  /** Length of a single CoreXY belt loop (A or B) in `std.units.Length`. */
  public static function singleBeltLength(spanX:Length, spanY:Length, row:BeltSpecRow, pulleyTeeth:Int):Length {
    final ox = outerLengthX(spanX);
    final oy = outerLengthY(spanY);
    final pitchDia = pulleyPitchDiameter(row, pulleyTeeth);
    return (ox + oy) * 2.0 + pitchDia * (Math.PI * 2.0);
  }

  /** Combined CoreXY timing belt length (both A and B loops) in `std.units.Length`. */
  public static function totalBeltLength(spanX:Length, spanY:Length, row:BeltSpecRow, pulleyTeeth:Int):Length
    return singleBeltLength(spanX, spanY, row, pulleyTeeth) * 2.0;

  /** Create a pure-data `ComponentDescriptor` for the CoreXY belt drive. */
  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<BeltDriveParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid BeltDriveParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Code, inputs, [], (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final spanX = Math.max(100.0, Math.min(1500.0, readNumber(inputs, "spanX", 350.0)));
    final spanY = Math.max(100.0, Math.min(1500.0, readNumber(inputs, "spanY", 350.0)));
    final beltType = switch inputs.get("beltType") {
      case Text(s): s;
      default: "GT2-6";
    };
    final row = beltSpec(beltType);

    final controls:Map<String, FieldControl> = [
      "spanX" => new FieldControl(new ParameterHints([], 100.0, 1500.0, false), true, true,
        Number(350.0, Length.DIMENSION)),
      "spanY" => new FieldControl(new ParameterHints([], 100.0, 1500.0, false), true, true,
        Number(350.0, Length.DIMENSION)),
      "beltType" => new FieldControl(new ParameterHints(beltChoices(), null, null, true), true, true,
        Text("GT2-6")),
      "pulleyTeeth" => new FieldControl(new ParameterHints([], 16.0, 40.0, false), true, true, Number(20.0, "")),
      "headX" => new FieldControl(new ParameterHints([], 0.0, spanX, false), true, true,
        Number(0.0, Length.DIMENSION)),
      "headY" => new FieldControl(new ParameterHints([], 0.0, spanY, false), true, true,
        Number(0.0, Length.DIMENSION))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (row == null) {
      findings.push(new ComponentDiagnostic("belt-drive.belt-type.unknown", "beltType",
        'Unknown belt type "$beltType"', Error));
    } else {
      final spanWarn = beltSpanFinding(Length.mm(spanX), Length.mm(spanY), row);
      if (spanWarn != null) findings.push(spanWarn);
    }
    return new InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<BeltDriveParams>(json)
      .mapErr(e -> 'Invalid belt drive parameters: $e');

    final row = beltSpec(params.beltType);
    if (row == null) return Err('Unknown belt type "${params.beltType}"');
    if (params.headX < 0.0 || params.headX > params.spanX) {
      return Err('Belt drive headX (${params.headX} mm) is outside [0, ${params.spanX}] mm');
    }
    if (params.headY < 0.0 || params.headY > params.spanY) {
      return Err('Belt drive headY (${params.headY} mm) is outside [0, ${params.spanY}] mm');
    }

    final spanX = Length.mm(params.spanX);
    final spanY = Length.mm(params.spanY);
    final outerXLen = outerLengthX(spanX);
    final outerYLen = outerLengthY(spanY);
    final outerX = round3(outerXLen.toMm());
    final outerY = round3(outerYLen.toMm());

    final fp = FRAME_PROFILE.toMm();
    final innerX = outerX - 2.0 * fp;
    final barW = GANTRY_BAR_WIDTH.toMm();
    final barH = GANTRY_BAR_HEIGHT.toMm();
    final carW = CARRIAGE_WIDTH.toMm();
    final carD = CARRIAGE_DEPTH.toMm();
    final carH = CARRIAGE_HEIGHT.toMm();
    final motorSize = row.motorSize.toMm();
    final motorH = row.motorHeight.toMm();
    final pulleyDia = round3(pulleyPitchDiameter(row, params.pulleyTeeth).toMm());
    final pulleyH = round3(row.beltWidth.toMm() + 6.0);

    final toolX = round3(-params.spanX * 0.5 + params.headX);
    final toolY = round3(-params.spanY * 0.5 + params.headY);
    final carriageTopZ = round3(fp + barH + carH);

    final motorAX = round3(-(outerX * 0.5 - motorSize * 0.5));
    final motorBX = round3(outerX * 0.5 - motorSize * 0.5);
    final motorY = round3(outerY * 0.5 + motorSize * 0.5);

    final features:Array<BlueprintFeature> = [
      // Four non-overlapping perimeter frame rails at Z in [0, fp].
      box("frame_left", fp, outerY, fp, -(outerX * 0.5 - fp * 0.5), 0.0, 0.0),
      box("frame_right", fp, outerY, fp, outerX * 0.5 - fp * 0.5, 0.0, 0.0),
      box("frame_front", innerX, fp, fp, 0.0, -(outerY * 0.5 - fp * 0.5), 0.0),
      box("frame_rear", innerX, fp, fp, 0.0, outerY * 0.5 - fp * 0.5, 0.0),
      // Rear-mounted CoreXY A and B motors flush behind frame_rear: Y in [outerY/2, outerY/2 + motorSize].
      box("motor_a", motorSize, motorSize, motorH, motorAX, motorY, 0.0),
      box("motor_b", motorSize, motorSize, motorH, motorBX, motorY, 0.0),
      // Drive pulleys directly atop motor_a and motor_b: Z in [motorH, motorH + pulleyH].
      cylinderZ("pulley_a", motorAX, motorY, motorH, motorH + pulleyH, pulleyDia),
      cylinderZ("pulley_b", motorBX, motorY, motorH, motorH + pulleyH, pulleyDia),
      // Moving X-gantry rail riding atop the perimeter frame: Z in [fp, fp + barH].
      box("x_gantry_rail", outerX, barW, barH, 0.0, toolY, fp),
      // Moving toolhead carriage riding atop x_gantry_rail: Z in [fp + barH, fp + barH + carH].
      box("head_carriage", carW, carD, carH, toolX, toolY, fp + barH)
    ];

    // Exact outer-surface DatumFrame ports (`head_carriage` tracks headX/headY).
    final baseMountPose = BlueprintPose.identity();
    final headCarriagePose = BlueprintPose.translate(toolX, toolY, carriageTopZ);
    final motorAPowerPose = new BlueprintPose(motorAX, round3(outerY * 0.5 + motorSize), round3(motorH * 0.5), -1.0,
      0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 1.0, 0.0);
    final motorBPowerPose = new BlueprintPose(motorBX, round3(outerY * 0.5 + motorSize), round3(motorH * 0.5), -1.0,
      0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 1.0, 0.0);

    final ratedTorque = row.motorPower / row.ratedSpeed;
    final peakTorque = ratedTorque * 2.5;
    final ratedCurrent = row.motorPower / row.busVoltage;

    final singleBelt = singleBeltLength(spanX, spanY, row, params.pulleyTeeth);
    final totalBelt = totalBeltLength(spanX, spanY, row, params.pulleyTeeth);
    final frameExtrusionM = (outerX * 3.0 + outerY * 2.0) / 1000.0;
    final estMass = Mass.kg(frameExtrusionM * 0.95 + (row.motorSeries == "nema17" ? 0.7 : 1.9) + 0.45)
      + row.beltMassPerMeter * (totalBelt / Length.mm(1000.0));
    final sku = partNumber(params);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("base_mount", "machinekit.mount", baseMountPose, [
        "outerX" => Number(outerX, Length.DIMENSION),
        "outerY" => Number(outerY, Length.DIMENSION)
      ]),
      BlueprintPort.datum("head_carriage", "machinekit.carriage-mount", headCarriagePose, [
        "spanX" => Number(round3(params.spanX), Length.DIMENSION),
        "spanY" => Number(round3(params.spanY), Length.DIMENSION),
        "headX" => Number(round3(params.headX), Length.DIMENSION),
        "headY" => Number(round3(params.headY), Length.DIMENSION)
      ]),
      BlueprintPort.datum("motor_a_power", "machinekit.electrical.power", motorAPowerPose, [
        "axis" => Text("A"),
        "voltage" => Number(row.busVoltage.toVolts(), Voltage.DIMENSION),
        "ratedCurrent" => Number(round3(ratedCurrent.toAmps()), Current.DIMENSION)
      ]),
      BlueprintPort.datum("motor_b_power", "machinekit.electrical.power", motorBPowerPose, [
        "axis" => Text("B"),
        "voltage" => Number(row.busVoltage.toVolts(), Voltage.DIMENSION),
        "ratedCurrent" => Number(round3(ratedCurrent.toAmps()), Current.DIMENSION)
      ])
    ];

    final motorAFacet = new MotorDriveFacet(row.motorSeries + "-A", row.motorPower, ratedTorque, peakTorque,
      row.ratedSpeed, row.maxSpeed, false, "IP54", row.busVoltage, ratedCurrent, "head_carriage", "motor_a_power");
    final motorBFacet = new MotorDriveFacet(row.motorSeries + "-B", row.motorPower, ratedTorque, peakTorque,
      row.ratedSpeed, row.maxSpeed, false, "IP54", row.busVoltage, ratedCurrent, "head_carriage", "motor_b_power");

    final baseBoltedFace = BoltedFaceFacet.clamped("base_mount", baseMountPose,
      BoltedFaceFacet.rectangularHoles(Length.mm(outerX - fp), Length.mm(outerY - fp)), Length.mm(6.6),
      Length.mm(10.0), "M6", null, true, true, null, "base_mount");
    final carriageBoltedFace = BoltedFaceFacet.tapped("head_carriage", headCarriagePose,
      BoltedFaceFacet.rectangularHoles(Length.mm(34.0), Length.mm(34.0)), "M4", Length.mm(8.0), CARRIAGE_HEIGHT,
      false, Aluminium, false, "head_carriage");

    final facets:Array<BlueprintFacet> = [
      motorAFacet.toFacet(),
      motorBFacet.toFacet(),
      baseBoltedFace.toFacet(),
      carriageBoltedFace.toFacet(),
      new BlueprintFacet("machinekit.belt-drive-spec", [
        "kinematics" => Text("CoreXY"),
        "spanX" => Number(round3(params.spanX), Length.DIMENSION),
        "spanY" => Number(round3(params.spanY), Length.DIMENSION),
        "headX" => Number(round3(params.headX), Length.DIMENSION),
        "headY" => Number(round3(params.headY), Length.DIMENSION),
        "beltType" => Text(row.beltType),
        "pulleyTeeth" => Number(params.pulleyTeeth, ""),
        "pulleyPitchDiameter" => Number(pulleyDia, Length.DIMENSION),
        "singleBeltLength" => Number(round3(singleBelt.toMm()), Length.DIMENSION),
        "totalBeltLength" => Number(round3(totalBelt.toMm()), Length.DIMENSION),
        "outerX" => Number(outerX, Length.DIMENSION),
        "outerY" => Number(outerY, Length.DIMENSION),
        "estimatedMass" => Number(round3(estMass.toKg()), Mass.DIMENSION)
      ]),
      new BlueprintFacet("machinekit.purchasing", [
        "policy" => Text("make-assembly"),
        "category" => Text("xy-gantry"),
        "manufacturer" => Text("MachineKit Motion"),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "beltType" => Text(row.beltType),
        "totalBeltLengthMm" => Number(round3(totalBelt.toMm()), Length.DIMENSION),
        "motorCount" => Number(2.0, ""),
        "pulleyCount" => Number(2.0, ""),
        "mass" => Number(round3(estMass.toKg()), Mass.DIMENSION)
      ]),
      new BlueprintFacet("materialkit.material", [
        "id" => Text("aluminum-6061"),
        "frame" => Text("aluminum-6061"),
        "belt" => Text("neoprene-fiberglass")
      ])
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final spanWarn = beltSpanFinding(spanX, spanY, row);
    if (spanWarn != null) findings.push(spanWarn);

    return Ok(new Blueprint(ID, version, FeatureGraph(features), ports, facets, findings));
  }

  static function beltSpanFinding(spanX:Length, spanY:Length, row:BeltSpecRow):Null<ComponentDiagnostic> {
    final maxSpan = spanX.max(spanY);
    if (maxSpan <= row.maxRecommendedSpan) return null;
    return new ComponentDiagnostic("belt-drive.belt.undersized", "beltType",
      '${row.beltType} over ${maxSpan.toMm()} mm span exceeds ${row.maxRecommendedSpan.toMm()} mm limit; consider a wider belt',
      Warning);
  }

  static function partNumber(params:BeltDriveParams):String {
    final beltCode = params.beltType.replace("-", "");
    return 'MK-CXY-$beltCode-${params.pulleyTeeth}T-${Math.round(params.spanX)}X${Math.round(params.spanY)}';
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

  static function cylinderZ(id:String, ox:Float, oy:Float, fromZ:Float, toZ:Float,
      diameter:Float):BlueprintFeature {
    return new BlueprintFeature(id, "cylinder", [
      "diameter" => Number(round3(diameter), Length.DIMENSION),
      "ox" => Number(round3(ox), Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "from" => Number(round3(fromZ), Length.DIMENSION),
      "to" => Number(round3(toZ), Length.DIMENSION)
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

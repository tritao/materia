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
import std.units.Angle;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Torque;
import std.units.Voltage;

/** Single-source parameter struct for the ADR-006 coded servo prototype. */
struct ServoBlueprintParams {
  @:Catalog(enabled: true) @:Choice(values: "40mm,60mm,80mm") @:Doc(text: "Servo frame size series")
  public final series:String = "60mm";
  @:Quantity(dimension: "power", unit: "W") @:Range(min: 50.0, max: 2000.0) @:Doc(text: "Rated shaft power")
  public final power:Float = 400.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 6.0, max: 22.0) @:Doc(text: "Output shaft diameter")
  public final shaft:Float = 14.0;
  @:Choice(values: "IP54,IP65,IP67") @:Doc(text: "Ingress protection rating")
  public final sealing:String = "IP65";
  @:Doc(text: "Include integrated holding brake")
  public final brake:Bool = false;
}

/** Catalog row for a servo frame size family stored with strongly-typed `std.units` quantities. */
struct ServoFrameCatalogRow {
  public final series:String;
  public final face:Length;
  public final flangeThickness:Length;
  public final pilotDiameter:Length;
  public final pilotHeight:Length;
  public final boltCircle:Length;
  public final holeDiameter:Length;
  public final powerMin:Power;
  public final powerMax:Power;
  public final defaultPower:Power;
  public final shaftMin:Length;
  public final nominalShaft:Length;
  public final shaftMax:Length;
  public final shaftLength:Length;
  public final baseBodyLength:Length;
  /** Additional body length per kilowatt above `powerMin`. */
  public final lengthPerKilowatt:Length;
  public final brakeLength:Length;
  public final ratedSpeed:AngularVelocity;
  public final maxSpeed:AngularVelocity;
  public final busVoltage:Voltage;
  public final baseMass:Mass;
  public final brakeMass:Mass;
  public final sealingChoices:Array<String>;
}

/**
 * ADR-006 Prototype #3 (Coded Servo).
 *
 * Pure-data component descriptor backed by a single-source Haxeon parameter struct
 * (`ServoBlueprintParams`), catalog-dependent dynamic `describe()` constraints, `std.units`
 * engineering calculations, and a kernel-free `build()` emitting a declarative `FeatureGraph`
 * blueprint, `TopologyAnchor` and `DatumFrame` ports, typed `machinekit.facets.*` facets, and
 * structured diagnostics.
 */
class ServoBlueprint {
  public static inline final ID = "machinekit.motion.servo";
  public static inline final LABEL = "AC Servo Motor";
  public static inline final DEFAULT_VERSION = "1.0.0";

  static final FRAMES:Array<ServoFrameCatalogRow> = [
    new ServoFrameCatalogRow("40mm", Length.mm(40.0), Length.mm(5.0), Length.mm(30.0), Length.mm(3.0), Length.mm(46.0),
      Length.mm(4.5), Power.watts(50.0), Power.watts(200.0), Power.watts(100.0), Length.mm(6.0), Length.mm(8.0),
      Length.mm(11.0), Length.mm(25.0), Length.mm(56.0), Length.mm(160.0), Length.mm(27.0),
      AngularVelocity.rpm(3000.0), AngularVelocity.rpm(5000.0), Voltage.volts(230.0), Mass.kg(0.55), Mass.kg(0.25),
      ["IP54", "IP65"]),
    new ServoFrameCatalogRow("60mm", Length.mm(60.0), Length.mm(6.6), Length.mm(50.0), Length.mm(3.0), Length.mm(70.0),
      Length.mm(5.5), Power.watts(200.0), Power.watts(750.0), Power.watts(400.0), Length.mm(10.0), Length.mm(14.0),
      Length.mm(16.0), Length.mm(30.0), Length.mm(72.0), Length.mm(80.0), Length.mm(29.0),
      AngularVelocity.rpm(3000.0), AngularVelocity.rpm(5000.0), Voltage.volts(230.0), Mass.kg(1.45), Mass.kg(0.45),
      ["IP54", "IP65", "IP67"]),
    new ServoFrameCatalogRow("80mm", Length.mm(80.0), Length.mm(8.1), Length.mm(70.0), Length.mm(3.0), Length.mm(90.0),
      Length.mm(6.5), Power.watts(750.0), Power.watts(2000.0), Power.watts(1000.0), Length.mm(14.0), Length.mm(19.0),
      Length.mm(22.0), Length.mm(35.0), Length.mm(91.0), Length.mm(50.0), Length.mm(31.0),
      AngularVelocity.rpm(3000.0), AngularVelocity.rpm(5000.0), Voltage.volts(230.0), Mass.kg(3.2), Mass.kg(0.75),
      ["IP54", "IP65", "IP67"])
  ];

  public static function frame(series:String):Null<ServoFrameCatalogRow> {
    for (row in FRAMES) if (row.series == series) return row;
    return null;
  }

  public static function seriesChoices():Array<String> return [for (row in FRAMES) row.series];

  /** Continuous rated torque `power / speed`. */
  public static function ratedTorque(power:Power, speed:AngularVelocity):Torque return power / speed;

  /** Intermittent peak torque (3x continuous rating). */
  public static function peakTorque(power:Power, speed:AngularVelocity):Torque return ratedTorque(power, speed) * 3.0;

  /** Nominal line current `power / busVoltage`. */
  public static function ratedCurrent(power:Power, busVoltage:Voltage):Current return power / busVoltage;

  /** Calculated stator housing length for the given frame row, shaft power, and optional drift delta. */
  public static function bodyLength(row:ServoFrameCatalogRow, power:Power, ?delta:Length):Length {
    final excessKw = (power - row.powerMin) / Power.kw(1.0);
    return row.baseBodyLength + row.lengthPerKilowatt * excessKw + (delta ?? Length.zero());
  }

  /** Estimated assembly mass including optional holding brake. */
  public static function estimatedMass(row:ServoFrameCatalogRow, brake:Bool):Mass
    return brake ? row.baseMass + row.brakeMass : row.baseMass;

  /** Pure-data clamped flange `BoltedFaceFacet` matching this servo frame's 4-bolt pattern. */
  public static function flangeBoltedFace(row:ServoFrameCatalogRow):BoltedFaceFacet {
    final boltSize = switch row.series {
      case "40mm": "M4";
      case "60mm": "M5";
      default: "M6";
    };
    // Flange plane lies at z = 0 with +Z pointing into the motor body (-Z of servo frame).
    final flangePose = new BlueprintPose(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0);
    final holes = BoltedFaceFacet.boltCircleHoles(row.boltCircle, 4, Angle.deg(45.0));
    return BoltedFaceFacet.clamped("flange", flangePose, holes, row.holeDiameter, row.flangeThickness, boltSize, null,
      true, false, null, "flange");
  }

  /** Decode the typed `MotorDriveFacet` attached to a servo `Blueprint`, if present. */
  public static function motorDrive(blueprint:Blueprint):Result<Null<MotorDriveFacet>, String>
    return MotorDriveFacet.fromBlueprint(blueprint);

  /** Create a pure-data `ComponentDescriptor` for the coded servo.
      `lengthDeltaMm` simulates a generator geometry change for blueprint-hash drift tests. */
  public static function descriptor(?version:String, ?lengthDeltaMm:Float):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final delta = Length.mm(lengthDeltaMm ?? 0.0);
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<ServoBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid ServoBlueprintParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Code, inputs, [], (resolved, host) -> build(ver, delta, resolved,
      host), (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final series = switch inputs.get("series") {
      case Text(s): s;
      default: "60mm";
    };
    final row = frame(series);
    if (row == null) {
      return new InterfaceState([
        "series" => new FieldControl(new ParameterHints(seriesChoices(), null, null, true), true, true, Text("60mm"))
      ], [
        new ComponentDiagnostic("servo.series.unknown", "series", 'Unknown servo frame series "$series"', Error)
      ]);
    }

    final controls:Map<String, FieldControl> = [
      "series" => new FieldControl(new ParameterHints(seriesChoices(), null, null, true), true, true, Text("60mm")),
      "power" => new FieldControl(new ParameterHints([], row.powerMin.toWatts(), row.powerMax.toWatts(), false), true,
        true, Number(row.defaultPower.toWatts(), Power.DIMENSION)),
      "shaft" => new FieldControl(new ParameterHints([], row.shaftMin.toMm(), row.shaftMax.toMm(), false), true, true,
        Number(row.nominalShaft.toMm(), Length.DIMENSION)),
      "sealing" => new FieldControl(new ParameterHints(row.sealingChoices.copy(), null, null, false), true, true,
        Text("IP65")),
      "brake" => new FieldControl(new ParameterHints(), true, true, Boolean(false))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (inputs.get("shaft") is Number(d, _)) {
      final finding = shaftFinding(row, Length.mm(d));
      if (finding != null) findings.push(finding);
    }
    return new InterfaceState(controls, findings);
  }

  static function build(version:String, lengthDelta:Length, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<ServoBlueprintParams>(json).mapErr(e -> 'Invalid servo parameters: ${e}');

    final row = frame(params.series);
    if (row == null) return Err('Unknown servo frame series "${params.series}"');

    final power = Power.watts(params.power);
    final shaftDia = Length.mm(params.shaft);
    final bodyLen = bodyLength(row, power, lengthDelta);
    final flangeZMin = -row.flangeThickness;
    final bodyZMin = flangeZMin - bodyLen;

    final bodyLenMm = round3(bodyLen.toMm());
    final flangeZMinMm = round3(flangeZMin.toMm());
    final bodyZMinMm = round3(bodyZMin.toMm());
    final faceMm = row.face.toMm();

    final features:Array<BlueprintFeature> = [
      new BlueprintFeature("flange", "box", [
        "x" => Number(faceMm, Length.DIMENSION),
        "y" => Number(faceMm, Length.DIMENSION),
        "z" => Number(row.flangeThickness.toMm(), Length.DIMENSION),
        "zMin" => Number(flangeZMinMm, Length.DIMENSION),
        "pilotDiameter" => Number(row.pilotDiameter.toMm(), Length.DIMENSION),
        "pilotHeight" => Number(row.pilotHeight.toMm(), Length.DIMENSION),
        "pcd" => Number(row.boltCircle.toMm(), Length.DIMENSION),
        "holeDiameter" => Number(row.holeDiameter.toMm(), Length.DIMENSION),
        "holeCount" => Number(4.0, "")
      ]),
      new BlueprintFeature("body", "box", [
        "x" => Number(faceMm, Length.DIMENSION),
        "y" => Number(faceMm, Length.DIMENSION),
        "z" => Number(bodyLenMm, Length.DIMENSION),
        "zMin" => Number(bodyZMinMm, Length.DIMENSION)
      ])
    ];

    if (params.brake) {
      final brakeZMin = bodyZMin - row.brakeLength;
      features.push(new BlueprintFeature("brake", "box", [
        "x" => Number(faceMm, Length.DIMENSION),
        "y" => Number(faceMm, Length.DIMENSION),
        "z" => Number(row.brakeLength.toMm(), Length.DIMENSION),
        "zMin" => Number(round3(brakeZMin.toMm()), Length.DIMENSION)
      ]));
    }

    features.push(new BlueprintFeature("shaft", "cylinder", [
      "diameter" => Number(shaftDia.toMm(), Length.DIMENSION),
      "length" => Number(row.shaftLength.toMm(), Length.DIMENSION),
      "zMin" => Number(0.0, Length.DIMENSION)
    ]));

    final ports:Array<BlueprintPort> = [
      BlueprintPort.topology("flange", "machinekit.flange", "flange", Face, "front", [
        "pcd" => Number(row.boltCircle.toMm(), Length.DIMENSION),
        "holeCount" => Number(4.0, ""),
        "holeDiameter" => Number(row.holeDiameter.toMm(), Length.DIMENSION),
        "pilotDiameter" => Number(row.pilotDiameter.toMm(), Length.DIMENSION),
        "pilotHeight" => Number(row.pilotHeight.toMm(), Length.DIMENSION),
        "face" => Number(faceMm, Length.DIMENSION)
      ]),
      BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0.0, 0.0, row.shaftLength.toMm()), [
        "diameter" => Number(shaftDia.toMm(), Length.DIMENSION),
        "length" => Number(row.shaftLength.toMm(), Length.DIMENSION)
      ])
    ];

    final ratedT = ratedTorque(power, row.ratedSpeed);
    final peakT = peakTorque(power, row.ratedSpeed);
    final current = ratedCurrent(power, row.busVoltage);
    final mass = estimatedMass(row, params.brake);
    final sku = partNumber(row, params);

    final motorFacet = new MotorDriveFacet(row.series, power, ratedT, peakT, row.ratedSpeed, row.maxSpeed,
      params.brake, params.sealing, row.busVoltage, current, "shaft", "flange");
    final boltedFlange = flangeBoltedFace(row);

    final facets:Array<BlueprintFacet> = [
      motorFacet.toFacet(),
      boltedFlange.toFacet(),
      new BlueprintFacet("machinekit.purchasing", [
        "policy" => Text("buy"),
        "manufacturer" => Text("MachineKit Standard"),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "series" => Text(row.series),
        "sealing" => Text(params.sealing),
        "brake" => Boolean(params.brake),
        "mass" => Number(round3(mass.toKg()), Mass.DIMENSION)
      ]),
      new BlueprintFacet("materialkit.material", [
        "id" => Text("aluminum-6061"),
        "housing" => Text("aluminum-6061"),
        "shaft" => Text("steel-4140"),
        "finish" => Text("black-anodized")
      ])
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final shaftWarn = shaftFinding(row, shaftDia);
    if (shaftWarn != null) findings.push(shaftWarn);

    return Ok(new Blueprint(ID, version, FeatureGraph(features), ports, facets, findings));
  }

  static function shaftFinding(row:ServoFrameCatalogRow, shaft:Length):Null<ComponentDiagnostic> {
    if (shaft <= row.nominalShaft) return null;
    return new ComponentDiagnostic("servo.shaft.exceeds-nominal", "shaft",
      'Shaft diameter ${shaft.toMm()} mm exceeds ${row.series} frame nominal limit (${row.nominalShaft.toMm()} mm)',
      Warning);
  }

  static function partNumber(row:ServoFrameCatalogRow, params:ServoBlueprintParams):String {
    final mmEnd = row.series.endsWith("mm") ? row.series.findLast("mm") : null;
    final frameCode = mmEnd != null ? row.series.slice(row.series.startIndex(), mmEnd) : row.series;
    final roundedPower = Math.round(params.power);
    final powerCode = Math.abs(params.power - roundedPower) < 1e-6 ? '${roundedPower}W' : '${params.power}W';
    final brakeCode = params.brake ? "BRK" : "NB";
    return 'MK-SRV-${frameCode}-${powerCode}-${params.sealing}-${brakeCode}';
  }

  static function round3(value:Float):Float return Math.round(value * 1000.0) / 1000.0;
}

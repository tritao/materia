package materia.machine.blueprints;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.MotorDriveFacet;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Torque;
import std.units.Voltage;

/** Single-source parameter struct for the reusable CNC milling spindle blueprint. */
struct SpindleParams {
  @:Range(min: 300W, max: 6000W) @:Doc(text: "Continuous rated spindle power")
  public final powerW:Power = 2200W;
  @:Catalog(enabled: true) @:Choice(values: "ER11,ER16,ER20") @:Doc(text: "Tool holder collet series")
  public final collet:String = "ER20";
  @:Choice(values: "air,water") @:Doc(text: "Spindle thermal cooling method")
  public final cooling:String = "water";
  @:Range(min: 6000rpm, max: 36000rpm) @:Doc(text: "Maximum rated spindle speed")
  public final maxRpm:AngularVelocity = 24000rpm;
}

/** Dimensional data for an ER collet nut series. */
struct ColletSeriesRow {
  public final collet:String;
  public final nutDiameter:Length;
  public final nutLength:Length;
  public final maxShank:Length;
}

/**
 * Reusable pure-data CNC milling spindle (`machinekit:spindle`).
 *
 * Dynamically recommends water cooling for `powerW >= 1500 W`, constrains `collet` by power tier,
 * emits non-overlapping `FeatureGraph` geometry (collet nut, nose, spindle housing, top cap, and
 * tangent back mounting clamp), exact outer-surface ports (`mount`, `tool_tip`, `power_in`,
 * `coolant`), `MotorDriveFacet` with torque derived from `Power / AngularVelocity`, and
 * `BoltedFaceFacet` on `mount`.
 */
class SpindleBlueprint {
  public static inline final ID = "machinekit:spindle";
  public static inline final LABEL = "CNC Spindle";
  public static inline final DEFAULT_VERSION = "1";

  static final LIGHT_POWER_MAX:Power = Power.watts(1000.0);
  static final WATER_COOLING_THRESHOLD:Power = Power.watts(1500.0);
  static final MEDIUM_POWER_MAX:Power = Power.watts(2000.0);
  static final HIGH_VOLTAGE_THRESHOLD:Power = Power.watts(3000.0);

  static final COLLETS:ReadonlyArray<ColletSeriesRow> = [
    ColletSeriesRow("ER11", Length.mm(19.0), Length.mm(24.0), Length.mm(7.0)),
    ColletSeriesRow("ER16", Length.mm(28.0), Length.mm(30.0), Length.mm(10.0)),
    ColletSeriesRow("ER20", Length.mm(34.0), Length.mm(36.0), Length.mm(13.0))
  ];

  public static function colletRow(collet:String):Null<ColletSeriesRow> {
    for (row in COLLETS) {
      if (row.collet == collet) return row;
    }
    return null;
  }

  public static function coolingChoices():Array<String> return ["air", "water"];

  /** Allowed collet series for a given spindle power tier. */
  public static function allowedColletsFor(power:Power):Array<String> {
    if (power < LIGHT_POWER_MAX) return ["ER11", "ER16"];
    if (power < MEDIUM_POWER_MAX) return ["ER16", "ER20"];
    return ["ER20"];
  }

  /** Recommended default collet series for a given spindle power tier. */
  public static function recommendedColletFor(power:Power):String {
    if (power < LIGHT_POWER_MAX) return "ER11";
    if (power < MEDIUM_POWER_MAX) return "ER16";
    return "ER20";
  }

  /** Whether water cooling is recommended at the given continuous power. */
  public static function recommendsWaterCooling(power:Power):Bool return power >= WATER_COOLING_THRESHOLD;

  /** Rated torque derived via `std.units`: `Power / AngularVelocity`. */
  public static function ratedTorque(power:Power, maxSpeed:AngularVelocity):Torque return power / maxSpeed;

  /** Peak intermittent torque (1.5x continuous). */
  public static function peakTorque(power:Power, maxSpeed:AngularVelocity):Torque
    return ratedTorque(power, maxSpeed) * 1.5;

  /** Nominal VFD supply voltage based on power tier. */
  public static function supplyVoltage(power:Power):Voltage
    return power >= HIGH_VOLTAGE_THRESHOLD ? Voltage.volts(380.0) : Voltage.volts(220.0);

  /** Nominal supply current `power / supplyVoltage`. */
  public static function ratedCurrent(power:Power):Current return power / supplyVoltage(power);

  /** Create a pure-data `ComponentDescriptor` for the CNC spindle. */
  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<SpindleParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid SpindleParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final powerW = readNumber(inputs, "powerW", 2200.0);
    final power = Power.watts(powerW);
    final collet = switch inputs.get("collet") {
      case Text(s): s;
      default: "ER20";
    };
    final cooling = switch inputs.get("cooling") {
      case Text(s): s;
      default: "water";
    };

    final allowedCollets = allowedColletsFor(power);
    final defaultCollet = recommendedColletFor(power);
    final defaultCooling = recommendsWaterCooling(power) ? "water" : "air";

    final controls:Map<String, FieldControl> = [
      "powerW" => FieldControl(ParameterHints([], 300.0, 6000.0, false), true, true,
        Number(2200.0, Power.DIMENSION)),
      "collet" => FieldControl(ParameterHints(allowedCollets, null, null, true), true, true,
        Text(defaultCollet)),
      "cooling" => FieldControl(ParameterHints(coolingChoices(), null, null, false), true, true,
        Text(defaultCooling)),
      "maxRpm" => FieldControl(ParameterHints([], 6000.0, 36000.0, false), true, true,
        Number(24000.0, AngularVelocity.DIMENSION))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (colletRow(collet) == null) {
      findings.push(ComponentDiagnostic("spindle.collet.unknown", "collet",
        'Unknown collet series "$collet"', Error));
    }
    if (!coolingChoices().contains(cooling)) {
      findings.push(ComponentDiagnostic("spindle.cooling.unknown", "cooling",
        'Unknown cooling method "$cooling"', Error));
    }
    final coolingWarn = coolingFinding(power, cooling);
    if (coolingWarn != null) findings.push(coolingWarn);
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<SpindleParams>(inputs)
      .mapErr(e -> 'Invalid spindle parameters: $e');

    final colletSpec = colletRow(params.collet);
    if (colletSpec == null) return Err('Unknown collet series "${params.collet}"');
    if (!coolingChoices().contains(params.cooling)) return Err('Unknown cooling method "${params.cooling}"');

    final power = params.powerW;
    final maxSpeed = params.maxRpm;
    final powerWVal = power.toWatts();
    final maxRpmVal = maxSpeed.toRpm();
    final allowedCollets = allowedColletsFor(power);
    if (!allowedCollets.contains(params.collet)) {
      return Err('Collet "${params.collet}" is not permitted for ${powerWVal} W spindle (allowed: ${allowedCollets.join(", ")})');
    }

    // Power-scaled housing and mounting clamp dimensions.
    final bodyDia = if (powerWVal < 1000.0) 65.0 else if (powerWVal >= 3500.0) 100.0 else 80.0;
    final bodyLen = if (powerWVal < 1000.0) 170.0 else if (powerWVal < 2000.0) 205.0 else if (powerWVal >= 3500.0) 260.0
      else 230.0;
    final clampH = if (powerWVal < 1000.0) 45.0 else if (powerWVal < 2000.0) 55.0 else 65.0;
    final clampW = bodyDia + 24.0;
    final clampPlateThick = 18.0;
    final noseLen = 22.0;
    final capLen = 24.0;
    final colletLen = colletSpec.nutLength.toMm();
    final colletDia = colletSpec.nutDiameter.toMm();

    final zNoseBottom = colletLen;
    final zBodyBottom = zNoseBottom + noseLen;
    final zBodyTop = zBodyBottom + bodyLen;
    final zCapTop = zBodyTop + capLen;
    final zClampBottom = round3(zBodyBottom + (bodyLen - clampH) * 0.5);
    final zClampMid = round3(zClampBottom + clampH * 0.5);
    final mountBackY = round3(-(bodyDia * 0.5 + clampPlateThick));

    // Strictly non-overlapping vertical Z stack + tangent back mounting clamp.
    final features:Array<BlueprintFeature> = [
      cylinderZ("collet_nut", 0.0, 0.0, 0.0, zNoseBottom, colletDia),
      cylinderZ("spindle_nose", 0.0, 0.0, zNoseBottom, zBodyBottom, round3(bodyDia * 0.65)),
      cylinderZ("spindle_housing", 0.0, 0.0, zBodyBottom, zBodyTop, bodyDia),
      cylinderZ("top_cap", 0.0, 0.0, zBodyTop, zCapTop, round3(bodyDia * 0.85)),
      box("mount_clamp", clampW, clampPlateThick, clampH, 0.0, round3(-(bodyDia * 0.5 + clampPlateThick * 0.5)),
        zClampBottom)
    ];

    // Exact outer-surface DatumFrame ports.
    final mountPose = BlueprintPose(0.0, mountBackY, zClampMid, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0);
    final toolTipPose = BlueprintPose(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0);
    final powerInPose = BlueprintPose.translate(0.0, 0.0, round3(zCapTop));
    final coolantPose = BlueprintPose(0.0, round3(bodyDia * 0.5), round3(zBodyTop - 15.0), -1.0, 0.0, 0.0, 0.0,
      0.0, 1.0, 0.0, 1.0, 0.0);

    final torqueRated = ratedTorque(power, maxSpeed);
    final torquePeak = peakTorque(power, maxSpeed);
    final voltage = supplyVoltage(power);
    final current = ratedCurrent(power);
    final sealing = params.cooling == "water" ? "IP65" : "IP54";
    final estMass =
      Mass.kg(if (powerWVal < 1000.0) 2.4 else if (powerWVal < 2000.0) 4.2 else if (powerWVal >= 3500.0) 8.5 else 5.6);
    final sku = partNumber(params);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("mount", "machinekit.mount", mountPose, [
        "clampWidth" => Number(round3(clampW), Length.DIMENSION),
        "clampHeight" => Number(round3(clampH), Length.DIMENSION),
        "bodyDiameter" => Number(bodyDia, Length.DIMENSION)
      ]),
      BlueprintPort.datum("tool_tip", "machinekit.tcp.spindle", toolTipPose, [
        "collet" => Text(colletSpec.collet),
        "maxShank" => Number(colletSpec.maxShank.toMm(), Length.DIMENSION),
        "maxRpm" => Number(round3(maxRpmVal), "angular-velocity")
      ]),
      BlueprintPort.datum("power_in", "machinekit.electrical.power", powerInPose, [
        "voltage" => Number(voltage.toVolts(), Voltage.DIMENSION),
        "power" => Number(round3(powerWVal), Power.DIMENSION),
        "ratedCurrent" => Number(round3(current.toAmps()), Current.DIMENSION)
      ]),
      BlueprintPort.datum("coolant", "machinekit.fluid.coolant", coolantPose, [
        "cooling" => Text(params.cooling),
        "fitting" => Text(params.cooling == "water" ? "G1/8-BSP" : "air-shroud")
      ])
    ];

    final motorFacet = MotorDriveFacet('${colletSpec.collet}-${params.cooling}', power, torqueRated, torquePeak,
      maxSpeed, maxSpeed, false, sealing, voltage, current, "tool_tip", "mount");

    final mountBoltedFace = BoltedFaceFacet.clamped("mount", mountPose,
      BoltedFaceFacet.rectangularHoles(Length.mm(clampW - 20.0), Length.mm(clampH - 18.0)), Length.mm(6.6),
      Length.mm(clampPlateThick), {size: "M6", washer: true, portName: "mount"});

    final facets:Array<BlueprintFacet> = [
      motorFacet.toFacet(),
      mountBoltedFace.toFacet(),
      BlueprintFacet("machinekit.spindle-spec", [
        "powerW" => Number(round3(powerWVal), Power.DIMENSION),
        "collet" => Text(colletSpec.collet),
        "cooling" => Text(params.cooling),
        "maxRpm" => Number(round3(maxRpmVal), "angular-velocity"),
        "ratedTorqueNm" => Number(round3(torqueRated.toNm()), Torque.DIMENSION),
        "maxShankMm" => Number(colletSpec.maxShank.toMm(), Length.DIMENSION),
        "bodyDiameter" => Number(bodyDia, Length.DIMENSION),
        "overallLength" => Number(round3(zCapTop), Length.DIMENSION),
        "estimatedMass" => Number(round3(estMass.toKg()), Mass.DIMENSION)
      ]),
      BlueprintFacet("machinekit.purchasing", [
        "policy" => Text("buy"),
        "category" => Text("spindle"),
        "manufacturer" => Text("MachineKit Machining"),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "collet" => Text(colletSpec.collet),
        "cooling" => Text(params.cooling),
        "mass" => Number(round3(estMass.toKg()), Mass.DIMENSION)
      ]),
      BlueprintFacet("materialkit.material", [
        "id" => Text("stainless-304"),
        "housing" => Text("stainless-304"),
        "clamp" => Text("aluminum-6061")
      ])
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final coolingWarn = coolingFinding(power, params.cooling);
    if (coolingWarn != null) findings.push(coolingWarn);

    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }

  static function coolingFinding(power:Power, cooling:String):Null<ComponentDiagnostic> {
    if (cooling == "water" || !recommendsWaterCooling(power)) return null;
    return ComponentDiagnostic("spindle.cooling.water-recommended", "cooling",
      'Water cooling recommended for ${power.toWatts()} W spindle (>= 1500 W)', Warning);
  }

  static function partNumber(params:SpindleParams):String {
    final coolCode = params.cooling == "water" ? "WC" : "AC";
    return 'MK-SPD-${Math.round(params.powerW.toWatts())}W-${params.collet}-$coolCode-${Math.round(params.maxRpm.toRpm() / 1000.0)}K';
  }

  static function box(id:String, x:Float, y:Float, z:Float, ox:Float, oy:Float, oz:Float):BlueprintFeature {
    return BlueprintFeature(id, "box", [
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
    return BlueprintFeature(id, "cylinder", [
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

  static function round3(value:Float):Float return value.roundTo(3);
}

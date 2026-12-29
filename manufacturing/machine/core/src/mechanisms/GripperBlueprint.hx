package materia.machine.mechanisms;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.MotorDriveFacet;
import materia.machine.facets.PneumaticFacet;
import std.expression.Value;
import std.units.Angle;
import std.units.AngularVelocity;
import std.units.Area;
import std.units.Current;
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Pressure;
import std.units.Speed;
import std.units.Torque;
import std.units.Voltage;

/** Single-source parameter struct for the parallel 2-jaw gripper blueprint. */
struct GripperParams {
  @:Range(min: 6mm, max: 160mm) @:Doc(text: "Total parallel jaw stroke")
  public final strokeMm:Length = 50mm;
  @:Range(min: 0mm, max: 160mm) @:Doc(text: "Current jaw opening distance")
  public final openingMm:Length = 25mm;
  @:Range(min: 10N, max: 2000N) @:Doc(text: "Rated gripping force")
  public final gripForceN:Force = 140N;
  @:Choice(values: "electric,pneumatic") @:Doc(text: "Gripper actuation type")
  public final actuation:String = "electric";
}

/**
 * Pure-data ADR-006 parallel 2-jaw gripper blueprint (`machinekit:gripper`).
 *
 * Dynamically clamps `openingMm` to `[0, strokeMm]` in `describe()`, positions left and right
 * movable jaws at exact `openingMm` separation with zero overlap, exposes `mount`, `tcp`,
 * `power_in`, and `air_in` ports, and attaches `BoltedFaceFacet` plus `MotorDriveFacet` (electric)
 * or `PneumaticFacet.vacuumActuator` (pneumatic).
 */
class GripperBlueprint {
  public static inline final ID = "machinekit:gripper";
  public static inline final LABEL = "Parallel 2-Jaw Gripper";
  public static inline final DEFAULT_VERSION = "1";

  static final NOMINAL_AIR_PRESSURE:Pressure = Pressure.kpa(600.0);
  static final CLOSING_SPEED:Speed = Speed.mps(0.12);
  static final BUS_VOLTAGE:Voltage = Voltage.volts(24.0);

  public static function actuationChoices():Array<String> return ["electric", "pneumatic"];

  /** Required piston area `gripForce / nominalPressure` for pneumatic actuation. */
  public static function requiredPistonArea(gripForce:Force, ?pressure:Pressure):Area
    return gripForce / (pressure ?? NOMINAL_AIR_PRESSURE);

  /** Continuous actuator power `gripForce * closingSpeed` for electric actuation. */
  public static function actuatorPower(gripForce:Force):Power return gripForce * CLOSING_SPEED;

  /** Estimated gripper mass from stroke, gripping force, and actuation type. */
  public static function estimatedMass(stroke:Length, gripForce:Force, actuation:String):Mass {
    final baseKg = actuation == "electric" ? 0.55 : 0.35;
    return Mass.kg(MechanismHelpers.round3(baseKg + stroke.toMm() * 0.006 + gripForce.toN() * 0.0018));
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<GripperParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid GripperParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final strokeMm = MechanismHelpers.clamp(MechanismHelpers.readNumber(inputs, "strokeMm", 50.0), 6.0, 160.0);
    final openingMm = MechanismHelpers.readNumber(inputs, "openingMm", strokeMm * 0.5);
    final actuation = MechanismHelpers.readText(inputs, "actuation", "electric");

    final controls:Map<String, FieldControl> = [
      "openingMm" => FieldControl(ParameterHints([], 0.0, strokeMm, false), true, true,
        Number(MechanismHelpers.round3(strokeMm * 0.5), Length.DIMENSION)),
      "actuation" => FieldControl(ParameterHints(actuationChoices(), null, null, false), true, true,
        Text("electric"))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (!actuationChoices().contains(actuation)) {
      findings.push(ComponentDiagnostic("gripper.actuation.unknown", "actuation",
        'Unknown gripper actuation "$actuation"', Error));
    }
    if (openingMm <= 0.0) {
      findings.push(ComponentDiagnostic("gripper.jaws.closed", "openingMm",
        "Gripper jaws are fully closed (openingMm = 0 mm)", Warning));
    }
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<GripperParams>(inputs)
      .mapErr(e -> 'Invalid gripper parameters: $e');
    if (!actuationChoices().contains(params.actuation)) {
      return Err('Unknown gripper actuation "${params.actuation}"');
    }

    final stroke = MechanismHelpers.round3(params.strokeMm.toMm());
    final opening = MechanismHelpers.round3(params.openingMm.toMm());
    final gripForce = params.gripForceN;
    final gripForceNVal = MechanismHelpers.round3(gripForce.toN());
    final bodyW = Math.max(stroke + 44.0, 64.0);
    final bodyD = MechanismHelpers.clamp(32.0 + gripForceNVal * 0.04, 32.0, 90.0);
    final bodyH = MechanismHelpers.clamp(42.0 + gripForceNVal * 0.03, 42.0, 95.0);
    final jawThick = MechanismHelpers.clamp(10.0 + gripForceNVal * 0.01, 10.0, 24.0);
    final jawDepth = bodyD * 0.65;
    final carrierH = 12.0;
    final jawLen = MechanismHelpers.clamp(36.0 + stroke * 0.35, 36.0, 95.0);
    final jawCenterX = opening * 0.5 + jawThick * 0.5;
    final tcpZ = bodyH + carrierH + jawLen * 0.75;

    final features:Array<BlueprintFeature> = [
      MechanismHelpers.boxFeature("body", bodyW, bodyD, bodyH, 0.0, 0.0, 0.0),
      MechanismHelpers.boxFeature("carrier_left", jawThick, jawDepth, carrierH, -jawCenterX, 0.0, bodyH),
      MechanismHelpers.boxFeature("carrier_right", jawThick, jawDepth, carrierH, jawCenterX, 0.0, bodyH),
      MechanismHelpers.boxFeature("jaw_left", jawThick, jawDepth, jawLen, -jawCenterX, 0.0, bodyH + carrierH),
      MechanismHelpers.boxFeature("jaw_right", jawThick, jawDepth, jawLen, jawCenterX, 0.0, bodyH + carrierH)
    ];

    final mass = estimatedMass(params.strokeMm, gripForce, params.actuation);
    final mountPose = MechanismHelpers.poseFacingNegZ(0.0, 0.0, 0.0);
    final tcpPose = BlueprintPose.translate(0.0, 0.0, MechanismHelpers.round3(tcpZ));

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("mount", "machinekit.mount", mountPose, [
        "isoPcd" => Number(50.0, Length.DIMENSION),
        "boltCount" => Number(4.0, ""),
        "boltSize" => Text("M6")
      ]),
      BlueprintPort.datum("tcp", "machinekit.tcp", tcpPose, [
        "openingMm" => Number(opening, Length.DIMENSION),
        "strokeMm" => Number(stroke, Length.DIMENSION),
        "gripForceN" => Number(gripForceNVal, Force.DIMENSION)
      ]),
      BlueprintPort.datum("power_in", "electrical.power",
        MechanismHelpers.poseFacingNegY(0.0, -bodyD * 0.5, bodyH * 0.5), [
          "active" => Boolean(params.actuation == "electric"),
          "voltage" => Number(BUS_VOLTAGE.toVolts(), Voltage.DIMENSION)
        ]),
      BlueprintPort.datum("air_in", "fluid.pneumatic",
        MechanismHelpers.poseFacingPosY(0.0, bodyD * 0.5, bodyH * 0.5), [
          "active" => Boolean(params.actuation == "pneumatic"),
          "nominalPressureKpa" => Number(NOMINAL_AIR_PRESSURE.toKpa(), Pressure.DIMENSION)
        ])
    ];

    final mountBoltFace = BoltedFaceFacet.clamped("mount", mountPose,
      BoltedFaceFacet.boltCircleHoles(Length.mm(50.0), 4, Angle.deg(45.0)), Length.mm(6.6), Length.mm(10.0), {
        size: "M6",
        portName: "mount"
      });

    final facets:Array<BlueprintFacet> = [mountBoltFace.toFacet()];
    if (params.actuation == "pneumatic") {
      final pistonArea = requiredPistonArea(gripForce, NOMINAL_AIR_PRESSURE);
      facets.push(PneumaticFacet.vacuumActuator("air_in").toFacet());
      facets.push(BlueprintFacet("machinekit.pneumatic-spec", [
        "inletPort" => Text("air_in"),
        "nominalPressureKpa" => Number(NOMINAL_AIR_PRESSURE.toKpa(), Pressure.DIMENSION),
        "requiredPistonAreaMm2" => Number(MechanismHelpers.round3(pistonArea.toMm2()), Area.DIMENSION),
        "gripForceN" => Number(gripForceNVal, Force.DIMENSION)
      ]));
    } else {
      final power = actuatorPower(gripForce);
      final ratedSpeed = AngularVelocity.rpm(1500.0);
      final maxSpeed = AngularVelocity.rpm(3000.0);
      final ratedTorque:Torque = power / ratedSpeed;
      final peakTorque = ratedTorque * 2.0;
      final ratedCurrent:Current = power / BUS_VOLTAGE;
      facets.push(MotorDriveFacet('egrip-${Math.round(stroke)}mm', power, ratedTorque, peakTorque, ratedSpeed,
        maxSpeed, true, "IP40", BUS_VOLTAGE, ratedCurrent, "tcp", "mount").toFacet());
    }

    final actCode = params.actuation == "pneumatic" ? "PNE" : "ELC";
    final sku = 'MK-GRP-$actCode-${Math.round(stroke)}MM-${Math.round(gripForceNVal)}N';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem(sku,
        'Parallel 2-Jaw ${params.actuation} Gripper (${Math.round(stroke)}mm stroke, ${Math.round(gripForceNVal)}N)',
        1),
      MechanismHelpers.bomItem('MK-JAW-${Math.round(jawLen)}', 'Machined Parallel Finger Jaw Pair', 2)
    ];

    facets.push(BlueprintFacet("machinekit.gripper-spec", [
      "strokeMm" => Number(stroke, Length.DIMENSION),
      "openingMm" => Number(opening, Length.DIMENSION),
      "gripForceN" => Number(gripForceNVal, Force.DIMENSION),
      "actuation" => Text(params.actuation),
      "jawCenterOffsetMm" => Number(MechanismHelpers.round3(jawCenterX), Length.DIMENSION),
      "tcpZMm" => Number(MechanismHelpers.round3(tcpZ), Length.DIMENSION)
    ]));
    facets.push(BlueprintFacet("materialkit.material", [
      "id" => Text("aluminum-7075"),
      "jaws" => Text("steel-4140")
    ]));
    for (f in MechanismHelpers.purchasingAndBomFacets(sku,
      'Parallel 2-Jaw ${params.actuation} Gripper (${Math.round(stroke)}mm, ${Math.round(gripForceNVal)}N)',
      "buy", "MachineKit EOAT", mass, bomItems)) {
      facets.push(f);
    }

    final findings = describe(inputs, _host).findings;
    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }
}

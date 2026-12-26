package machinekit.mechanisms;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import machinekit.facets.BoltedFaceFacet;
import machinekit.facets.MotorDriveFacet;
import machinekit.mechanisms.MechanismHelpers.PoseFrame;
import std.expression.Value;
import std.json.Json;
import std.units.Angle;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Torque;
import std.units.Voltage;

/** Single-source parameter struct for the 6-axis industrial / collaborative robot arm blueprint. */
struct RobotArmParams {
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 400.0, max: 2200.0) @:Doc(text: "Nominal spherical reach")
  public final reachMm:Float = 850.0;
  @:Quantity(dimension: "mass", unit: "kg") @:Range(min: 1.0, max: 80.0) @:Doc(text: "Rated wrist payload")
  public final payloadKg:Float = 5.0;
  @:Choice(values: "serial,cobot") @:Doc(text: "Robot arm class")
  public final armClass:String = "cobot";
  @:Doc(text: "Ceiling-mounted inverted installation")
  public final inverted:Bool = false;
  @:Quantity(dimension: "angle", unit: "deg") @:Range(min: -180.0, max: 180.0) @:Doc(text: "Joint 1 base yaw angle")
  public final j1Deg:Float = 0.0;
  @:Quantity(dimension: "angle", unit: "deg") @:Range(min: -135.0, max: 135.0) @:Doc(text: "Joint 2 shoulder pitch")
  public final j2Deg:Float = -20.0;
  @:Quantity(dimension: "angle", unit: "deg") @:Range(min: -155.0, max: 155.0) @:Doc(text: "Joint 3 elbow pitch")
  public final j3Deg:Float = 65.0;
  @:Quantity(dimension: "angle", unit: "deg") @:Range(min: -180.0, max: 180.0) @:Doc(text: "Joint 4 forearm roll")
  public final j4Deg:Float = 0.0;
  @:Quantity(dimension: "angle", unit: "deg") @:Range(min: -135.0, max: 135.0) @:Doc(text: "Joint 5 wrist pitch")
  public final j5Deg:Float = 45.0;
  @:Quantity(dimension: "angle", unit: "deg") @:Range(min: -360.0, max: 360.0) @:Doc(text: "Joint 6 flange roll")
  public final j6Deg:Float = 0.0;
}

/** ISO 9409-1 tool flange bolt-circle specification. */
struct IsoFlangeSpec {
  public final pcd:Length;
  public final boltCount:Int;
  public final boltSize:String;
  public final holeDiameter:Length;
}

/** Computed link geometry and forward-kinematics frames for a 6-axis robot arm. */
struct RobotArmKinematics {
  public final baseH:Float;
  public final shoulderZ:Float;
  public final upperLen:Float;
  public final forearmLen:Float;
  public final forearmSplit:Float;
  public final wristLen:Float;
  public final flangeH:Float;
  public final rBase:Float;
  public final rTurret:Float;
  public final rJ2:Float;
  public final rUpper:Float;
  public final rJ3:Float;
  public final rForearm:Float;
  public final rW4:Float;
  public final rJ5:Float;
  public final rW6:Float;
  public final rFlange:Float;
  public final baseFrame:PoseFrame;
  public final shoulderFrame:PoseFrame;
  public final upperFrame:PoseFrame;
  public final elbowFrame:PoseFrame;
  public final forearmRollFrame:PoseFrame;
  public final wristFrame:PoseFrame;
  public final flangeFrame:PoseFrame;
}

/**
 * Pure-data ADR-006 6-axis robot arm blueprint (`machinekit:robot-arm`).
 *
 * Emits a strictly non-overlapping kinematic link chain (`base_pedestal`, `shoulder_turret`,
 * `shoulder_drum`, `upper_arm`, `elbow_drum`, `forearm`, `wrist_roll`, `wrist_drum`,
 * `wrist_collar`, `tool_flange`), flips cleanly when `inverted == true`, computes exact analytical
 * forward kinematics for the `flange` `DatumFrame` port from `j1Deg..j6Deg` + `reachMm`, and
 * attaches `MotorDriveFacet`, ISO 9409-1 `BoltedFaceFacet`s, and BOM items.
 */
class RobotArmBlueprint {
  public static inline final ID = "machinekit:robot-arm";
  public static inline final LABEL = "6-Axis Robot Arm";
  public static inline final DEFAULT_VERSION = "1";

  static inline final GRAVITY_MPS2:Float = 9.80665;

  public static function armClasses():Array<String> return ["serial", "cobot"];

  /** Estimated arm self-mass (kg) scaled from reach, payload, and construction class. */
  public static function estimatedMass(reach:Length, payload:Mass, armClass:String):Mass {
    final reachM = reach.toM();
    final classFactor = armClass == "serial" ? 1.45 : 1.0;
    final kg = (10.0 + payload.toKg() * 2.4 + reachM * reachM * 12.0) * classFactor;
    return Mass.kg(MechanismHelpers.round3(kg));
  }

  /** Rated shoulder-equivalent continuous torque from payload + distributed arm mass over reach. */
  public static function ratedJointTorque(reach:Length, payload:Mass, armClass:String):Torque {
    final armMass = estimatedMass(reach, payload, armClass);
    final payloadForce = Force.n(payload.toKg() * GRAVITY_MPS2);
    final armForce = Force.n(armMass.toKg() * 0.35 * GRAVITY_MPS2);
    return Torque.fromLever(payloadForce, reach) + Torque.fromLever(armForce, reach * 0.45);
  }

  /** Continuous electrical/mechanical drive power rating for the arm joint pack. */
  public static function ratedDrivePower(reach:Length, payload:Mass, armClass:String):Power {
    final torque = ratedJointTorque(reach, payload, armClass);
    final ratedSpeed = armClass == "serial" ? AngularVelocity.rpm(36.0) : AngularVelocity.rpm(24.0);
    return torque * ratedSpeed;
  }

  /** ISO 9409-1 flange bolt-circle specification (`pcd`, `boltCount`, `boltSize`, `holeDiameter`). */
  public static function isoFlangeSpec(payload:Mass):IsoFlangeSpec {
    final kg = payload.toKg();
    if (kg <= 10.0) {
      return new IsoFlangeSpec(Length.mm(50.0), 4, "M6", Length.mm(6.6));
    }
    if (kg <= 25.0) {
      return new IsoFlangeSpec(Length.mm(63.0), 4, "M6", Length.mm(6.6));
    }
    return new IsoFlangeSpec(Length.mm(80.0), 6, "M8", Length.mm(9.0));
  }

  /** Compute exact link geometry and analytical 6-DOF forward kinematics. */
  public static function forwardKinematics(params:RobotArmParams):RobotArmKinematics {
    final reach = params.reachMm;
    final baseH = MechanismHelpers.clamp(reach * 0.09, 55.0, 140.0);
    final shoulderZ = MechanismHelpers.clamp(reach * 0.22, 135.0, 320.0);
    final upperLen = reach * 0.48;
    final forearmLen = reach * 0.40;
    final wristLen = reach * 0.12;
    final flangeH = MechanismHelpers.clamp(wristLen * 0.22, 10.0, 22.0);

    final scale = MechanismHelpers.clamp(0.75 + 0.015 * params.payloadKg + (params.armClass == "serial" ? 0.15 : 0.0),
      0.75, 1.85);
    final rBase = MechanismHelpers.clamp(72.0 * scale, 58.0, 175.0);
    final rTurret = rBase * 0.76;
    final maxJ2FromShoulder = (shoulderZ - baseH) * 0.44;
    final maxJ2FromUpper = upperLen * 0.18;
    final rJ2 = MechanismHelpers.clamp(44.0 * scale, 22.0, Math.min(maxJ2FromShoulder, maxJ2FromUpper));
    final rUpper = rJ2 * 0.72;
    final rJ3 = Math.min(rJ2 * 0.84, forearmLen * 0.16);
    final rForearm = rJ3 * 0.72;
    final rW4 = rForearm * 0.88;
    final maxJ5FromWrist = (wristLen - flangeH - 6.0) * 0.55;
    final rJ5 = MechanismHelpers.clamp(rJ3 * 0.74, 14.0, Math.min(maxJ5FromWrist, forearmLen * 0.15));
    final rW6 = rJ5 * 0.74;
    final iso = isoFlangeSpec(Mass.kg(params.payloadKg));
    final rFlange = Math.max(iso.pcd.toMm() * 0.5 + 11.0, rW6 * 1.08);
    final forearmSplit = rJ3 + (forearmLen - rJ3 - rJ5) * 0.55;

    final baseFrame = params.inverted ? PoseFrame.identity().rotateLocalX(Angle.deg(180.0)) : PoseFrame.identity();
    final shoulderFrame = baseFrame.translateLocal(0.0, 0.0, shoulderZ).rotateLocalZ(Angle.deg(params.j1Deg));
    final upperFrame = shoulderFrame.rotateLocalY(Angle.deg(params.j2Deg));
    final elbowFrame = upperFrame.translateLocal(0.0, 0.0, upperLen).rotateLocalY(Angle.deg(params.j3Deg));
    final forearmRollFrame = elbowFrame.translateLocal(0.0, 0.0, forearmSplit).rotateLocalZ(Angle.deg(params.j4Deg));
    final wristPrePitch = elbowFrame.translateLocal(0.0, 0.0, forearmLen).rotateLocalZ(Angle.deg(params.j4Deg));
    final wristFrame = wristPrePitch.rotateLocalY(Angle.deg(params.j5Deg));
    final flangeFrame = wristFrame.translateLocal(0.0, 0.0, wristLen).rotateLocalZ(Angle.deg(params.j6Deg));

    return new RobotArmKinematics(baseH, shoulderZ, upperLen, forearmLen, forearmSplit, wristLen, flangeH, rBase,
      rTurret, rJ2, rUpper, rJ3, rForearm, rW4, rJ5, rW6, rFlange, baseFrame, shoulderFrame, upperFrame, elbowFrame,
      forearmRollFrame, wristFrame, flangeFrame);
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<RobotArmParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid RobotArmParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Code, inputs, [], (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final armClass = MechanismHelpers.readText(inputs, "armClass", "cobot");
    final reachMm = MechanismHelpers.readNumber(inputs, "reachMm", 850.0);
    final payloadKg = MechanismHelpers.readNumber(inputs, "payloadKg", 5.0);

    final isCobot = armClass == "cobot";
    final minReach = isCobot ? 400.0 : 500.0;
    final maxReach = isCobot ? 1500.0 : 2200.0;
    final maxPayload = isCobot ? 25.0 : 80.0;

    final controls:Map<String, FieldControl> = [
      "armClass" => new FieldControl(new ParameterHints(armClasses(), null, null, false), true, true, Text("cobot")),
      "reachMm" => new FieldControl(new ParameterHints([], minReach, maxReach, false), true, true,
        Number(isCobot ? 850.0 : 1200.0, Length.DIMENSION)),
      "payloadKg" => new FieldControl(new ParameterHints([], 1.0, maxPayload, false), true, true,
        Number(isCobot ? 5.0 : 12.0, Mass.DIMENSION))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (!armClasses().contains(armClass)) {
      findings.push(new ComponentDiagnostic("robot-arm.class.unknown", "armClass",
        'Unknown robot arm class "$armClass"', Error));
    }
    if (isCobot && payloadKg > 20.0) {
      findings.push(new ComponentDiagnostic("robot-arm.cobot.high-payload", "payloadKg",
        'Cobot payload ${payloadKg} kg approaches ISO/TS 15066 collaborative force envelope', Warning));
    }
    if (reachMm > 1400.0 && payloadKg > 40.0) {
      findings.push(new ComponentDiagnostic("robot-arm.moment.heavy-floor", "payloadKg",
        'High static base moment (${MechanismHelpers.round3(ratedJointTorque(Length.mm(reachMm), Mass.kg(payloadKg), armClass).toNm())} Nm): verify floor anchors',
        Warning));
    }
    return new InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<RobotArmParams>(json).mapErr(e -> 'Invalid robot arm parameters: $e');
    if (!armClasses().contains(params.armClass)) {
      return Err('Unknown robot arm class "${params.armClass}"');
    }

    final kin = forwardKinematics(params);
    final wJ2 = kin.rJ2 * 2.1;
    final wJ3 = kin.rJ3 * 2.1;
    final wJ5 = kin.rJ5 * 2.1;

    // Non-overlapping kinematic link chain: each joint drum is separated from incoming/outgoing
    // links by exact half-space planes at radius rJ2, rJ3, rJ5.
    final features:Array<BlueprintFeature> = [
      MechanismHelpers.cylinderFeature("base_pedestal", kin.rBase * 2.0, kin.baseH, kin.baseFrame.origin.x,
        kin.baseFrame.origin.y, kin.baseFrame.origin.z, kin.baseFrame.az.x, kin.baseFrame.az.y, kin.baseFrame.az.z,
        0.0),
      MechanismHelpers.cylinderFeature("shoulder_turret", kin.rTurret * 2.0, (kin.shoulderZ - kin.rJ2) - kin.baseH,
        kin.baseFrame.origin.x, kin.baseFrame.origin.y, kin.baseFrame.origin.z, kin.baseFrame.az.x,
        kin.baseFrame.az.y, kin.baseFrame.az.z, kin.baseH),
      MechanismHelpers.cylinderFeature("shoulder_drum", kin.rJ2 * 2.0, wJ2, kin.shoulderFrame.origin.x,
        kin.shoulderFrame.origin.y, kin.shoulderFrame.origin.z, kin.shoulderFrame.ay.x, kin.shoulderFrame.ay.y,
        kin.shoulderFrame.ay.z, -wJ2 * 0.5),
      MechanismHelpers.cylinderFeature("upper_arm", kin.rUpper * 2.0, kin.upperLen - kin.rJ2 - kin.rJ3,
        kin.upperFrame.origin.x, kin.upperFrame.origin.y, kin.upperFrame.origin.z, kin.upperFrame.az.x,
        kin.upperFrame.az.y, kin.upperFrame.az.z, kin.rJ2),
      MechanismHelpers.cylinderFeature("elbow_drum", kin.rJ3 * 2.0, wJ3, kin.elbowFrame.origin.x,
        kin.elbowFrame.origin.y, kin.elbowFrame.origin.z, kin.elbowFrame.ay.x, kin.elbowFrame.ay.y,
        kin.elbowFrame.ay.z, -wJ3 * 0.5),
      MechanismHelpers.cylinderFeature("forearm", kin.rForearm * 2.0, kin.forearmSplit - kin.rJ3,
        kin.elbowFrame.origin.x, kin.elbowFrame.origin.y, kin.elbowFrame.origin.z, kin.elbowFrame.az.x,
        kin.elbowFrame.az.y, kin.elbowFrame.az.z, kin.rJ3),
      MechanismHelpers.cylinderFeature("wrist_roll", kin.rW4 * 2.0,
        (kin.forearmLen - kin.forearmSplit) - kin.rJ5, kin.forearmRollFrame.origin.x, kin.forearmRollFrame.origin.y,
        kin.forearmRollFrame.origin.z, kin.forearmRollFrame.az.x, kin.forearmRollFrame.az.y,
        kin.forearmRollFrame.az.z, 0.0),
      MechanismHelpers.cylinderFeature("wrist_drum", kin.rJ5 * 2.0, wJ5, kin.wristFrame.origin.x,
        kin.wristFrame.origin.y, kin.wristFrame.origin.z, kin.forearmRollFrame.ay.x, kin.forearmRollFrame.ay.y,
        kin.forearmRollFrame.ay.z, -wJ5 * 0.5),
      MechanismHelpers.cylinderFeature("wrist_collar", kin.rW6 * 2.0, kin.wristLen - kin.flangeH - kin.rJ5,
        kin.wristFrame.origin.x, kin.wristFrame.origin.y, kin.wristFrame.origin.z, kin.wristFrame.az.x,
        kin.wristFrame.az.y, kin.wristFrame.az.z, kin.rJ5),
      MechanismHelpers.cylinderFeature("tool_flange", kin.rFlange * 2.0, kin.flangeH, kin.wristFrame.origin.x,
        kin.wristFrame.origin.y, kin.wristFrame.origin.z, kin.wristFrame.az.x, kin.wristFrame.az.y,
        kin.wristFrame.az.z, kin.wristLen - kin.flangeH)
    ];

    final reach = Length.mm(params.reachMm);
    final payload = Mass.kg(params.payloadKg);
    final iso = isoFlangeSpec(payload);
    final mass = estimatedMass(reach, payload, params.armClass);
    final ratedTorque = ratedJointTorque(reach, payload, params.armClass);
    final peakTorque = ratedTorque * 2.5;
    final ratedSpeed = params.armClass == "serial" ? AngularVelocity.rpm(36.0) : AngularVelocity.rpm(24.0);
    final maxSpeed = ratedSpeed * 1.5;
    final drivePower = ratedDrivePower(reach, payload, params.armClass);
    final busVoltage = params.armClass == "serial" ? Voltage.volts(400.0) : Voltage.volts(48.0);
    final ratedCurrent:Current = drivePower / busVoltage;

    final basePose = kin.baseFrame.toBlueprintPose();
    final flangePose = kin.flangeFrame.toBlueprintPose();

    final toolIoMidZ = kin.rJ5 + (kin.wristLen - kin.flangeH - kin.rJ5) * 0.5;
    final toolIoFrame = kin.wristFrame.translateLocal(kin.rW6, 0.0, toolIoMidZ).rotateLocalY(Angle.deg(90.0));
    final powerInFrame = kin.baseFrame.translateLocal(-kin.rBase, 0.0, kin.baseH * 0.5)
      .rotateLocalY(Angle.deg(-90.0));

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("base_mount", "machinekit.mount", basePose, [
        "baseDiameter" => Number(MechanismHelpers.round3(kin.rBase * 2.0), Length.DIMENSION),
        "inverted" => Boolean(params.inverted)
      ]),
      BlueprintPort.datum("flange", "machinekit.robot-flange", flangePose, [
        "isoPcd" => Number(iso.pcd.toMm(), Length.DIMENSION),
        "boltCount" => Number(iso.boltCount * 1.0, ""),
        "boltSize" => Text(iso.boltSize),
        "payloadKg" => Number(params.payloadKg, Mass.DIMENSION),
        "reachMm" => Number(params.reachMm, Length.DIMENSION)
      ]),
      BlueprintPort.datum("tool_io", "electrical.io", toolIoFrame.toBlueprintPose(), [
        "connector" => Text("M8-8pin"),
        "voltage" => Number(24.0, Voltage.DIMENSION)
      ]),
      BlueprintPort.datum("power_in", "electrical.power", powerInFrame.toBlueprintPose(), [
        "voltage" => Number(busVoltage.toVolts(), Voltage.DIMENSION),
        "power" => Number(MechanismHelpers.round3(drivePower.toWatts()), Power.DIMENSION),
        "ratedCurrent" => Number(MechanismHelpers.round3(ratedCurrent.toAmps()), Current.DIMENSION)
      ])
    ];

    final baseBoltPcd = Length.mm(MechanismHelpers.round3(kin.rBase * 1.65));
    final baseBoltFace = BoltedFaceFacet.clamped("base_mount", basePose,
      BoltedFaceFacet.boltCircleHoles(baseBoltPcd, 4, Angle.deg(45.0)), Length.mm(11.0), Length.mm(18.0), "M10", null,
      true, true, null, "base_mount");
    final flangeBoltFace = BoltedFaceFacet.tapped("flange", flangePose,
      BoltedFaceFacet.boltCircleHoles(iso.pcd, iso.boltCount, Angle.deg(45.0)), iso.boltSize, Length.mm(10.0),
      Length.mm(kin.flangeH), false, Steel, true, "flange");
    final motorFacet = new MotorDriveFacet('robot-${params.armClass}-6dof', drivePower, ratedTorque, peakTorque,
      ratedSpeed, maxSpeed, true, params.armClass == "serial" ? "IP67" : "IP54", busVoltage, ratedCurrent, "flange",
      "base_mount");

    final classCode = params.armClass == "serial" ? "SER" : "COB";
    final mountCode = params.inverted ? "INV" : "FLR";
    final sku = 'MK-ARM-$classCode-${Math.round(params.reachMm)}-${Math.round(params.payloadKg)}KG-$mountCode';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem(sku,
        '6-Axis ${params.armClass} Robot Arm (${Math.round(params.reachMm)}mm reach, ${params.payloadKg}kg)', 1),
      MechanismHelpers.bomItem('MK-FLG-ISO9409-${Math.round(iso.pcd.toMm())}',
        'ISO 9409-1 Tool Flange (${iso.boltCount}x${iso.boltSize} on ${iso.pcd.toMm()}mm PCD)', 1),
      MechanismHelpers.bomItem('MK-HARNESS-${Math.round(params.reachMm)}', 'Internal 6-Axis Dress Pack Harness', 1)
    ];

    final facets:Array<BlueprintFacet> = [
      motorFacet.toFacet(),
      baseBoltFace.toFacet(),
      flangeBoltFace.toFacet(),
      new BlueprintFacet("machinekit.robot-kinematics", [
        "armClass" => Text(params.armClass),
        "reachMm" => Number(params.reachMm, Length.DIMENSION),
        "payloadKg" => Number(params.payloadKg, Mass.DIMENSION),
        "inverted" => Boolean(params.inverted),
        "upperLenMm" => Number(MechanismHelpers.round3(kin.upperLen), Length.DIMENSION),
        "forearmLenMm" => Number(MechanismHelpers.round3(kin.forearmLen), Length.DIMENSION),
        "wristLenMm" => Number(MechanismHelpers.round3(kin.wristLen), Length.DIMENSION),
        "flangeX" => Number(flangePose.ox, Length.DIMENSION),
        "flangeY" => Number(flangePose.oy, Length.DIMENSION),
        "flangeZ" => Number(flangePose.oz, Length.DIMENSION)
      ]),
      new BlueprintFacet("materialkit.material", [
        "id" => Text(params.armClass == "serial" ? "cast-aluminum-a356" : "aluminum-6061"),
        "flange" => Text("steel-4140")
      ])
    ].concat(MechanismHelpers.purchasingAndBomFacets(sku,
      '6-Axis ${params.armClass} Robot Arm (${Math.round(params.reachMm)}mm / ${params.payloadKg}kg)', "buy",
      "MachineKit Robotics", mass, bomItems));

    final findings = describe(inputs, _host).findings;
    return Ok(new Blueprint(ID, version, FeatureGraph(features), ports, facets, findings));
  }
}

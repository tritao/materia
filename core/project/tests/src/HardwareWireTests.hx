import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyJointStop;
import materia.hardware.ActuatorDriveSpec;
import materia.hardware.ContactSurfaceSpec;
import materia.hardware.CylinderDriveSpec;
import materia.hardware.ElasticSpecs;
import materia.hardware.EncoderSpec;
import materia.hardware.HardwareAssumption.QuantityAssumption;
import materia.hardware.JointLimitSpecs;
import materia.hardware.JointSwitchSpec;
import materia.hardware.MotorBrakeSpec;
import materia.hardware.ProcessVelocityDriveSpec;
import materia.project.SceneContactFilter;
import materia.project.SceneContactSurface;
import materia.spatial.Degrees;
import materia.spatial.Metres;
import materia.spatial.Millimetres;
import materia.spatial.Radians;
import std.expression.Units;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.HxonPath;
import std.schema.Schema;
import std.wire.JsonWire;
import std.wire.MessagePack;

@:wire
private typedef SpatialUnitsWireRecord = {
  @:id(1) var span:Metres;
  @:id(2) var thickness:Millimetres;
  @:id(3) var heading:Radians;
  @:id(4) var sweep:Degrees;
  @:id(5) @:optional var clearance:Null<Millimetres>;
}

private struct SpatialUnitsHxonBlock {
  public final header:BlockHeader;
  public final span:Metres;
  public final heading:Radians;
  public final clearance:Null<Millimetres>;
}

/** Round-trip and wire-tag verification for all canonical materia.hardware @:wire specs. */
class HardwareWireTests {
  static var assertions:Int = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  public static function run():Void {
    assertions = 0;

    // 1. QuantityAssumption
    final assumption:QuantityAssumption = {quantity: "stiffness", label: "belt stiffness"};
    final assumptionJson = JsonWire.encode(assumption);
    final assumptionDec = JsonWire.decode<QuantityAssumption>(assumptionJson).unwrap();
    final assumptionBin = MessagePack.decode<QuantityAssumption>(MessagePack.encode(assumption)).unwrap();
    check(assumptionDec.quantity == "stiffness" && assumptionBin.label == "belt stiffness",
      "QuantityAssumption round-trips JSON and MessagePack");
    check(assumptionJson.contains('"1:quantity"') && assumptionJson.contains('"2:label"'),
      "QuantityAssumption preserves v13 field tags");

    // 2. MotorBrakeSpec & JointBrakeSpec
    final brake:AssemblyMotorBrake = {
      id: "z-brake",
      releaseChannel: "brake.release",
      releasedSensor: "brake.released",
      holdingEffort: 4.5,
      releaseDelay: 0.05,
      applicationDelay: 0.03,
      releaseTimeoutMs: 250,
      feedbackMaxAgeMs: 30
    };
    final brakeJson = JsonWire.encode(brake);
    final brakeBin = MessagePack.decode<MotorBrakeSpec>(MessagePack.encode(brake)).unwrap();
    check(JsonWire.encode(brakeBin) == brakeJson, "MotorBrakeSpec round-trips byte-for-byte");
    final jointBrake:JointBrakeSpec = {joint: "z-motor", brake: brake};
    final jointBrakeDec = JsonWire.decode<JointBrakeSpec>(JsonWire.encode(jointBrake)).unwrap();
    final jointBrakeBin = MessagePack.decode<JointBrakeSpec>(MessagePack.encode(jointBrake)).unwrap();
    check(jointBrakeDec.joint == "z-motor" && jointBrakeBin.brake.releaseTimeoutMs == 250,
      "JointBrakeSpec round-trips JSON and MessagePack");

    // 3. ProcessVelocityDriveSpec
    final pvd:AssemblyProcessVelocityDrive = {
      speedChannel: "spindle.rpm",
      directionChannel: "spindle.dir",
      radiansPerSpeedUnit: Math.PI / 30.0
    };
    final pvdJson = JsonWire.encode(pvd);
    final pvdBin = MessagePack.decode<ProcessVelocityDriveSpec>(MessagePack.encode(pvd)).unwrap();
    check(JsonWire.encode(pvdBin) == pvdJson, "ProcessVelocityDriveSpec round-trips byte-for-byte");

    // 4. CylinderDriveSpec & ActuatorDriveSpec
    final pneumatic:AssemblyCylinderDrive = {
      bore: 0.032,
      rod: 0.012,
      stroke: 0.1,
      pressurePa: 6e5,
      channelA: "valve/a",
      channelB: "valve/b",
      extendSign: 1.0,
      control: AssemblyCylinderControl.Pneumatic(0.2, true, true),
      supply: "air"
    };
    final hydraulic:CylinderDriveSpec = {
      bore: 0.16,
      rod: 0.1,
      stroke: 0.1,
      pressurePa: 1e7,
      channelA: "hyd/a",
      channelB: "hyd/b",
      extendSign: -1.0,
      control: CylinderControlSpec.Hydraulic(0.08, 0.008, 0.07, 0.0685),
      supply: "oil"
    };
    final drives:Array<ActuatorDriveSpec> = [
      ActuatorDriveSpec.Stepper({
        fullStepsPerRevolution: 200.0,
        rotorInertia: 3e-5,
        holdingTorque: 1.26,
        curve: [0.0, 1.26, 400.0, 0.315]
      }),
      ActuatorDriveSpec.Servo({
        ratedTorque: 0.64,
        peakTorque: 1.9,
        ratedSpeed: 314.0,
        maxSpeed: 500.0,
        rotorInertia: 2e-5,
        encoderCounts: 4096.0,
        curve: [0.0, 1.9, 314.0, 1.9, 500.0, 0.64]
      }),
      ActuatorDriveSpec.Cylinder(pneumatic, null),
      ActuatorDriveSpec.Cylinder(hydraulic, -0.025)
    ];
    for (drive in drives) {
      final json = JsonWire.encode(drive);
      final fromJson = JsonWire.decode<ActuatorDriveSpec>(json).unwrap();
      final fromBin = MessagePack.decode<ActuatorDriveSpec>(MessagePack.encode(drive)).unwrap();
      check(JsonWire.encode(fromJson) == json && JsonWire.encode(fromBin) == json,
        "ActuatorDriveSpec variant round-trips byte-for-byte");
    }

    // 5. EncoderSpec & AssemblyEncoderSpec
    final enc:EncoderSpec = {
      id: "enc-x",
      joint: "x",
      kind: EncoderKindWire.Absolute,
      countsPerUnit: 100000.0,
      index: true
    };
    final encJson = JsonWire.encode(enc);
    final encBin = MessagePack.decode<EncoderSpec>(MessagePack.encode(enc)).unwrap();
    check(JsonWire.encode(encBin) == encJson, "EncoderSpec round-trips byte-for-byte");

    // 6. ElasticSpecs
    final net:AssemblyElasticNetwork = {
      id: "corexy",
      couplings: ["c1", "c2"],
      spans: [{stiffness: 120000.0, terms: [{joint: "x", coefficient: 1.0}, {joint: "m1", coefficient: -0.02}]}],
      assumptions: [assumption],
      clearances: [{joint: "m1", allowance: 0.001}]
    };
    final netJson = JsonWire.encode(net);
    final netBin = MessagePack.decode<ElasticNetworkSpec>(MessagePack.encode(net)).unwrap();
    check(JsonWire.encode(netBin) == netJson, "ElasticNetworkSpec round-trips byte-for-byte");
    final spring:AssemblyComplianceSpring = {compliance: 1e-5, coordinates: [{joint: "x", coefficient: 2e-6}]};
    final springJson = JsonWire.encode(spring);
    final springBin = MessagePack.decode<ComplianceSpringSpec>(MessagePack.encode(spring)).unwrap();
    check(JsonWire.encode(springBin) == springJson, "ComplianceSpringSpec round-trips byte-for-byte");

    // 7. JointSwitchSpec & AssemblySwitchSpec
    final sw:JointSwitchSpec = {
      id: "x-home",
      joint: "x",
      frameId: "frame/x-home",
      role: SwitchRole.Home,
      side: -1,
      trip: 0.0,
      hysteresis: 0.0005,
      repeatability: 0.0001,
      seed: 7,
      driveJoint: "m1",
      homeAfter: ["z"],
      limitOnceReferenced: true
    };
    final swJson = JsonWire.encode(sw);
    final swBin = MessagePack.decode<JointSwitchSpec>(MessagePack.encode(sw)).unwrap();
    check(JsonWire.encode(swBin) == swJson && swJson.contains('"15:limitOnceReferenced"'),
      "JointSwitchSpec round-trips with @:id(15) limitOnceReferenced");

    // 8. JointLimitSpecs
    final stop:AssemblyJointStop = {timeConstantSec: 0.004, dampingRatio: 1.0};
    check(JsonWire.encode(MessagePack.decode<JointStopSpec>(MessagePack.encode(stop)).unwrap())
      == JsonWire.encode(stop),
      "JointStopSpec round-trips byte-for-byte");
    final limits:JointLimitsSpec = {
      lower: -0.5,
      upper: 0.5,
      velocity: 1.2,
      effort: 80.0,
      maxAcceleration: 4.0,
      jerk: {maximum: 40.0, source: "datasheet"},
      assumptions: [assumption],
      velocityLimiter: "driver step input",
      rackingTolerance: 0.002,
      overtravel: 0.005
    };
    final limitsJson = JsonWire.encode(limits);
    final limitsBin = MessagePack.decode<JointLimitsSpec>(MessagePack.encode(limits)).unwrap();
    check(JsonWire.encode(limitsBin) == limitsJson, "JointLimitsSpec round-trips byte-for-byte");

    // 9. ContactSurfaceSpec & SurfaceResponseSpec
    final surface:SceneContactSurface = {
      friction: [0.7, 0.01, 0.001],
      frictionDimensions: 4,
      contactTimeConstant: 0.002,
      contactDampingRatio: 1.0,
      filter: SceneContactFilter.PairsAndEnvironment
    };
    final surfaceJson = JsonWire.encode(surface);
    final surfaceBin = MessagePack.decode<ContactSurfaceSpec>(MessagePack.encode(surface)).unwrap();
    check(JsonWire.encode(surfaceBin) == surfaceJson, "ContactSurfaceSpec round-trips byte-for-byte");
    final resp:SurfaceResponseSpec = {
      friction: [0.5, 0.0, 0.0],
      frictionDimensions: 3,
      contactTimeConstant: 0.0,
      contactDampingRatio: 0.0
    };
    final respJson = JsonWire.encode(resp);
    final respBin = MessagePack.decode<SurfaceResponseSpec>(MessagePack.encode(resp)).unwrap();
    check(JsonWire.encode(respBin) == respJson, "SurfaceResponseSpec round-trips byte-for-byte");

    // 10. Scalar unit abstracts (Metres, Millimetres, Radians, Degrees) in @:wire and Hxon.bind<T>
    final unitsRec:SpatialUnitsWireRecord = {
      span: Metres.of(1.25),
      thickness: Millimetres.of(12.5),
      heading: Radians.of(Math.PI / 4),
      sweep: Degrees.of(90.0),
      clearance: Millimetres.of(0.5)
    };
    final unitsJson = JsonWire.encode(unitsRec);
    final unitsBin = MessagePack.decode<SpatialUnitsWireRecord>(MessagePack.encode(unitsRec)).unwrap();
    check(JsonWire.encode(unitsBin) == unitsJson, "Scalar unit abstracts round-trip byte-for-byte through @:wire");
    check(Math.abs(unitsBin.span.value - 1.25) < 1e-12
      && Math.abs(unitsBin.thickness.value - 12.5) < 1e-12
      && Math.abs(unitsBin.sweep.value - 90.0) < 1e-12
      && unitsBin.clearance != null
      && Math.abs(unitsBin.clearance.value - 0.5) < 1e-12,
      "Scalar unit abstract values survive MessagePack round-trip");

    final unitSchema =
      Schema.parse('schema "part" {\n  block "part" {\n    labels = 1\n    field "span" { type = "quantity:length" }\n    field "heading" { type = "quantity:angle" }\n    field "clearance" {\n      type = "quantity:length"\n      required = false\n    }\n  }\n}\n')
      .unwrap();
    final boundUnits =
      Hxon.bind<SpatialUnitsHxonBlock>('part "Rail" #a1 {\n  span = 1250mm\n  heading = 90deg\n  clearance = 2mm\n}\n',
      unitSchema,
      Units.si(),
      HxonPath.blockPath).unwrap();
    check(Math.abs(boundUnits.value.span.value - 1.25) < 1e-12
      && Math.abs(boundUnits.value.heading.value - Math.PI / 2) < 1e-12
      && boundUnits.value.clearance != null
      && Math.abs(boundUnits.value.clearance.value - 0.002) < 1e-12,
      "Hxon.bind<T> binds quantity fields directly into Metres/Radians/Millimetres scalar abstracts");

    println('Hardware wire specs passed ($assertions assertions)');
  }
}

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
import spatialkit.Degrees;
import spatialkit.Metres;
import spatialkit.Millimetres;
import spatialkit.Radians;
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
    var assumption:QuantityAssumption = {quantity: "stiffness", label: "belt stiffness"};
    var assumptionJson = JsonWire.encode(assumption);
    var assumptionDec = JsonWire.decode<QuantityAssumption>(assumptionJson).unwrap();
    var assumptionBin = MessagePack.decode<QuantityAssumption>(MessagePack.encode(assumption)).unwrap();
    check(assumptionDec.quantity == "stiffness" && assumptionBin.label == "belt stiffness",
      "QuantityAssumption round-trips JSON and MessagePack");
    check(assumptionJson.indexOf('"1:quantity"') >= 0 && assumptionJson.indexOf('"2:label"') >= 0,
      "QuantityAssumption preserves v13 field tags");

    // 2. MotorBrakeSpec & JointBrakeSpec
    var brake:AssemblyMotorBrake = {
      id: "z-brake",
      releaseChannel: "brake.release",
      releasedSensor: "brake.released",
      holdingEffort: 4.5,
      releaseDelay: 0.05,
      applicationDelay: 0.03,
      releaseTimeoutMs: 250,
      feedbackMaxAgeMs: 30
    };
    var brakeJson = JsonWire.encode(brake);
    var brakeBin = MessagePack.decode<MotorBrakeSpec>(MessagePack.encode(brake)).unwrap();
    check(JsonWire.encode(brakeBin) == brakeJson, "MotorBrakeSpec round-trips byte-for-byte");
    var jointBrake:JointBrakeSpec = {joint: "z-motor", brake: brake};
    var jointBrakeDec = JsonWire.decode<JointBrakeSpec>(JsonWire.encode(jointBrake)).unwrap();
    var jointBrakeBin = MessagePack.decode<JointBrakeSpec>(MessagePack.encode(jointBrake)).unwrap();
    check(jointBrakeDec.joint == "z-motor" && jointBrakeBin.brake.releaseTimeoutMs == 250,
      "JointBrakeSpec round-trips JSON and MessagePack");

    // 3. ProcessVelocityDriveSpec
    var pvd:AssemblyProcessVelocityDrive = {
      speedChannel: "spindle.rpm",
      directionChannel: "spindle.dir",
      radiansPerSpeedUnit: Math.PI / 30.0
    };
    var pvdJson = JsonWire.encode(pvd);
    var pvdBin = MessagePack.decode<ProcessVelocityDriveSpec>(MessagePack.encode(pvd)).unwrap();
    check(JsonWire.encode(pvdBin) == pvdJson, "ProcessVelocityDriveSpec round-trips byte-for-byte");

    // 4. CylinderDriveSpec & ActuatorDriveSpec
    var pneumatic:AssemblyCylinderDrive = {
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
    var hydraulic:CylinderDriveSpec = {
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
    var drives:Array<ActuatorDriveSpec> = [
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
      var json = JsonWire.encode(drive);
      var fromJson = JsonWire.decode<ActuatorDriveSpec>(json).unwrap();
      var fromBin = MessagePack.decode<ActuatorDriveSpec>(MessagePack.encode(drive)).unwrap();
      check(JsonWire.encode(fromJson) == json && JsonWire.encode(fromBin) == json,
        "ActuatorDriveSpec variant round-trips byte-for-byte");
    }

    // 5. EncoderSpec & AssemblyEncoderSpec
    var enc:EncoderSpec = {
      id: "enc-x",
      joint: "x",
      kind: EncoderKindWire.Absolute,
      countsPerUnit: 100000.0,
      index: true
    };
    var encJson = JsonWire.encode(enc);
    var encBin = MessagePack.decode<EncoderSpec>(MessagePack.encode(enc)).unwrap();
    check(JsonWire.encode(encBin) == encJson, "EncoderSpec round-trips byte-for-byte");

    // 6. ElasticSpecs
    var net:AssemblyElasticNetwork = {
      id: "corexy",
      couplings: ["c1", "c2"],
      spans: [{stiffness: 120000.0, terms: [{joint: "x", coefficient: 1.0}, {joint: "m1", coefficient: -0.02}]}],
      assumptions: [assumption],
      clearances: [{joint: "m1", allowance: 0.001}]
    };
    var netJson = JsonWire.encode(net);
    var netBin = MessagePack.decode<ElasticNetworkSpec>(MessagePack.encode(net)).unwrap();
    check(JsonWire.encode(netBin) == netJson, "ElasticNetworkSpec round-trips byte-for-byte");
    var spring:AssemblyComplianceSpring = {compliance: 1e-5, coordinates: [{joint: "x", coefficient: 2e-6}]};
    var springJson = JsonWire.encode(spring);
    var springBin = MessagePack.decode<ComplianceSpringSpec>(MessagePack.encode(spring)).unwrap();
    check(JsonWire.encode(springBin) == springJson, "ComplianceSpringSpec round-trips byte-for-byte");

    // 7. JointSwitchSpec & AssemblySwitchSpec
    var sw:JointSwitchSpec = {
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
    var swJson = JsonWire.encode(sw);
    var swBin = MessagePack.decode<JointSwitchSpec>(MessagePack.encode(sw)).unwrap();
    check(JsonWire.encode(swBin) == swJson && swJson.indexOf('"15:limitOnceReferenced"') >= 0,
      "JointSwitchSpec round-trips with @:id(15) limitOnceReferenced");

    // 8. JointLimitSpecs
    var stop:AssemblyJointStop = {timeConstantSec: 0.004, dampingRatio: 1.0};
    check(JsonWire.encode(MessagePack.decode<JointStopSpec>(MessagePack.encode(stop)).unwrap())
      == JsonWire.encode(stop),
      "JointStopSpec round-trips byte-for-byte");
    var limits:JointLimitsSpec = {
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
    var limitsJson = JsonWire.encode(limits);
    var limitsBin = MessagePack.decode<JointLimitsSpec>(MessagePack.encode(limits)).unwrap();
    check(JsonWire.encode(limitsBin) == limitsJson, "JointLimitsSpec round-trips byte-for-byte");

    // 9. ContactSurfaceSpec & SurfaceResponseSpec
    var surface:SceneContactSurface = {
      friction: [0.7, 0.01, 0.001],
      frictionDimensions: 4,
      contactTimeConstant: 0.002,
      contactDampingRatio: 1.0,
      filter: SceneContactFilter.PairsAndEnvironment
    };
    var surfaceJson = JsonWire.encode(surface);
    var surfaceBin = MessagePack.decode<ContactSurfaceSpec>(MessagePack.encode(surface)).unwrap();
    check(JsonWire.encode(surfaceBin) == surfaceJson, "ContactSurfaceSpec round-trips byte-for-byte");
    var resp:SurfaceResponseSpec = {
      friction: [0.5, 0.0, 0.0],
      frictionDimensions: 3,
      contactTimeConstant: 0.0,
      contactDampingRatio: 0.0
    };
    var respJson = JsonWire.encode(resp);
    var respBin = MessagePack.decode<SurfaceResponseSpec>(MessagePack.encode(resp)).unwrap();
    check(JsonWire.encode(respBin) == respJson, "SurfaceResponseSpec round-trips byte-for-byte");

    // 10. Scalar unit abstracts (Metres, Millimetres, Radians, Degrees) in @:wire and Hxon.bind<T>
    var unitsRec:SpatialUnitsWireRecord = {
      span: Metres.of(1.25),
      thickness: Millimetres.of(12.5),
      heading: Radians.of(Math.PI / 4),
      sweep: Degrees.of(90.0),
      clearance: Millimetres.of(0.5)
    };
    var unitsJson = JsonWire.encode(unitsRec);
    var unitsBin = MessagePack.decode<SpatialUnitsWireRecord>(MessagePack.encode(unitsRec)).unwrap();
    check(JsonWire.encode(unitsBin) == unitsJson, "Scalar unit abstracts round-trip byte-for-byte through @:wire");
    check(Math.abs(unitsBin.span.value - 1.25) < 1e-12
      && Math.abs(unitsBin.thickness.value - 12.5) < 1e-12
      && Math.abs(unitsBin.sweep.value - 90.0) < 1e-12
      && unitsBin.clearance != null
      && Math.abs(unitsBin.clearance.value - 0.5) < 1e-12,
      "Scalar unit abstract values survive MessagePack round-trip");

    var unitSchema =
      Schema.parse('schema "part" {\n  block "part" {\n    labels = 1\n    field "span" { type = "quantity:length" }\n    field "heading" { type = "quantity:angle" }\n    field "clearance" {\n      type = "quantity:length"\n      required = false\n    }\n  }\n}\n')
      .unwrap();
    var boundUnits =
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

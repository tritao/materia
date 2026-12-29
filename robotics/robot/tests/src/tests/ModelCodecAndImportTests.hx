package tests;

import materia.collision.CollisionGeometry;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.RobotCommand;
import materia.robot.material.ForkAxisState;
import materia.robot.material.Forks;
import materia.robot.mobile.Footprint;
import materia.robot.mobile.Twist2;
import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.robot.model.CollisionShape;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.model.Sensor;
import materia.robot.model.Transmission;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotForkConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.robot.recording.RobotRecording;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeConfiguration;
import materia.robot.runtime.RobotRuntimeForkAxisConfiguration;
import materia.robot.runtime.RobotRuntimeForkConfiguration;
import materia.robot.runtime.RobotRuntimeMobileConfiguration;
import materia.robot.simulation.SimulationHarness;
import std.Int64;
import tests.RobotWorldTestSupport.FakeRobot;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.configuredForkliftModel;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.hasDiagnostic;
import tests.RobotWorldTestSupport.jsonArray;
import tests.RobotWorldTestSupport.jsonAsObject;
import tests.RobotWorldTestSupport.jsonObject;
import tests.RobotWorldTestSupport.jsonRemove;
import tests.RobotWorldTestSupport.jsonSet;
import tests.RobotWorldTestSupport.roundTripRecording;
import tests.RobotWorldTestSupport.runSuite;
import tests.RobotWorldTestSupport.throws;

class ModelCodecAndImportTests {
  public static function run():Int {
    return runSuite(() -> {
      testModelDrivenConfiguration();
      testRobotModelCodec();
      testUnifiedCollisionShapes();
      testBrakeModel();
      testEncoders();
      testMjcfWalkerImport();
      testUrdfWalkerImport();
    });
  }

  static function testModelDrivenConfiguration():Void {
    final profile = materia.robot.profile.RobotProfile();
    final model = RobotModel("authored-forklift");
    final base = model.addLink(Link("base", "link/base"));
    final left = model.addLink(Link("left wheel", "link/left-wheel"));
    final right = model.addLink(Link("right wheel", "link/right-wheel"));
    final mast = model.addLink(Link("mast", "link/mast"));
    final tilt = model.addLink(Link("fork carriage", "link/carriage"));
    final spread = model.addLink(Link("forks", "link/forks"));
    function addJoint(id:String, name:String, type:JointType, child:Link, lower:Float, upper:Float):Joint {
      final joint = Joint(name, type, base, child, id);
      joint.limits = JointLimits(lower, upper, 20.0, 100.0);
      return model.addJoint(joint);
    }
    addJoint("joint/left-wheel", "left wheel joint", JointType.Continuous, left, -100.0, 100.0).axis = [0.0, 1.0, 0.0];
    addJoint("joint/right-wheel", "right wheel joint", JointType.Continuous, right, -100.0, 100.0).axis = [
      0.0,
      1.0,
      0.0
    ];
    addJoint("joint/lift", "mast lift", JointType.Prismatic, mast, 0.0, 2.0);
    addJoint("joint/tilt", "fork tilt", JointType.Revolute, tilt, -0.5, 0.7);
    addJoint("joint/spread", "fork spread", JointType.Prismatic, spread, 0.0, 0.8);
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      1.2,
      1.5,
      0.8,
      1.0,
      2.2,
      1.1);
    profile.forkMechanism = RobotForkConfiguration("joint/lift", 1000.0, 600.0, 1.8, "joint/tilt", "joint/spread");

    final blueprint = RobotRuntimeCompiler.compile(model, profile);
    final runtimeConfiguration:Null<RobotRuntimeConfiguration> = blueprint.configuration;
    check(runtimeConfiguration != null, "runtime compilation preserves authored mobile and fork roles");
    final resolvedConfiguration:RobotRuntimeConfiguration = runtimeConfiguration
      ?? throw Exception("Missing resolved configuration");
    final mobileRuntime:Null<RobotRuntimeMobileConfiguration> = resolvedConfiguration.mobileBase;
    final forkRuntime:Null<RobotRuntimeForkConfiguration> = resolvedConfiguration.forks;
    check(mobileRuntime != null && forkRuntime != null, "runtime compilation includes both mobile and fork views");
    final mobileConfig:RobotRuntimeMobileConfiguration = mobileRuntime ?? throw Exception("Missing mobile config");
    final forkConfig:RobotRuntimeForkConfiguration = forkRuntime ?? throw Exception("Missing fork config");
    check(switch mobileConfig.drive {
      case materia.robot.runtime.RobotRuntimeDriveConfiguration.Differential(leftIndex,
        leftName,
        rightIndex,
        rightName,
        radius,
        track,
        leftDirection,
        rightDirection):
        leftIndex == 0 && leftName == "left wheel joint" && rightIndex == 1 && rightName == "right wheel joint"
          && radius == 0.1 && track == 0.5 && leftDirection == 1 && rightDirection == 1;
      case _:
        false;
    }, "runtime compilation resolves stable drive joint IDs to command indices");
    equal(forkConfig.lift.jointIndex, 2, "runtime compilation resolves the authored fork lift role");
    final tiltRuntime:RobotRuntimeForkAxisConfiguration = forkConfig.tilt ?? throw Exception("Missing tilt runtime");
    final spreadRuntime:RobotRuntimeForkAxisConfiguration = forkConfig.spread
      ?? throw Exception("Missing spread runtime");
    check(tiltRuntime.jointIndex == 3 && spreadRuntime.jointIndex == 4,
      "runtime compilation resolves optional fork axes");

    final robot = FakeRobot("authored-forklift") {
      jointNames = [for (joint in model.joints) joint.name],
      positions = [0.0, 0.0, 0.25, 0.1, 0.3],
      velocities = [0.0, 0.0, 0.0, -0.02, 0.0],
      efforts = [0.0, 0.0, 2.0, 0.5, 0.25]
    };
    final mobile = MobileBase.fromRobot(robot, model, profile);
    final footprint:Footprint = mobile.footprint ?? throw Exception("Missing footprint");
    check(mobile.footprint != null && Math.abs(footprint.radius - 1.23) < 0.01,
      "MobileBase factory applies the model-authored footprint");
    mobile.command(Twist2(0.4, 0.0));
    check(switch robot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].joint == 0 && targets[1].joint == 1
          && Math.abs(targets[0].target - 4.0) < 1e-9 && Math.abs(targets[1].target - 4.0) < 1e-9;
      case _:
        false;
    }, "MobileBase factory commands the joints selected by authored roles");
    check(mobile.velocityEnvelope != null, "wheel rates supply a coupled velocity envelope");
    final previousTwist = mobile.currentCommand();
    final turning = mobile.command(Twist2(1.0, 2.0), 0.01);
    check(Math.abs(turning.linear - previousTwist.linear) <= mobile.motionLimits.maxLinearAcceleration * 0.01 + 1e-9
      && Math.abs(turning.angular - previousTwist.angular) <= mobile.motionLimits.maxAngularAcceleration * 0.01 + 1e-9,
      "coupled wheel-speed limiting must not jump past the acceleration limit in one tick");
    final wheelEnvelope = mobile.velocityEnvelope;
    if (wheelEnvelope == null) throw "Mobile base lost its wheel envelope";
    check(Math.abs(turning.linear) + Math.abs(turning.angular) * wheelEnvelope.trackWidth / 2
      <= wheelEnvelope.groundSpeed + 1e-9,
      "the acceleration-limited command remains inside the wheel-speed envelope");

    final forks = Forks.fromRobot(robot, model, profile);
    final blueprintForks = Forks.fromBlueprint(robot, blueprint);
    check(forks.config.lift.jointName == blueprintForks.config.lift.jointName,
      "Forks can be constructed from either the model or its compiled blueprint");
    final forkState = forks.state();
    final tiltState:ForkAxisState = forkState.tilt ?? throw Exception("Missing tilt state");
    final spreadState:ForkAxisState = forkState.spread ?? throw Exception("Missing spread state");
    check(forkState.lift.position == 0.25 && tiltState.position == 0.1 && spreadState.position == 0.3,
      "Forks factory maps model roles and limits into live fork state");
    forks.raise(1.0);
    check(switch robot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 1 && targets[0].joint == 2 && targets[0].target == 1.0;
      case _:
        false;
    }, "Forks factory commands the authored lift joint without manual names or indices");

    final savedForkConfig = profile.forkMechanism;
    profile.forkMechanism = null;
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Ackermann("joint/tilt",
      "joint/left-wheel", 1.2, 0.1, 0.5),
      1.2,
      1.5);
    final ackermannBlueprint = RobotRuntimeCompiler.compile(model, profile);
    final ackermann = MobileBase.fromBlueprint(robot, ackermannBlueprint);
    ackermann.command(Twist2(0.5, 0.2));
    check(switch robot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].joint == 3 && targets[0].mode == materia.robot.core.JointTargetMode.Position
          && targets[1].joint == 0 && targets[1].mode == materia.robot.core.JointTargetMode.Velocity;
      case _:
        false;
    }, "model-driven Ackermann roles preserve the steering and wheel target modes");
    profile.forkMechanism = savedForkConfig;

    final mismatched = FakeRobot("wrong-joint-order");
    mismatched.jointNames = ["right wheel joint", "left wheel joint", "mast lift", "fork tilt", "fork spread"];
    throws(() -> MobileBase.fromBlueprint(mismatched, blueprint),
      "model-driven factory detects a runtime robot with a different joint order");
    final ambiguous = FakeRobot("ambiguous-joint-description");
    ambiguous.jointNames = ["mast lift", "right wheel joint", "mast lift", "fork tilt", "fork spread"];
    throws(() -> Forks.fromBlueprint(ambiguous, blueprint),
      "model-driven fork factory rejects ambiguous duplicate joint names");

    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("missing-left",
      "joint/right-wheel", 0.1, 0.5),
      1.2,
      1.5);
    final missingDiagnostics = RobotRuntimeCompiler.validate(model, profile);
    var hasMissingRole = false;
    for (value in missingDiagnostics) {
      if (value.code == "RK_ROLE_JOINT") hasMissingRole = true;
    }
    check(missingDiagnostics.length > 0 && hasMissingRole,
      "robot model validation rejects mechanism roles that reference missing joints");
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/lift",
      "joint/right-wheel", 0.1, 0.5),
      1.2,
      1.5);
    final typeDiagnostics = RobotRuntimeCompiler.validate(model, profile);
    var hasTypeError = false;
    for (value in typeDiagnostics) {
      if (value.code == "RK_ROLE_TYPE") hasTypeError = true;
    }
    check(hasTypeError, "robot model validation rejects joint types that cannot fill a mechanism role");
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/left-wheel", 0.1, 0.5),
      1.2,
      1.5);
    final duplicateDiagnostics = RobotRuntimeCompiler.validate(model, profile);
    var hasDuplicateRole = false;
    for (value in duplicateDiagnostics) {
      if (value.code == "RK_ROLE_DUPLICATE") hasDuplicateRole = true;
    }
    check(hasDuplicateRole, "robot model validation rejects assigning one joint to multiple mechanism roles");

    // Each wheel's direction comes from its joint axis in the base frame: a right wheel
    // turning about its outward motor shaft (-Y) rolls back on a positive rate.
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      1.2,
      1.5);
    final rightWheel = model.joints[1];
    function directions():Array<Int> {
      final configuration:RobotRuntimeConfiguration = RobotRuntimeCompiler.compile(model,
        profile).configuration ?? throw Exception("Missing configuration");
      final runtimeMobile:RobotRuntimeMobileConfiguration = configuration.mobileBase
        ?? throw Exception("Missing runtime mobile");
      return switch runtimeMobile.drive {
        case materia.robot.runtime.RobotRuntimeDriveConfiguration.Differential(_, _, _, _, _, _, leftWheel,
          rightWheelDir):
          [leftWheel, rightWheelDir];
        case _:
          [];
      };
    }
    rightWheel.axis = [0.0, -1.0, 0.0];
    equal(directions().join(","), "1,-1", "a wheel joint about -Y drives backward on a positive rate");
    // The same axis seen through a joint frame turned half way about Z reads +Y in the base.
    rightWheel.parentFrameRotation = [0.0, 0.0, 1.0, 0.0];
    equal(directions().join(","), "1,1", "wheel directions follow the joint frame into the base frame");
    rightWheel.parentFrameRotation = [0.0, 0.0, 0.0, 1.0];
    rightWheel.axis = [0.0, 0.0, 1.0];
    final axisDiagnostics = RobotRuntimeCompiler.validate(model, profile);
    var hasAxisError = false;
    for (value in axisDiagnostics) {
      if (value.code == "RK_ROLE_WHEEL_AXIS"
        && value.path == "mobileBase.drive.rightWheelJointId") {
        hasAxisError = true;
      }
    }
    check(hasAxisError, "robot model validation rejects a wheel joint that does not turn about the lateral axis");
    rightWheel.axis = [0.0, 1.0, 0.0];
  }

  static function testRobotModelCodec():Void {
    final sourceDefinition = configuredForkliftModel();
    final source = sourceDefinition.model;
    final sourceProfile = sourceDefinition.profile;
    source.collisionApproximation = materia.robot.model.CollisionApproximation.None;
    source.links[0].mass = 42.5;
    source.links[0].centerOfMass = [0.1, -0.2, 0.3];
    source.links[0].inertiaTensor = [2.0, 0.1, 0.0, 0.1, 3.0, 0.2, 0.0, 0.2, 4.0];
    source.links[0].visualGeometry = "meshes/base.glb";
    source.links[0].collisionGeometry = "colliders/base.obj";
    source.addActuator(Actuator("left-wheel-drive",
      90.0,
      12.0,
      Transmission.SimpleTransmission(source.joints[0].id, 2.0, 0.1)));
    source.addActuator(Actuator("left-wheel-assist",
      45.0,
      8.0,
      Transmission.SimpleTransmission(source.joints[0].id, -3.0, 0.1)));
    source.addCoupling(materia.robot.model.JointCoupling("paired-wheels",
      source.joints[0].id,
      source.joints[1].id,
      -2.0,
      0.25));
    source.joints[0].parentFramePosition = [0.0, 0.25, 0.1];
    source.joints[0].parentFrameRotation = [0.0, 0.1, 0.0, 0.99498743710662];
    source.joints[0].axis = [0.0, 1.0, 0.0];
    source.frames[0].rotation = [0.0, 0.0, 0.38268343236509, 0.923879532511287];
    source.sensors[0].startAngleRadians = -0.4;
    source.sensors[0].fieldOfViewRadians = 2.4;
    source.links[0].collisionShapes.push(CollisionShape(CollisionGeometry.Sphere(0.05), [0.1, 0.0, -0.2]));
    source.links[0].collisionShapes.push(CollisionShape(CollisionGeometry.Capsule(0.03, 0.12),
      [0.0, 0.0, 0.0],
      [0.70710678118654757, 0.0, 0.0, 0.70710678118654757]));
    source.links[1].collisionShapes.push(CollisionShape(CollisionGeometry.Cylinder(0.04, 0.1)));
    source.links[1].collisionShapes.push(CollisionShape(CollisionGeometry.Box(0.1, 0.2, 0.3), [0.0, 0.5, 0.0]));
    source.links[1].collisionShapes[1].surface = ContactSurface([0.7, 0.01, 0.001], 4, 0.01, 0.9);
    source.joints[2].armature = 0.02;
    source.joints[2].damping = 1.5;
    source.joints[2].frictionLoss = 0.3;
    source.joints[2].limitTimeConstant = 0.008;
    source.joints[2].limitDampingRatio = 1.0;
    source.joints[2].limitImpedance = [0.0, 0.99, 0.01, 0.5, 2.0];
    source.joints[1].limits.overtravel = 0.004;
    source.actuators[0].servoStiffness = 75.0;
    source.couplings[0].stiffness = 5.0e4;
    source.couplings[0].dampingRatio = 0.1;
    source.couplings[0].backlash = 1.0e-4;
    source.couplings[0].drag = 0.02;
    source.actuators[0].fullStepsPerRevolution = 200.0;
    source.actuators[0].microsteps = 16;
    source.actuators[0].maxStepRate = 200000;
    source.actuators[0].servoDamping = 2.0;
    source.actuators[0].transmissionStiffness = 67000.0;
    // A bare stepper writes only its steps, as models did before drive kinds; one with ratings writes its drive.
    final bare = RobotModelCodec.decode(RobotModelCodec.encode(source));
    final bareDrive = bare.actuators[0].drive;
    check(bareDrive != null && bare.actuators[0].fullStepsPerRevolution == 200.0
      && !cast(bareDrive, materia.robot.model.ActuatorDrive.StepperDrive).hasTorqueData(),
      "a stepper known by its steps alone round-trips as such");
    source.actuators[0].drive = materia.robot.model.ActuatorDrive.StepperDrive(200.0,
      3e-5,
      1.26,
      materia.robot.model.TorqueSpeedCurve([0.0, 100.0, 400.0], [1.26, 1.26, 0.315]));
    if (source.actuators.length > 1) {
      source.actuators[1].drive = ServoDrive(0.64,
        1.9,
        314.0,
        500.0,
        2e-5,
        4096.0);
    }

    check(!RobotModelCodec.encode(source).toString().contains('"assumed"'),
      "models without provenance keep the field absent");
    source.couplings[0].assumed = ["belt stiffness", "belt drag"];
    source.couplings[0].assumptions = [
      {quantity: "stiffness", label: "belt stiffness"},
      {quantity: "drag", label: "belt drag"}
    ];
    source.actuators[0].assumed = ["rotor inertia"];
    source.actuators[0].assumptions = [{quantity: "inertia", label: "rotor inertia"}];
    final encoded = RobotModelCodec.encode(source);
    final restored = RobotModelCodec.decode(encoded);
    final restoredProfile =
      materia.robot.profile.RobotProfileCodec.decode(materia.robot.profile.RobotProfileCodec.encode(sourceProfile));
    equal(restored.schemaVersion, RobotModel.CURRENT_VERSION, "decoded RobotModel uses the current semantic schema");
    equal(RobotModelCodec.encode(restored).toString(),
      encoded.toString(),
      "canonical RobotModel artifact round-trips byte for byte");
    equal(restored.links[0].mass, 42.5, "RobotModel codec preserves link mass");
    equal(restored.joints[1].limits.overtravel, 0.004, "RobotModel codec preserves joint overtravel");
    equal(restored.joints[0].limits.overtravel, 0.0, "a joint written without overtravel has none");
    equal(restored.links[0].inertiaTensor[7], 0.2, "RobotModel codec preserves inertia tensor");
    equal(restored.links[0].visualGeometry, "meshes/base.glb", "RobotModel codec preserves geometry references");
    equal(restored.joints[0].parentFramePosition[1], 0.25, "RobotModel codec preserves joint frame transforms");
    equal(restored.actuators[0].transmissionStiffness, 67000.0, "RobotModel preserves reducer compliance");
    equal(restored.actuators.length, 2, "v5 RobotModel accepts two actuators on one joint");
    equal(restored.couplings.length, 1, "v5 RobotModel preserves joint couplings");
    check(restored.couplings[0].assumed.join(",") == "belt stiffness,belt drag"
      && restored.actuators[0].assumed.join(",") == "rotor inertia",
      "RobotModel codec preserves engineering assumptions");
    equal(restored.couplings[0].assumptions[0].quantity, "stiffness", "codec preserves quantity provenance");
    equal(restored.actuators[0].assumptions[0].quantity, "inertia", "codec preserves motor quantity provenance");

    equal(restored.couplings[0].offset, 0.25, "v5 RobotModel preserves coupling offset independently of transmissions");
    equal(restored.actuators[0].maxRate, 12.0, "RobotModel codec preserves actuator-unit limits");
    check(switch restored.actuators[1].transmission {
      case SimpleTransmission(jointId, ratio, offset):
        jointId == source.joints[0].id && ratio == -3.0 && offset == 0.1;
    }, "v5 RobotModel preserves independent transmission ratios");
    equal(restored.frames[0].link.id, "link/base", "RobotModel codec resolves frame link references");
    check(restored.sensors[0].frame == restored.frames[0],
      "RobotModel codec resolves sensor frame references to shared frame objects");
    equal(restored.sensors[0].startAngleRadians, -0.4, "RobotModel codec preserves LiDAR angular origin");
    check(restoredProfile.mobileBase != null && restoredProfile.forkMechanism != null,
      "RobotProfile codec preserves mobile and fork configurations");
    final encodedText = encoded.toString();
    check(!encodedText.contains('"mobileBase"') && !encodedText.contains('"forkMechanism"'),
      "the canonical mechanical model has no interpretation fields");
    final parsedProfileJson = materia.robot.profile.RobotProfileCodec.toJson(restoredProfile).asObject();
    if (parsedProfileJson == null) throw "Expected profile JSON object";
    final profileJson = parsedProfileJson;
    function withSchemaVersion(version:Int):std.json.JsonValue return std.json.JsonValue.Object(std.json.JsonObject.of([
      for (entry in profileJson)
        std.json.JsonField(entry.name,
        entry.name == "schemaVersion" ? std.json.JsonValue.Integer(Int64.ofInt(version)) : entry.value)
    ]));
    var oldProfileError = "";
    try materia.robot.profile.RobotProfileCodec.fromRecord(withSchemaVersion(0)) catch (error:Exception)
      oldProfileError =
      '$error';
    var futureProfileError = "";
    try materia.robot.profile.RobotProfileCodec.fromRecord(withSchemaVersion(99)) catch (error:Exception)
      futureProfileError =
      '$error';
    check(oldProfileError == "Unsupported RobotProfile schema version" && futureProfileError == oldProfileError,
      "all unsupported profile versions have one rejection message");
    final holonomicProfile =
      materia.robot.profile.RobotProfile(RobotMobileConfiguration(RobotDriveConfiguration.Holonomic([
        "wheel/left",
        "wheel/right",
        "wheel/back"
      ], 0.1, 0.3),
      0.5,
      1.0));
    final restoredHolonomic =
      materia.robot.profile.RobotProfileCodec.decode(materia.robot.profile.RobotProfileCodec.encode(holonomicProfile));
    final holonomicConfiguration:RobotMobileConfiguration = restoredHolonomic.mobileBase
      ?? throw Exception("Missing holonomic configuration");
    check(switch holonomicConfiguration.drive {
      case Holonomic(ids, radius, baseRadius):
        ids.join(",") == "wheel/left,wheel/right,wheel/back" && radius == 0.1 && baseRadius == 0.3;
      case _:
        false;
    }, "the profile's own record preserves all holonomic wheel IDs and geometry");
    throws(() -> RobotModelCodec.decode(std.bytes.Bytes
      .ofString(encodedText.replace('"1:schemaVersion",' + RobotModel.CURRENT_VERSION,
      '"1:schemaVersion","bad"'))),
      "a current mechanical model rejects non-integer schemaVersion");
    final binary = RobotModelCodec.encodeBinary(source);
    final binaryRestored = RobotModelCodec.decodeBinary(binary);
    equal(RobotModelCodec.encode(binaryRestored).toString(), encodedText,
      "MessagePack RobotModel round-trips identically to JsonWire");
    switch RobotModelCodec.tryDecode(encoded) {
      case Ok(okModel): equal(okModel.name, source.name, "tryDecode returns Ok for valid v17 model");
      case Err(err): check(false, 'tryDecode failed: $err');
    }
    switch RobotModelCodec.tryDecodeBinary(binary) {
      case Ok(okModel): equal(okModel.name, source.name, "tryDecodeBinary returns Ok for valid v17 binary model");
      case Err(err): check(false, 'tryDecodeBinary failed: $err');
    }
    switch RobotModelCodec.tryDecode(std.bytes.Bytes
      .ofString(encodedText.replace('"1:schemaVersion",' + RobotModel.CURRENT_VERSION, '"1:schemaVersion",16'))) {
      case Err(UnsupportedVersion(found, expected)):
        check(found == 16 && expected == RobotModel.CURRENT_VERSION,
          "tryDecode reports UnsupportedVersion for v16");
      case other: check(false, 'expected UnsupportedVersion, got $other');
    }
    switch RobotModelCodec.tryDecodeBinary(std.bytes.Bytes.ofString("not-msgpack")) {
      case Err(CorruptWire(_)): check(true, "tryDecodeBinary reports CorruptWire on bad bytes");
      case other: check(false, 'expected CorruptWire, got $other');
    }

    equal(RobotRuntimeCompiler.compile(restored, restoredProfile).jointCount,
      source.joints.length,
      "decoded canonical model compiles through the normal runtime path");
    final ackermannSourceDefinition = configuredForkliftModel();
    final ackermannSource = ackermannSourceDefinition.model;
    final ackermannSourceProfile = ackermannSourceDefinition.profile;
    ackermannSourceProfile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Ackermann("joint/tilt",
      "joint/left-wheel", 1.2, 0.1, 0.5),
      1.2,
      1.5);
    RobotModelCodec.decode(RobotModelCodec.encode(ackermannSource));
    final ackermannProfile =
      materia.robot.profile.RobotProfileCodec
      .decode(materia.robot.profile.RobotProfileCodec.encode(ackermannSourceProfile));
    final ackermannMobile:RobotMobileConfiguration = ackermannProfile.mobileBase
      ?? throw Exception("Missing Ackermann configuration");
    check(switch ackermannMobile.drive {
      case Ackermann(steering, drive, wheelBase, radius, maxAngle):
        steering == "joint/tilt" && drive == "joint/left-wheel" && wheelBase == 1.2 && radius == 0.1 && maxAngle == 0.5;
      case _:
        false;
    }, "RobotProfile codec round-trips Ackermann drive configuration");

    equal(restored.floatingBase, false, "RobotModel codec preserves a fixed base");
    equal(restored.joints[2].damping, 1.5, "RobotModel codec preserves joint damping");
    equal(restored.joints[2].frictionLoss, 0.3, "RobotModel codec preserves joint friction loss");
    check(restored.joints[2].limitTimeConstant == 0.008 && restored.joints[2].limitImpedance[1] == 0.99,
      "RobotModel codec preserves joint limit softness");
    equal(restored.actuators[0].servoStiffness, 75.0, "RobotModel codec preserves servo stiffness");
    check(restored.couplings[0].stiffness == 5.0e4
      && restored.couplings[0].backlash == 1.0e-4 && restored.couplings[0].drag == 0.02,
      "RobotModel codec preserves a coupling's stiffness, backlash and drag");
    equal(restored.couplings[0].dampingRatio, 0.1, "RobotModel codec preserves a coupling's damping ratio");
    equal(restored.actuators[0].fullStepsPerRevolution, 200.0, "RobotModel codec preserves a stepper's full steps");
    final restoredStepper = restored.actuators[0].drive;
    check(restoredStepper != null && restoredStepper.kind() == "stepper" && restoredStepper.rotorInertia == 3e-5
      && cast(restoredStepper,
      materia.robot.model.ActuatorDrive.StepperDrive).holdingTorque == 1.26
      && Math.abs(restoredStepper.curve.torqueAt(250.0) - 0.7875) < 1e-12
      && restoredStepper.curve.torqueAt(500.0) == 0.0,
      "RobotModel codec preserves a stepper's torque-speed curve");
    if (restored.actuators.length > 1) {
      final restoredServo = restored.actuators[1].drive;
      check(restoredServo != null && restoredServo.kind() == "servo" && restoredServo.peakTorque() == 1.9
        && cast(restoredServo,
        ServoDrive).encoderCounts == 4096.0
        && restored.actuators[1].requireEffort() == 1.9,
        "RobotModel codec preserves a servo's drive");
    }
    final restoredSurface = restored.links[1].collisionShapes[1].surface;
    check(restoredSurface != null && restoredSurface.frictionDimensions == 4
      && restoredSurface.friction[0] == 0.7 && restoredSurface.contactTimeConstant == 0.01,
      "RobotModel codec preserves a collision shape's contact surface");
    equal(restored.links[1].collisionShapes[0].surface,
      null,
      "a shape without a surface keeps the simulator's defaults");
    final nativeDynamics = RobotRuntimeCompiler.compile(restored, restoredProfile).nativeValue().get_joint_dynamics(2);
    check(nativeDynamics.get_armature() == 0.02 && nativeDynamics.get_damping() == 1.5
      && nativeDynamics.get_friction_loss()
      == 0.3 && nativeDynamics.get_limit_time_constant() == 0.008 && nativeDynamics.get_limit_impedance(2) == 0.01,
      "joint dynamics reach the native blueprint");
    final negativeDamping = RobotModelCodec.decode(encoded);
    negativeDamping.joints[0].damping = -1.0;
    check(hasDiagnostic(RobotRuntimeCompiler.validate(negativeDamping, materia.robot.profile.RobotProfile()),
      "RK_JOINT_DYNAMICS"),
      "compiler rejects negative joint damping");
    final badSurface = RobotModelCodec.decode(encoded);
    final badSurfaceValue:ContactSurface = badSurface.links[1].collisionShapes[1].surface
      ?? throw Exception("Missing bad surface");
    badSurfaceValue.frictionDimensions = 2;
    check(hasDiagnostic(RobotRuntimeCompiler.validate(badSurface, materia.robot.profile.RobotProfile()),
      "RK_COLLISION_SHAPE"),
      "compiler rejects an invalid contact surface");

    final paired = RobotModelCodec.decode(encoded);
    paired.links[0].collisionShapes[0].contact = ShapeContact.PairsAndEnvironment;
    paired.contactPairs.push(materia.robot.model.ContactPair(paired.links[0].id,
      1,
      paired.links[1].id,
      0,
      ContactSurface([0.5, 0.0, 0.0], 3, 0.0, 0.0)));
    final pairedRestored = RobotModelCodec.decode(RobotModelCodec.encode(paired));
    check(pairedRestored.links[0].collisionShapes[0].contact == ShapeContact.PairsAndEnvironment
      && pairedRestored.contactPairs.length == 1
      && pairedRestored.contactPairs[0].shapeA == 1 && pairedRestored.contactPairs[0].surface.friction[0] == 0.5,
      "RobotModel codec preserves shape contact modes and contact pairs");
    paired.contactPairs[0].shapeB = 5;
    check(hasDiagnostic(RobotRuntimeCompiler.validate(paired, materia.robot.profile.RobotProfile()), "RK_CONTACT_PAIR"),
      "compiler rejects a contact pair naming a missing shape");
    throws(() -> RobotModelCodec.encode(paired), "codec rejects a contact pair naming a missing shape");

    final servo = materia.robot.core.JointTarget.servo(1, 0.3, 0.1, 100.0, 5.0, -2.0);
    final servoCopy = servo.copy();
    check(servoCopy.mode == materia.robot.core.JointTargetMode.Servo
      && servoCopy.stiffness == 100.0 && servoCopy.servoVelocity == 0.1 && servoCopy.feedforward == -2.0,
      "servo targets copy their terms");
    throws(() -> materia.robot.core.JointTarget.servo(0, 0.0, 0.0, -1.0, 0.0, 0.0),
      "servo targets reject negative stiffness");
    final servoHarness = SimulationHarness(0.02);
    final servoRuntime = servoHarness.simulation.addRobot(RobotRuntimeCompiler.compile(restored, restoredProfile));
    servoRuntime.submitTargets([materia.robot.core.JointTarget.servo(2, 0.4, 0.0, 100.0, 5.0, 0.0)], 1);
    servoHarness.step(Int64.ofInt(0));
    check(Math.abs(servoRuntime.snapshot().q.get(2) - 0.4) < 1e-9,
      "a servo target reaches the deterministic backend's joint");
    servoHarness.dispose();
    final servoRecording = RobotRecording();
    servoRecording.recordCommand(RobotCommand.JointTargets([servo], null));
    switch roundTripRecording(servoRecording.entries[0]).event {
      case Command(JointTargets(targets, _)):
        check(targets[0].mode == materia.robot.core.JointTargetMode.Servo
          && targets[0].stiffness == 100.0 && targets[0].feedforward == -2.0,
          "a recorded servo target replays with its terms");
      case _:
        throw "Expected recorded servo targets";
    }
    equal(restored.links[0].collisionShapes.length, 2, "RobotModel codec preserves link collision shapes");
    check(switch restored.links[0].collisionShapes[1].geometry {
      case CollisionGeometry.Capsule(radius, half):
        radius == 0.03 && half == 0.12;
      case _:
        false;
    }, "RobotModel codec preserves capsule radius and half-length");
    equal(restored.links[0].collisionShapes[0].position[2], -0.2, "RobotModel codec preserves collision shape poses");
    final shapeBlueprint = RobotRuntimeCompiler.compile(restored, restoredProfile);
    equal(shapeBlueprint.linkCollisionShapes.length, 4, "every link collision shape compiles");
    equal(shapeBlueprint.linkCollisionShapes[3].link, 1, "compiled collision shapes keep their runtime link index");
    final shapeHarness = SimulationHarness(0.02);
    shapeHarness.simulation.addRobot(shapeBlueprint);
    shapeHarness.step(Int64.ofInt(0));
    shapeHarness.dispose();
    final badShape = RobotModelCodec.decode(encoded);
    badShape.links[1].collisionShapes.push(CollisionShape(CollisionGeometry.Sphere(0.0)));
    check(hasDiagnostic(RobotRuntimeCompiler.validate(badShape, materia.robot.profile.RobotProfile()),
      "RK_COLLISION_SHAPE"),
      "compiler rejects a non-positive collision shape size");
    throws(() -> RobotModelCodec.encode(badShape), "codec rejects an invalid collision shape");
    final unknownKindText = if (encodedText.contains('"1:Box"')) encodedText.replace('"1:Box"',
      '"99:Cone"') else if (encodedText.contains('"2:Sphere"')) encodedText.replace('"2:Sphere"',
      '"99:Cone"') else encodedText.replace('"4:Cylinder"', '"99:Cone"');
    check(unknownKindText != encodedText, "fixture has a collision shape to mutate");
    throws(() -> RobotModelCodec.decode(std.bytes.Bytes.ofString(unknownKindText)),
      "codec rejects unknown collision shape kinds");
    final floatingDefinition = configuredForkliftModel();
    final floating = floatingDefinition.model;
    final floatingProfile = floatingDefinition.profile;
    floatingProfile.mobileBase = null;
    floatingProfile.forkMechanism = null;
    floating.floatingBase = true;
    final floatingRestored = RobotModelCodec.decode(RobotModelCodec.encode(floating));
    equal(floatingRestored.floatingBase, true, "v6 RobotModel preserves a floating base");
    final floatingBlueprint = RobotRuntimeCompiler.compile(floatingRestored, floatingProfile);
    equal(floatingBlueprint.floatingBase, true, "a floating base compiles into the blueprint");
    equal(floatingBlueprint.nativeValue().get_floating_base(), 1, "a floating base reaches the native blueprint");
    equal(RobotRuntimeCompiler.compile(restored, restoredProfile).nativeValue().get_floating_base(),
      0,
      "a fixed base stays kinematic in the native blueprint");
    final wheeledFloatingDefinition = configuredForkliftModel();
    final wheeledFloating = wheeledFloatingDefinition.model;
    final wheeledFloatingProfile = wheeledFloatingDefinition.profile;
    wheeledFloating.floatingBase = true;
    check(hasDiagnostic(RobotRuntimeCompiler.validate(wheeledFloating, wheeledFloatingProfile), "RK_FLOATING_MOBILE"),
      "a floating base cannot also be a wheeled mobile base");
    final badFloatingText = encodedText.replace('["4:floatingBase",false]', '["4:floatingBase",null]');
    check(badFloatingText != encodedText, "fixture has floatingBase field to mutate");
    throws(() -> RobotModelCodec.decode(std.bytes.Bytes.ofString(badFloatingText)),
      "v17 RobotModel rejects null floatingBase field");

    throws(() -> RobotModelCodec.decode(std.bytes.Bytes
      .ofString(encodedText.replace('"1:schemaVersion",' + RobotModel.CURRENT_VERSION, '"1:schemaVersion",5'))),
      "v17-only RobotModel codec rejects old schemas");
    throws(() -> RobotModelCodec.decode(std.bytes.Bytes
      .ofString(encodedText.replace('"1:schemaVersion",' + RobotModel.CURRENT_VERSION, '"1:schemaVersion",16'))),
      "v17-only RobotModel codec rejects v16 schemas");

    throws(() -> RobotModelCodec.decode(std.bytes.Bytes.ofString('{"version":1,"value":[["1:schemaVersion",99]]}')),
      "future RobotModel schema versions are rejected");
    throws(() -> RobotModelCodec.decode(std.bytes.Bytes
      .ofString(encodedText.replace('"4:parentLink","' + source.joints[0].parent.id + '"',
      '"4:parentLink","link/missing"'))),
      "RobotModel codec rejects unresolved link references");
  }

  static function testUnifiedCollisionShapes():Void {
    final model = RobotModel("convex-codec");
    final link = model.addLink(Link("base"));
    final points = [for (i in 0...8) for (axis in 0...3)((i >> axis) & 1) == 0 ? -0.1 : 0.1];
    final shape = CollisionShape(CollisionGeometry.Convex(points),
      [0.2, 0.3, 0.4],
      [0.0, 0.0, Math.sin(Math.PI / 4), Math.cos(Math.PI / 4)]) {
        name = "part",
        inflation = 0.005,
        surface = ContactSurface([0.7, 0.01, 0.001], 4, 0.01, 0.9),
        contact = ShapeContact.PairsAndEnvironment
      };
    link.collisionShapes.push(shape);
    final encoded = RobotModelCodec.encode(model);
    final restored = RobotModelCodec.decode(encoded).links[0].collisionShapes[0];
    final surface:ContactSurface = restored.surface ?? throw Exception("Missing surface");
    check(restored.name == "part" && restored.inflation == 0.005
      && restored.contact == ShapeContact.PairsAndEnvironment && surface.frictionDimensions == 4,
      "convex link shapes retain inflation, identity and contact response");
    check(switch restored.geometry {
      case Convex(value):
        value.join(",") == points.join(",");
      case _:
        false;
    }, "convex link geometry roundtrips without changing its points");
    final posed = restored.convexVertices();
    check(Math.abs(posed[0] - 0.3) < 1e-12 && Math.abs(posed[1] - 0.2) < 1e-12 && Math.abs(posed[2] - 0.3) < 1e-12,
      "convex points include their shape's rotated and translated pose");
    throws(() -> RobotModelCodec.decode(std.bytes.Bytes
      .ofString(encoded.toString().replace('"1:schemaVersion",' + RobotModel.CURRENT_VERSION, '"1:schemaVersion",12'))),
      "the previous collision schema is rejected without migration");
    for (geometry in [
      CollisionGeometry.Mesh(points, [0, 1, 2]),
      CollisionGeometry.HalfSpace(0, 0, 1, 0),
      CollisionGeometry.HeightField(1, 1, [0.0, 0, 0, 0], 2, -1)
    ]) {
      check(CollisionShape(geometry).validate() != null,
        "scene geometry is rejected on links");
    }
    shape.inflation = -0.001;
    check(shape.validate() != null, "negative link inflation is rejected");
  }

  static function testBrakeModel():Void {
    final model = RobotModel("braked-servo");
    final root = model.addLink(Link("base", "base"));
    final rotor = model.addLink(Link("rotor", "rotor"));
    rotor.mass = 1;
    rotor.inertiaTensor = [0.01, 0.0, 0.0, 0.0, 0.01, 0.0, 0.0, 0.0, 0.01];
    final joint = model.addJoint(Joint("shaft", JointType.Continuous, root, rotor, "shaft"));
    joint.limits = JointLimits(-100, 100, 20, 5);
    final motor = model.addActuator(Actuator("motor", 5, 20, Transmission.SimpleTransmission(joint.id, 1, 0)));
    motor.drive = ServoDrive(2, 5, 10, 20, 0.001, 1000);
    motor.servoStiffness = 1000;
    motor.servoDamping = 10;
    motor.positionLoopRate = 2000;
    final contact = model.addSensor(Sensor("released", "brake_released", 0, "released"));
    contact.joint = joint.id;
    model.brakes.push(materia.robot.model.Brake("brake", joint.id, "brake.release", contact.id, 4, {
      releaseDelay: 0.05,
      applicationDelay: 0.03,
      releaseTimeoutMs: 250,
      feedbackMaxAgeMs: 30
    }));
    final profile = materia.robot.profile.RobotProfile();
    final blueprint = RobotRuntimeCompiler.compile(model, profile);
    check(blueprint.brakes.length == 1 && blueprint.brakePhysics.length == 1
      && blueprint.brakes[0].joint == 0 && blueprint.brakePhysics[0].holdingEffort == 4
      && blueprint.channels.length == 1 && blueprint.channels[0].keepOnStop,
      "authored brake compiles to separate controller policy and physical device settings");
    final encoded = RobotModelCodec.encode(model);
    final restored = RobotModelCodec.decode(encoded);
    check(restored.brakes.length == 1 && restored.brakes[0].applicationDelay == 0.03
      && restored.brakes[0].releaseTimeoutMs
      == 250 && RobotModelCodec.encode(restored).toString() == encoded.toString(),
      "current robot model preserves the complete brake binding canonically");
    throws(() -> RobotModelCodec.decode(std.bytes.Bytes
      .ofString(encoded.toString().replace('"1:schemaVersion",' + RobotModel.CURRENT_VERSION, '"1:schemaVersion",11'))),
      "previous robot model schema is rejected rather than losing brake data");
    contact.joint = "absent";
    check(RobotRuntimeCompiler.validate(model, profile).length > 0,
      "a contact on another joint cannot admit the braked servo");
    throws(() -> RobotModelCodec.encode(model), "saved brake data rejects a contact on another joint");
    contact.joint = joint.id;
    model.brakes.push(materia.robot.model.Brake("second",
      joint.id, "second.release", contact.id, 4, {
        releaseDelay: 0.05,
        applicationDelay: 0.03,
        releaseTimeoutMs: 250,
        feedbackMaxAgeMs: 30
      }));
    check(RobotRuntimeCompiler.validate(model, profile).length > 0,
      "duplicate physical joint and contact ownership are rejected");
    throws(() -> RobotModelCodec.encode(model), "saved brake data rejects duplicate mechanical ownership");
  }

  /** Encoders are sensors on joints that read quantised counts, saved with the model and found through the motors that name them. */
  static function testEncoders():Void {
    final model = RobotModel("encoded");
    final base = model.addLink(Link("base"));
    final arm = model.addLink(Link("arm"));
    final turn = model.addJoint(Joint("turn", JointType.Continuous, base, arm));
    turn.limits = JointLimits(-1e9, 1e9);
    final servo = Actuator("servo", null, null, Transmission.SimpleTransmission("turn", 1.0, 0.0));
    servo.drive = ServoDrive(0.3, 1.2, 100.0, 200.0, 1e-5, 2048.0);
    model.addActuator(servo);
    final plain = RobotModelCodec.encode(model).toString();
    check(plain.contains('"13:encoders",null'), "a model without encoders writes null");
    check(model.encoderFor(servo) == null, "feedback requires a wired encoder sensor");
    final shaft = model.addEncoder(materia.robot.model.Encoder.perRevolution("shaft",
      "turn",
      materia.robot.model.EncoderKind.Incremental,
      4096.0,
      true));
    final absolute = model.addEncoder(materia.robot.model.Encoder.perRevolution("pulley",
      "turn",
      materia.robot.model.EncoderKind.Absolute,
      1024.0));
    servo.encoder = "shaft";
    servo.efficiency = 0.85;
    check(model.encoderFor(servo) == shaft, "a motor that names an encoder reads that one");
    check(RobotModelCodec.encode(model).toString() != plain, "encoders are saved");
    final restored = RobotModelCodec.decode(RobotModelCodec.encode(model));
    check(restored.encoders.length == 2 && restored.encoders[0].index
      && !restored.encoders[1].index && restored.encoders[1].kind == materia.robot.model.EncoderKind.Absolute
      && restored.actuators[0].encoder == "shaft" && restored.actuators[0].efficiency == 0.85
      && Math.abs(restored.encoders[0].countsPerUnit - 4096.0 / (2.0 * Math.PI)) < 1e-9,
      "encoders and a motor's reference round-trip");
    equal(RobotModelCodec.encode(restored).toString(), RobotModelCodec.encode(model).toString(), "and byte for byte");
    model.addEncoder(materia.robot.model.Encoder.perRevolution("shaft",
      "turn", materia.robot.model.EncoderKind.Incremental, 1.0));
    var duplicated = false;
    try RobotModelCodec.encode(model) catch (_:Exception) duplicated = true;
    check(duplicated, "a duplicate encoder id is refused");
    model.encoders.pop();

    // Counts are whole counts from power-up (incremental) or from zero (absolute); an index pulse marks each turn.
    final power = 0.3;
    final counted = materia.robot.model.EncoderReading(shaft, power);
    counted.sample(power + 2.0 * Math.PI * 2.5);
    equal(counted.count, 4096.0 * 2.5, "an incremental encoder counts from where it powered up");
    check(counted.indexPulses == 2, "and passes an index pulse each turn");
    counted.sample(power + 0.1 * shaft.resolution());
    equal(counted.count, 0.0, "a tenth of a count reads as none");
    counted.sample(power + 0.6 * shaft.resolution());
    equal(counted.count, 1.0, "and 0.6 of one as one");
    final counts = materia.robot.model.EncoderReading(absolute, power);
    counts.sample(1.0);
    equal(counts.count,
      Math.fround(1.0 * 1024.0 / (2.0 * Math.PI)), "an absolute encoder counts from the joint's zero");
    check(Math.abs(counts.position() - 1.0) <= 0.5 * absolute.resolution(),
      "its position is within half a count of the joint's");
    var invalid = false;
    try materia.robot.model.Encoder("bad",
      "turn", materia.robot.model.EncoderKind.Incremental, 0.0) catch (_:Exception) invalid = true;
    check(invalid, "an encoder needs a resolution");
  }

  /**
   * robotkit_mjcf_import's output for fixtures/mjcf/walker.xml, checked against
   * the values authored in that file (the native import test keeps this file
   * current).
   */
  static function testMjcfWalkerImport():Void {
    var path = std.fs.Files.workingDirectory().toString() + "/robotics/robot/tests/fixtures/mjcf/walker.robot.json";
    if (!std.fs.Files.metadata(path).isOk()) {
      path = std.fs.Files.workingDirectory().toString()
        + "/fixtures/mjcf/walker.robot.json";
    }
    final model = RobotModelCodec.decode(std.fs.Files.read(path).unwrap());
    equal(model.floatingBase, true, "an MJCF free joint imports as a floating base");
    equal(model.links.length, 4, "every MJCF body imports as a link");
    var mass = 0.0;
    for (link in model.links) mass += link.mass;
    equal(mass, 15.5, "imported link masses match the MJCF inertials");
    equal(model.links[0].inertiaTensor[4], 0.2, "diagonal inertia keeps its axes");
    equal(model.links[0].centerOfMass[2], 0.05, "centre of mass stays in the link frame");
    final hip = model.joints[0];
    final knee = model.joints[1];
    final foot = model.joints[2];
    equal(hip.type, JointType.Revolute, "a limited hinge imports as revolute");
    equal(hip.limits.lower, -Math.PI / 2, "degree ranges convert to radians");
    equal(hip.limits.effort, 40.0, "actuatorfrcrange from a default class becomes the joint effort");
    equal(hip.armature, 0.01, "joint armature from a default class is imported");
    equal(hip.damping, 0.5, "joint damping from a default class is imported");
    equal(model.actuators[1].servoStiffness, 50.0, "a position actuator's kp becomes its servo stiffness");
    check(model.links[3].collisionShapes[0].contact == ShapeContact.PairsOnly,
      "a geom without contact bits collides only through its pairs");
    check(model.links[0].collisionShapes[0].contact == ShapeContact.Layers,
      "a geom with contact bits collides by layers");
    equal(model.contactPairs.length, 2, "pairs between robot geoms become contact pairs");
    final toePair = model.contactPairs[0];
    check(toePair.linkA == "link/torso"
      && toePair.linkB == "link/left_foot" && toePair.shapeB == 0 && toePair.surface.friction[0] == 0.8
      && toePair.surface.frictionDimensions == 4 && toePair.surface.contactTimeConstant == 0.01,
      "a contact pair keeps its own surface");
    equal(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()).contactPairs[0].shapeB,
      3,
      "compiled contact pairs index the robot's shapes in link order");
    equal(knee.parentFramePosition[2], -0.38, "the joint frame sits at the joint anchor in the parent");
    equal(knee.childFramePosition[2], 0.02, "the joint frame sits at the joint anchor in the child");
    equal(foot.type, JointType.Fixed, "a jointless body attaches through a fixed joint");
    final thigh = model.links[1].collisionShapes[0];
    check(switch thigh.geometry {
      case CollisionGeometry.Capsule(radius, half):
        radius == 0.05 && half == 0.2;
      case _:
        false;
    }, "a fromto capsule keeps its radius and half-length");
    equal(thigh.position[2], -0.2, "a fromto capsule is centred between its ends");
    equal(model.links[3].collisionShapes.length,
      2,
      "pair-only geoms collide and a geom that never collides is left out");
    equal(model.links[0].visualGeometry, "meshes/torso.stl", "visual meshes merge into one file per link");
    equal(model.actuators.length, 2, "joint actuators import");
    check(switch model.actuators[0].transmission {
      case SimpleTransmission(jointId, ratio, _):
        jointId == hip.id && ratio == 2.0;
    }, "actuator gear becomes the transmission ratio");
    equal(model.actuators[0].maxEffort, 20.0, "actuator force range stays in actuator units");
    equal(model.sensors.length, 1, "one IMU per sensor site");
    check(model.sensors[0].frame == model.frames[0], "the IMU mounts on its site frame");
    equal(model.frames[0].position[0], 0.02, "the IMU frame keeps the site position");
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    equal(blueprint.floatingBase, true, "the imported walker compiles with a floating base");
    equal(blueprint.linkCollisionShapes.length, 5, "every imported collision shape compiles");
  }

  /** UrdfLoader on fixtures/urdf/walker.urdf, checked against the values authored there. */
  static function testUrdfWalkerImport():Void {
    var path = std.fs.Files.workingDirectory().toString() + "/robotics/robot/tests/fixtures/urdf/walker.urdf";
    if (!std.fs.Files.metadata(path).isOk()) {
      path = std.fs.Files.workingDirectory().toString()
        + "/fixtures/urdf/walker.urdf";
    }
    final loaded = materia.robot.model.urdf.UrdfLoader.load(std.fs.Files.readText(path).unwrap());
    final model = loaded.model;
    equal(model.name, "walker-urdf", "URDF robot name");
    equal(model.floatingBase, true, "a floating joint from world sets a floating base");
    equal(model.links.length, 4, "the world link is dropped");
    equal(model.links[0].id, "link/torso", "URDF link IDs follow RobotModel conventions");
    equal(model.links[0].visualGeometry, "package://walker/meshes/torso.stl", "visual mesh references are kept");
    check(switch model.links[0].collisionShapes[0].geometry {
      case CollisionGeometry.Box(x, y, z):
        x == 0.15 && y == 0.1 && z == 0.2;
      case _:
        false;
    }, "a URDF box size becomes half extents");
    check(switch model.links[1].collisionShapes[0].geometry {
      case CollisionGeometry.Cylinder(radius, half):
        radius == 0.05 && half == 0.2;
      case _:
        false;
    }, "a URDF cylinder length becomes a half-length");
    equal(model.links[1].collisionShapes[0].position[2], -0.2, "collision origins are kept");
    equal(model.links[2].collisionShapes.length, 1, "only primitive collision geometry becomes a shape");
    equal(model.links[2].collisionGeometry,
      "package://walker/meshes/foot.stl",
      "a collision mesh is kept as a geometry reference");
    check(Math.abs(model.links[2].inertiaTensor[0] - 0.001) < 1e-12
      && Math.abs(model.links[2].inertiaTensor[4] - 0.002) < 1e-12,
      "inertia in a rotated inertial frame is expressed in link axes");
    equal(model.links[3].mass,
      materia.robot.model.urdf.UrdfLoader.PLACEHOLDER_MASS,
      "a link without inertial gets a placeholder mass");
    final hip = model.joints[0];
    final knee = model.joints[1];
    final toe = model.joints[2];
    equal(hip.axis[1], 1.0, "joint axes are normalised");
    equal(hip.limits.effort, 40.0, "limit effort is kept");
    equal(hip.parentFramePosition[1], 0.1, "the joint origin places the child frame in the parent");
    check(Math.abs(knee.parentFrameRotation[0] - Math.sqrt(0.5)) < 1e-12
      && Math.abs(knee.parentFrameRotation[3] - Math.sqrt(0.5)) < 1e-12,
      "rpy converts to an xyzw quaternion");
    equal(knee.childFramePosition[2], 0.0, "the URDF joint frame is the child link frame");
    equal(model.couplings.length, 1, "mimic becomes a joint coupling");
    equal(model.couplings[0].leader, knee.id, "the mimicked joint leads");
    equal(model.couplings[0].follower, toe.id, "the mimic joint follows");
    equal(model.couplings[0].ratio, 0.5, "mimic multiplier becomes the coupling ratio");
    equal(model.actuators.length, 1, "a simple transmission becomes an actuator");
    check(switch model.actuators[0].transmission {
      case SimpleTransmission(jointId, ratio, _):
        jointId == hip.id && ratio == 2.0;
    }, "mechanical reduction becomes the transmission ratio");
    equal(model.actuators[0].maxEffort, 20.0, "actuator effort is the joint effort over the reduction");
    final warned = loaded.warnings.join("\n");
    equal(hip.damping, 0.5, "URDF dynamics damping becomes joint damping");
    check(warned.contains("placeholder") && warned.contains("foot.stl"),
      "skipped and approximated elements are reported");
    equal(RobotModelCodec.decode(RobotModelCodec.encode(model)).links.length,
      4,
      "a loaded URDF round-trips through the RobotModel codec");
    equal(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()).linkCollisionShapes.length,
      3,
      "a loaded URDF compiles");
    final zeroEffort = materia.robot.model.urdf.UrdfLoader
      .load("<robot name='zero'><link name='a'/><link name='b'/><joint name='j' type='revolute'><parent link='a'/><child link='b'/><limit lower='-1' upper='1' effort='0' velocity='1'/></joint></robot>")
      .model;
    check(zeroEffort.joints[0].limits.effort == null,
      "URDF zero effort remains an unspecified rating, not an unpowered drive");
    throws(() -> materia.robot.model.urdf.UrdfLoader.load("<robot name='x'><link name='a'/>"),
      "malformed URDF XML is rejected");
    throws(() -> materia.robot.model.urdf.UrdfLoader
      .load("<robot><link name='a'/><link name='b'/><joint name='j' type='planar'><parent link='a'/><child link='b'/></joint></robot>"),
      "unsupported joint types are rejected");
  }
}

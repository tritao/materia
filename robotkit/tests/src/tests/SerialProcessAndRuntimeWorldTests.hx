package tests;

import RobotKitRuntime;
import robotkit.behavior.HoldJointBehavior;
import robotkit.behavior.WorldBehaviorRunner;
import robotkit.core.RobotCommand;
import robotkit.core.RobotSnapshot;
import robotkit.core.RobotStatus;
import robotkit.deployment.SerialDeployment;
import robotkit.device.DeviceChannel;
import robotkit.device.DeviceLayout;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.ProcessHoldPolicy;
import robotkit.execution.ProcessTimedEvent;
import robotkit.execution.TrajectorySegment;
import robotkit.model.Actuator;
import robotkit.model.ActuatorDrive.PneumaticDrive;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.RobotModelCodec;
import robotkit.model.Sensor;
import robotkit.model.Transmission;
import robotkit.protocol.CameraFrame;
import robotkit.protocol.PixelFormat;
import robotkit.recording.McapRecordingReader;
import robotkit.recording.McapRobotRecording;
import robotkit.recording.RecordingRobot;
import robotkit.recording.ReplayRobot;
import robotkit.recording.RobotRecording;
import robotkit.remote.RemoteRobot;
import robotkit.runtime.RobotCompileException;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.RobotRuntimeJointBlueprint;
import robotkit.runtime.VirtualDeviceOptions;
import robotkit.serial.SerialRobot;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.tool.ChannelToolAdapter;
import robotkit.tool.SimulatedSprayer;
import robotkit.world.RobotWorld;
import robotkit.worldd.WorldHost;
import spatialkit.Pose2;
import std.Equality;
import std.Int64;
import std.wire.MessagePack;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.hasDiagnostic;
import tests.RobotWorldTestSupport.jsonArray;
import tests.RobotWorldTestSupport.jsonObject;
import tests.RobotWorldTestSupport.jsonSet;
import tests.RobotWorldTestSupport.runSuite;
import tests.RobotWorldTestSupport.throws;

@:access(robotkit.remote.RemoteRobot) class SerialProcessAndRuntimeWorldTests {
  public static function run():Int {
    return runSuite(() -> {
      testSerialRobotUnavailableDevice();
      testSerialDeploymentVersions();
      testProcessChannelDeployment();
      testRuntimeProcessEvents();
      testControllerProcessOutputs();
      testPneumaticProcessDrive();
      testPneumaticLoadChecks();
      testVirtualDeviceSimulation();
      testRobotResetPose();
      testStableModelIdentity();
      testCompilerDiagnosticsAndTopology();
      testWorldHostComposition();
      testMixedSimulatedAndRemoteWorld();
      testRuntimeUsesCompiledJointRate();
      testMultipleActuatorLimits();
    });
  }

  static function testSerialRobotUnavailableDevice():Void {
    var model = new RobotModel("serial probe");
    var base = model.addLink(new Link("base", "base"));
    var tool = model.addLink(new Link("tool", "tool"));
    var joint = model.addJoint(new Joint("axis", JointType.Revolute, base, tool, "joint/axis"));
    joint.limits.lower = -1.0;
    joint.limits.upper = 1.0;
    joint.limits.effort = 1.0;
    var motor = new Actuator("axis-motor", null, null, Transmission.SimpleTransmission("joint/axis", 1.0, 0.0));
    motor.fullStepsPerRevolution = 200.0;
    motor.microsteps = 16;
    motor.maxStepRate = 200000;
    model.addActuator(motor);
    var layout = new DeviceLayout([new DeviceChannel(0, motor.id)]);
    var robot:Null<SerialRobot> = null;
    var failed = false;
    try robot = new SerialRobot("serial-probe",
      model,
      new robotkit.profile.RobotProfile(),
      '/dev/robotkit-missing-${std.process.Environment.id()}',
      "000102030405060708090a0b0c0d0e0f",
      layout,
      1e-6) catch (_:Dynamic) failed = true;
    if (robot != null) robot.close();
    check(failed, "serial adapter reports an unavailable device path through Haxe FFI");
    var timingMessage = "";
    try new SerialRobot("under-period",
      model,
      new robotkit.profile.RobotProfile(),
      '/dev/robotkit-missing-${std.process.Environment.id()}',
      "000102030405060708090a0b0c0d0e0f",
      layout,
      1e-6,
      115200,
      Int64.ofInt(1000000),
      Int64.ofInt(2000000)) catch (error:Dynamic) timingMessage = Std.string(error);
    check(timingMessage.indexOf("serialEndpoint.create") >= 0, "serial construction reports an unavailable device");
    var unwiredMessage = "";
    try new SerialRobot("unwired",
      model,
      new robotkit.profile.RobotProfile(),
      '/dev/robotkit-missing-${std.process.Environment.id()}',
      "000102030405060708090a0b0c0d0e0f",
      new DeviceLayout([]),
      1e-6) catch (error:Dynamic) unwiredMessage = Std.string(error);
    check(unwiredMessage.indexOf("from 1 to 64") >= 0, "a serial robot needs a wired layout, not a default one");
  }

  static function testSerialDeploymentVersions():Void {
    var fixture = std.fs.Files.workingDirectory().toString() + "/robotkit/tests/fixtures/device-deployment/";
    if (!std.fs.Files.metadata(fixture + "deployment.json").isOk()) fixture = std.fs.Files.workingDirectory().toString()
      + "/fixtures/device-deployment/";
    var current = new SerialDeployment(fixture + "deployment.json");
    equal(current.protocol, "rkd6", "v5 deployment implies RKD6");
    equal(current.stepTickHz, 40000, "v5 step tick rate");
    equal(current.clockSyncBoundNs, std.Int64.ofInt(30000000), "v5 sync bound");
    equal(current.controller, "0123456789abcdef0123456789abcdef", "v5 names the board it is for");
    equal(current.binding.channels.length, 3, "the layout wires three channels");
    // 200 full steps at 16 microsteps a turn; the lift's 8 mm lead gives its ratio. The binding holds it as the wire carries it (f32).
    check(Math.abs(current.binding.channels[0].stepsPerUnit - 3200.0 / (2.0 * Math.PI))
      < 3200.0 / (2.0 * Math.PI) * 6e-8,
      "steps per radian come from the model and the wiring");
    equal(current.binding.channels[2].jointIndex, 2, "the lift's channel drives the lift joint");
    check(current.binding.model.actuators[2].requireRate() > 0.0,
      "the binding's model carries the step tick's rate ceiling");
    // Deployments that named a compiled fingerprint say what to change.
    var legacy = std.fs.Files.readText(fixture + "deployment-v3.json").unwrap();
    var legacyPath = fixture + 'legacy-${std.process.Environment.id()}.json';
    function loads(text:String):String {
      std.fs.Files.writeText(legacyPath, text).unwrap();
      var message = "";
      try new SerialDeployment(legacyPath) catch (error:Dynamic) message = Std.string(error);
      std.fs.Files.delete(legacyPath).unwrap();
      return message;
    }
    var v3 = loads(legacy);
    check(v3.indexOf("Unsupported robot deployment schema version") >= 0,
      "old deployments have one schema rejection: " + v3);
    var v4 = loads(legacy.replace("\"schemaVersion\": 3", "\"schemaVersion\": 4"));
    check(v4.indexOf("Unsupported robot deployment schema version") >= 0, "v4 uses the same schema rejection");
    var withFingerprint = loads(std.fs.Files.readText(fixture + "deployment.json").unwrap().replace("\"controller\"",
      "\"fingerprint\""));
    check(withFingerprint.indexOf("fingerprint is gone") >= 0, "a v5 file with a fingerprint is rejected");
    var unwired = jsonObject(std.fs.Files.readText(fixture + "deployment.json").unwrap());
    var unwiredLayout = jsonObject(std.fs.Files.readText(fixture + "layout.json").unwrap());
    var unwiredChannels = jsonArray(unwiredLayout, "channels").copy();
    unwiredChannels.pop();
    std.fs.Files.writeText(fixture + 'layout-unwired-${std.process.Environment.id()}.json',
      std.json.Json.print(jsonSet(unwiredLayout, "channels", std.json.JsonValue.List(unwiredChannels)))).unwrap();
    var unwiredDevice = unwired.object("device");
    if (unwiredDevice == null) throw "expected device object";
    var unwiredMessage = loads(std.json.Json.print(jsonSet(unwired,
      "device",
      jsonSet(unwiredDevice, "layout",
      std.json.JsonValue.Text('layout-unwired-${std.process.Environment.id()}.json')))));
    std.fs.Files.delete(fixture + 'layout-unwired-${std.process.Environment.id()}.json').unwrap();
    check(unwiredMessage.indexOf("has no channel") >= 0, "a stepper without a channel fails loudly: " + unwiredMessage);
    var bench = std.fs.Files.workingDirectory().toString() + "/robotkit/deployment/bench-nucleo-g474re/deployment.json";
    if (!std.fs.Files.metadata(bench).isOk()) bench = std.fs.Files.workingDirectory().toString()
      + "/../deployment/bench-nucleo-g474re/deployment.json";
    var benchDeployment = new SerialDeployment(bench);
    equal(benchDeployment.protocol, "rkd6", "bench deployment selects RKD6");
    equal(benchDeployment.stepTickHz, 40000, "bench minimal step tick");
  }

  static function testProcessChannelDeployment():Void {
    var path = std.fs.Files.workingDirectory().toString()
      + "/robotkit/tests/fixtures/device-deployment/deployment.json";
    if (!std.fs.Files.metadata(path).isOk()) path = std.fs.Files.workingDirectory().toString()
      + "/fixtures/device-deployment/deployment.json";
    var deployment = new SerialDeployment(path);
    equal(deployment.channels.length, 1, "deployment declares one process channel");
    equal(deployment.channels[0].id, "sprayer.flow", "deployment keeps channel ID");
    var blueprint = RobotRuntimeCompiler.compile(deployment.binding.model, deployment.profile);
    for (channel in deployment.channels) blueprint.channels.push(channel);
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("process-channel",
      runtime,
      "process-channel",
      [for (link in deployment.robot.links) link.id],
      [for (joint in deployment.robot.joints) joint.id]);
    equal(robot.description().channels.length, 1, "simulation description exposes its declared process channels");
    simulationHarness.dispose();
  }

  static function testRuntimeProcessEvents():Void {
    var model = new RobotModel("process-events");
    var base = model.addLink(new Link("base"));
    var tool = model.addLink(new Link("tool"));
    var joint = model.addJoint(new Joint("axis", JointType.Revolute, base, tool));
    joint.limits.lower = -1.0;
    joint.limits.upper = 1.0;
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("sprayer.flow", ProcessEventValue.Digital(false)));
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var segment = new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(500000000), [[0.0, 0.0]]);
    var plan = new ExecutionPlanSubmission(Int64.ofInt(700),
      Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      [0.0],
      [0.0],
      [0.0],
      [segment],
      null,
      null,
      null,
      null,
      null,
      true,
      [
        new ProcessTimedEvent(Int64.ofInt(100000000),
          "sprayer.flow",
          ProcessEventValue.Digital(true),
          ProcessHoldPolicy.RestoreOnResume),
        new ProcessTimedEvent(Int64.ofInt(300000000), "sprayer.flow", ProcessEventValue.Digital(false))
      ]);
    runtime.submitPlan(plan, 1);
    var sprayer = new SimulatedSprayer();
    var adapter = new ChannelToolAdapter();
    adapter.bindSprayerFlow("sprayer.flow", sprayer, 1.5);
    var recorded = new RobotRecording();
    function flowing():Bool return switch runtime.channelValue("sprayer.flow") {
      case Digital(on):
        on;
      case _:
        false;
    };
    check(!flowing(), "a channel reads its safe value before any event fires");
    var seen = new Map<Int, Bool>();
    for (tick in 1...36) {
      simulationHarness.step(Int64.ofInt(tick * 10000000));
      seen.set(tick, flowing());
      var batch = runtime.pollEvents();
      check(!batch.overflow, "runtime event polling stays within capacity");
      for (event in batch.events) {
        adapter.apply(event);
        recorded.recordProcessEvent("process-events", event);
      }
    }
    equal(sprayer.history.length, 2, "runtime fires each process event once");
    equal(sprayer.history[0].timestampNs, Int64.ofInt(100000000), "sprayer receives the scheduled trajectory time");
    equal(sprayer.history[1].timestampNs,
      Int64.ofInt(300000000),
      "sprayer receives the later scheduled trajectory time");
    equal(recorded.processEvents.length, 2, "recording captures fired runtime events");
    check(seen.get(5) == false && seen.get(20) == true && seen.get(35) == false,
      "a channel's value follows the events fired on it, without draining them");
    simulationHarness.dispose();
    // A commanded stop takes an ordinary channel to its safe value but leaves one that keeps on stop,
    // such as a vacuum holding a part; that one still goes safe on an emergency stop.
    var holdBlueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    holdBlueprint.channels.push(new ProcessChannelDeclaration("sprayer.flow", ProcessEventValue.Digital(false)));
    holdBlueprint.channels.push(new ProcessChannelDeclaration("tool.vacuum", ProcessEventValue.Digital(false), true));
    simulationHarness = new SimulationHarness();
    var holdRuntime = simulationHarness.simulation.addRobot(holdBlueprint);
    function on(channel:String):Bool return switch holdRuntime.channelValue(channel) {
      case Digital(value):
        value;
      case _:
        false;
    };
    var holdSegment = new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(500000000), [[0.0, 0.0]]);
    holdRuntime.submitPlan(new ExecutionPlanSubmission(Int64.ofInt(701),
      Int64.ofInt(holdBlueprint.revision),
      Int64.ofInt(holdBlueprint.calibrationRevision),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      [0.0],
      [0.0],
      [0.0],
      [holdSegment],
      null,
      null,
      null,
      null,
      null,
      true,
      [
        new ProcessTimedEvent(Int64.ofInt(50000000), "sprayer.flow", ProcessEventValue.Digital(true)),
        new ProcessTimedEvent(Int64.ofInt(50000000), "tool.vacuum", ProcessEventValue.Digital(true))
      ]),
      1);
    for (tick in 1...11) simulationHarness.step(Int64.ofInt(tick * 10000000));
    check(on("sprayer.flow") && on("tool.vacuum"), "both channels turn on with the plan");
    holdRuntime.submitStop(2, false);
    // Let the stop run to completion, which clears the runtime's motion state.
    for (tick in 11...80) simulationHarness.step(Int64.ofInt(tick * 10000000));
    check(!on("sprayer.flow") && on("tool.vacuum"), "a commanded stop keeps a keep-on-stop channel and safes the rest");
    holdRuntime.submitStop(3, true);
    for (tick in 80...83) simulationHarness.step(Int64.ofInt(tick * 10000000));
    check(!on("tool.vacuum"), "an emergency stop takes even a keep-on-stop channel safe");
    simulationHarness.dispose();
  }

  static function testControllerProcessOutputs():Void {
    var model = new RobotModel("controller-process-outputs");
    var base = model.addLink(new Link("base"));
    var tool = model.addLink(new Link("tool"));
    model.addJoint(new Joint("axis", JointType.Revolute, base, tool));
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    blueprint.channels.push(new ProcessChannelDeclaration("controller.ready", ProcessEventValue.Digital(false)));
    blueprint.channels.push(new ProcessChannelDeclaration("controller.alarm_code", ProcessEventValue.Analog(0.0)));
    var harness = new SimulationHarness();
    var runtime = harness.simulation.addRobot(blueprint);
    runtime.writeDigitalOutput("controller.ready", true);
    runtime.writeOutput("controller.alarm_code", ProcessEventValue.Analog(7.0));
    check(Equality.equals(runtime.channelValue("controller.ready"), ProcessEventValue.Digital(true)),
      "controller logic writes a declared digital output while idle");
    check(Equality.equals(runtime.channelValue("controller.alarm_code"), ProcessEventValue.Analog(7.0)),
      "controller logic writes a declared analog output while idle");
    check(runtime.pollEvents().events.length == 2, "controller output writes enter the process event stream");
    runtime.submitStop(1, true);
    harness.step(Int64.ofInt(10000000));
    throws(() -> runtime.writeDigitalOutput("controller.ready", true),
      "an emergency-stopped runtime rejects an energized controller output");
    runtime.writeDigitalOutput("controller.ready", false);
    check(Equality.equals(runtime.channelValue("controller.ready"), ProcessEventValue.Digital(false)),
      "a stopped runtime still accepts a safe digital output");
    harness.dispose();
  }

  static function testPneumaticProcessDrive():Void {
    var model = new RobotModel("pneumatic-process-drive");
    var base = model.addLink(new Link("base"));
    var carriage = model.addLink(new Link("carriage"));
    var viseCarriage = model.addLink(new Link("vise-carriage"));
    var joint = model.addJoint(new Joint("door", JointType.Prismatic, base, carriage));
    joint.limits.lower = 0.0;
    joint.limits.upper = 0.46;
    joint.axis = [0.0, 1.0, 0.0];
    var viseJoint = model.addJoint(new Joint("vise", JointType.Prismatic, base, viseCarriage));
    viseJoint.limits.lower = 0.0;
    viseJoint.limits.upper = 0.006;
    viseJoint.axis = [1.0, 0.0, 0.0];
    var drive = new PneumaticDrive(0.025,
      0.010,
      0.460,
      0.300,
      600000.0,
      "airSupply",
      "door-valve/coilA",
      "door-valve/coilB",
      false,
      1.0);
    var actuator = new Actuator("door-cylinder",
      drive.extensionForce(),
      drive.ratedSpeed,
      Transmission.SimpleTransmission(joint.id, 1.0, 0.0));
    actuator.drive = drive;
    model.addActuator(actuator);
    var viseDrive = new PneumaticDrive(0.032,
      0.012,
      0.006,
      0.030,
      600000.0,
      "airSupply",
      "vise-valve/coilA",
      "vise-valve/coilB",
      false,
      1.0);
    var viseActuator = new Actuator("vise-cylinder",
      viseDrive.extensionForce(),
      viseDrive.ratedSpeed,
      Transmission.SimpleTransmission(viseJoint.id, 1.0, 0.0));
    viseActuator.drive = viseDrive;
    model.addActuator(viseActuator);
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    check(blueprint.cylinderDrives.length == 2 && blueprint.channels.length == 4,
      "cylinder compilation binds process joints and declares digital valve coils");
    check(Math.abs(blueprint.cylinderDrives[0].ratedSpeed - drive.ratedSpeed) < 1e-9
      && Math.abs(blueprint.cylinderDrives[1].ratedSpeed - viseDrive.ratedSpeed) < 1e-9,
      "cylinder rated speed remains simulation metadata for flow damping");
    check(model.actuators[0].planningEffort() == null && model.actuators[0].planningRate() == null,
      "process-driven pneumatic axes are excluded from trajectory planning limits");
    var encoded = RobotModelCodec.encode(model);
    var decodedDrive = RobotModelCodec.decode(encoded).actuators[0].drive;
    check(decodedDrive != null && decodedDrive.kind() == "pneumatic",
      "Current RobotModel preserves pneumatic process drives");

    var simulationHarness = new SimulationHarness();
    var runtime = simulationHarness.simulation.addRobot(blueprint);
    function pressureForce(index:Int):Float return runtime.snapshot().effort.get(index);
    check(Math.abs(pressureForce(0)) < 1e-9 && Math.abs(pressureForce(1)) < 1e-9,
      "cylinders start with no reported force before first tick");
    var segment = new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(100000000), [[0.0, 0.0], [0.0, 0.0]]);
    runtime.submitPlan(new ExecutionPlanSubmission(Int64.ofInt(1200),
      Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
      | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS,
      [0.0, 0.0],
      [0.0, 0.0],
      [0.0, 0.0],
      [segment],
      null,
      null,
      null,
      null,
      null,
      true,
      [
        new ProcessTimedEvent(Int64.ofInt(20000000), "door-valve/coilA", ProcessEventValue.Digital(true)),
        new ProcessTimedEvent(Int64.ofInt(20000000), "vise-valve/coilA", ProcessEventValue.Digital(true))
      ]),
      1);
    for (tick in 1...5) simulationHarness.step(Int64.ofInt(tick * 10000000));
    check(Math.abs(pressureForce(0) - drive.extensionForce()) < 1e-6
      && Math.abs(pressureForce(1) - viseDrive.extensionForce()) < 1e-6,
      "door and vise coils select their pressure forces");
    runtime.submitStop(2, true);
    simulationHarness.step(Int64.ofInt(50000000));
    var doorSafe = switch runtime.channelValue("door-valve/coilA") {
      case Digital(value):
        !value;
      case _:
        false;
    };
    var doorCoilBSafe = switch runtime.channelValue("door-valve/coilB") {
      case Digital(value):
        !value;
      case _:
        false;
    };
    var viseSafe = switch runtime.channelValue("vise-valve/coilA") {
      case Digital(value):
        !value;
      case _:
        false;
    };
    var viseCoilBSafe = switch runtime.channelValue("vise-valve/coilB") {
      case Digital(value):
        !value;
      case _:
        false;
    };
    check(doorSafe && doorCoilBSafe && viseSafe && viseCoilBSafe && Math.abs(pressureForce(0) - drive.extensionForce())
      < 1e-6 && Math.abs(pressureForce(1) - viseDrive.extensionForce()) < 1e-6,
      "emergency stop drops door and vise coils while latched valves retain supply force");
    var rejected = false;
    try runtime.submitPosition(0, 0.1, 2) catch (_:Dynamic) rejected = true;
    check(rejected, "host position commands cannot take ownership of a process-driven joint");
    rejected = false;
    try {
      var moving = new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(100000000), [[0.0, 1.0], [0.0, 0.0]]);
      runtime.submitPlan(new ExecutionPlanSubmission(Int64.ofInt(1201),
        Int64.ofInt(blueprint.revision),
        Int64.ofInt(blueprint.calibrationRevision),
        RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
        [0.0, 0.0],
        [0.0, 0.0],
        [0.0, 0.0],
        [moving],
        null,
        null,
        null,
        null,
        null,
        true),
        3);
    } catch (_:Dynamic) rejected = true;
    check(rejected, "trajectory validation rejects a moving process-driven joint");
    simulationHarness.dispose();

  }

  /** Supply loss and a coil command cannot vent a cross-piloted check without pilot air. */
  static function testPneumaticLoadChecks():Void {
    function model(held:Bool, mass:Float = 1):RobotModel {
      var result = new RobotModel("load-check-test");
      var root = result.addLink(new Link("base")), ram = result.addLink(new Link("ram"));
      ram.mass = mass;
      var joint = result.addJoint(new Joint("ram", JointType.Prismatic, root, ram));
      joint.axis = mass > 1 ? [0.0, 0.0, 1.0] : [1.0, 0.0, 0.0];
      joint.limits.lower = -0.2;
      joint.limits.upper = 0.2;
      var drive = new PneumaticDrive(0.032, 0.012, 0.4, 0.03, 600000, "air", "valve/a", "valve/b", false, 1, held);
      var actuator = new Actuator("cylinder",
        drive.extensionForce(),
        drive.ratedSpeed,
        Transmission.SimpleTransmission(joint.id, 1, 0));
      actuator.drive = drive;
      result.addActuator(actuator);
      return result;
    }
    var checkedModel = model(true), saved = RobotModelCodec.decode(RobotModelCodec.encode(checkedModel));
    var savedDrive = saved.actuators[0].drive;
    var restored = savedDrive == null ? null : savedDrive.pneumatic();
    check(restored != null && restored.loadHolding, "Model roundtrip retains the actual load checks");
    var ordinary = new SimulationHarness(), held = new SimulationHarness();
    try {
      var plain = ordinary.simulation.addRobot(RobotRuntimeCompiler.compile(model(false),
        new robotkit.profile.RobotProfile()));
      var retained = held.simulation.addRobot(RobotRuntimeCompiler.compile(checkedModel,
        new robotkit.profile.RobotProfile()));
      function set(runtime:robotkit.runtime.RobotRuntime, toA:Bool):Void {
        runtime.writeDigitalOutput("valve/a", toA);
        runtime.writeDigitalOutput("valve/b", !toA);
      }
      for (direction in [true, false, true]) {
        set(plain, direction);
        set(retained, direction);
        ordinary.step();
        held.step();
        check(Math.abs(plain.snapshot().effort.get(0) - retained.snapshot().effort.get(0)) < 1e-9,
          "Healthy pilot checks preserve the directional valve's pressure force");
      }
      var charged = retained.snapshot().effort.get(0);
      check(Math.abs(charged - 600000 * Math.PI * 0.016 * 0.016) < 1e-6,
        "Charged clamp force is independent pressure times area");
      ordinary.simulation.setCylinderPressureRatio(0, 0, 0);
      held.simulation.setCylinderPressureRatio(0, 0, 0);
      ordinary.step();
      held.step();
      check(Math.abs(plain.snapshot().effort.get(0)) < 1e-9
        && Math.abs(retained.snapshot().effort.get(0) - charged) < 1e-9,
        "Supply loss removes ordinary force but leaves pressure behind the load check");
      set(retained, false);
      held.step();
      check(Math.abs(retained.snapshot().effort.get(0) - charged) < 1e-9,
        "Reversing an unpressurized spool cannot release the trapped clamp");
      held.simulation.setCylinderPressureRatio(0, 0, 0.25);
      held.step();
      check(retained.snapshot().effort.get(0) > 0,
        "Insufficient reverse pilot pressure cannot release the charged side");
      held.simulation.setCylinderPressureRatio(0, 0, 0.34);
      held.step();
      var released = retained.snapshot().effort.get(0);
      check(released < -100, "204 kPa reverse pilot opens a 600 kPa loaded side at the declared 3:1 area ratio");
      held.simulation.setCylinderPressureRatio(0, 0, 0);
      retained.submitStop(1, true);
      held.step();
      check(Math.abs(retained.snapshot().effort.get(0) - released) < 1e-9,
        "The opposite port also retains pressure when supply and coils drop");
    } catch (error:Dynamic) {
      ordinary.dispose();
      held.dispose();
      throw error;
    }
    ordinary.dispose();
    held.dispose();
  }

  static function testVirtualDeviceSimulation():Void {
    var model = new RobotModel("virtual-device");
    var base = model.addLink(new Link("base"));
    var tool = model.addLink(new Link("tool"));
    var joint = model.addJoint(new Joint("axis", JointType.Revolute, base, tool));
    joint.limits = new JointLimits(-2.0, 2.0, 3.0, 10.0, 10.0);
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    var options = new VirtualDeviceOptions();
    options.stepsPerUnit = [1000.0];
    var simulationHarness = new SimulationHarness(0.01);

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint, null, options);
    for (tick in 1...21) simulationHarness.step(Int64.ofInt(tick));
    var segment = new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(1000000000), [[0.0, 0.0, 0.0, 5.0, -7.5, 3.0]]);
    var plan = new ExecutionPlanSubmission(Int64.ofInt(900),
      Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      [0.0],
      [0.0],
      [0.0],
      [segment]);
    runtime.submitPlan(plan, 1);
    for (tick in 21...140) simulationHarness.step(Int64.ofInt(tick));
    check(Math.abs(runtime.snapshot().q.get(0) - 0.5) <= 0.0011,
      "RKD6 virtual device runs a scheduled plan in Simulation");
    var toolPose = simulation.linkPose(0, 1);
    var plantAngle = 2.0 * Math.atan2(toolPose.rotation[2], toolPose.rotation[3]);
    check(Math.abs(plantAngle - 0.5) <= 0.0011, "virtual step position drives the SimKit joint");
    simulationHarness.dispose();
  }

  static function testRobotResetPose():Void {
    var blueprint = new RobotRuntimeBlueprint(1, 0, 1);
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    var yaw = Math.PI * 0.5;
    simulation.addRobot(blueprint, new Pose2(3.0, 2.0, yaw));
    simulationHarness.teleportRobot(0, [8.0, 9.0, 0.0], [0.0, 0.0, Math.sin(0.2), Math.cos(0.2)]);
    simulationHarness.resetRobot(0);
    var reset = simulation.robotPose(0);
    check(Math.abs(reset.position[0] - 3.0) < 1e-9 && Math.abs(reset.position[1] - 2.0) < 1e-9
      && Math.abs(reset.position[2]) < 1e-9 && Math.abs(reset.rotation[2] - Math.sin(yaw * 0.5)) < 1e-9
      && Math.abs(reset.rotation[3] - Math.cos(yaw * 0.5)) < 1e-9,
      "resetRobot restores the initial pose supplied to addRobot");
    simulationHarness.teleportRobot(0, [5.0, 6.0, 0.0]);
    simulationHarness.reset();
    var resetAll = simulation.robotPose(0);
    check(Math.abs(resetAll.position[0] - 3.0) < 1e-9
      && Math.abs(resetAll.position[1] - 2.0) < 1e-9 && Math.abs(resetAll.rotation[2] - Math.sin(yaw * 0.5)) < 1e-9
      && Math.abs(resetAll.rotation[3] - Math.cos(yaw * 0.5)) < 1e-9,
      "teleportRobot does not replace the stored reset pose");
    simulationHarness.dispose();
  }

  static function testStableModelIdentity():Void {
    var model = new RobotModel("identity-arm");
    var base = model.addLink(new Link("base", "link/base"));
    var elbow = model.addLink(new Link("elbow", "link/elbow"));
    var tool = model.addLink(new Link("tool", "link/tool"));
    var shoulder = model.addJoint(new Joint("shoulder", JointType.Revolute, base, elbow, "joint/shoulder"));
    var wrist = model.addJoint(new Joint("wrist", JointType.Revolute, elbow, tool, "joint/wrist"));
    var imu = model.addSensor(new robotkit.model.Sensor("imu", "imu", 100, "sensor/imu"));
    model.addSensor(new robotkit.model.Sensor("lidar", "lidar", 10, "sensor/lidar"));
    var frame = model.addFrame(new robotkit.model.Frame("base frame", base, "frame/base"));
    model.addFrame(new robotkit.model.Frame("tool frame", tool, "frame/tool"));
    var original = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile(), 1, 9);
    equal(original.calibrationRevision, 9, "compiler preserves calibration revision");
    var revisionSimulationHarness = new SimulationHarness();

    var revisionSimulation = revisionSimulationHarness.simulation;
    var revisionRuntime = revisionSimulation.addRobot(original);
    var revisionSnapshot = revisionRuntime.snapshot();
    equal(revisionSnapshot.modelRevision, Int64.ofInt(1), "snapshot carries model revision");
    equal(revisionSnapshot.calibrationRevision, Int64.ofInt(9), "snapshot carries calibration revision");
    revisionSimulationHarness.dispose();
    var originalIds = original.identity;
    check(originalIds != null, "compiler supplies semantic identity mappings");
    if (originalIds == null) throw "missing compiled identity";

    base.name = "renamed base";
    shoulder.name = "renamed shoulder";
    imu.name = "renamed imu";
    model.links.reverse();
    model.joints.reverse();
    model.sensors.reverse();
    frame.name = "renamed frame";
    model.frames.reverse();
    var edited = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile(), 2);
    var editedIds = edited.identity;
    if (editedIds == null) throw "missing edited identity";
    equal(originalIds.linkIndex(base.id), 0, "old blueprint retains link mapping");
    equal(editedIds.linkIndex(base.id), 2, "new blueprint maps stable ID after reorder");
    equal(editedIds.jointIndex(shoulder.id), 1, "joint ID survives rename and reorder");
    equal(editedIds.sensorIndex(imu.id), 1, "sensor ID survives rename and reorder");
    equal(originalIds.sensorId(0), imu.id, "old sensor mapping is detached from model");
    equal(edited.frameCount, 2, "frame count reaches blueprint");
    equal(originalIds.frameId(0), frame.id, "old frame mapping is detached");
    equal(editedIds.frameIndex(frame.id), 1, "frame ID survives rename and reorder");
    equal(editedIds.frameLinkId(1), base.id, "frame attachment survives link reorder");
    equal(editedIds.frameId(-1), null, "invalid frame index rejected");
    equal(editedIds.linkId(edited.joints[0].parentLink),
      elbow.id,
      "native parent index resolves to semantic parent after reorder");
    equal(editedIds.jointId(edited.joints[0].joint), wrist.id, "native joint index resolves to semantic joint");
    equal(editedIds.linkIndex("missing"), -1, "unknown ID has no runtime index");
    equal(editedIds.jointId(-1), null, "invalid index has no semantic ID");

    var legacy = new Link("legacy");
    legacy.name = "renamed legacy";
    equal(legacy.id, "legacy", "legacy identity is assigned only at construction");
    model.addLink(new Link("different name", base.id));
    model.addJoint(new Joint("different joint", JointType.Fixed, base, tool, shoulder.id));
    model.addSensor(new robotkit.model.Sensor("different sensor", "imu", 0, imu.id));
    model.addSensor(new robotkit.model.Sensor("empty ID", "imu", 0, ""));
    model.addFrame(new robotkit.model.Frame("duplicate", base, frame.id));
    model.addFrame(new robotkit.model.Frame("foreign", new Link("foreign"), ""));
    var diagnostics = RobotRuntimeCompiler.validate(model, new robotkit.profile.RobotProfile());
    check(hasDiagnostic(diagnostics, "RK_LINK_ID_DUPLICATE"), "duplicate link IDs rejected");
    check(hasDiagnostic(diagnostics, "RK_JOINT_ID_DUPLICATE"), "duplicate joint IDs rejected");
    check(hasDiagnostic(diagnostics, "RK_SENSOR_ID_DUPLICATE"), "duplicate sensor IDs rejected");
    check(hasDiagnostic(diagnostics, "RK_SENSOR_ID"), "empty semantic IDs rejected");
    check(hasDiagnostic(diagnostics, "RK_FRAME_ID_DUPLICATE"), "duplicate frame IDs rejected");
    check(hasDiagnostic(diagnostics, "RK_FRAME_ID"), "empty frame IDs rejected");
    check(hasDiagnostic(diagnostics, "RK_FRAME_LINK"), "foreign frame links rejected");
  }

  static function testCompilerDiagnosticsAndTopology():Void {
    var model = new RobotModel("diagnostic-arm");
    var base = model.addLink(new Link("base"));
    var tool = model.addLink(new Link("tool"));
    var shoulder = model.addJoint(new Joint("shoulder", JointType.Revolute, base, tool));
    shoulder.limits.lower = -1.0;
    shoulder.limits.upper = 1.0;
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    equal(blueprint.jointCount, 1, "compiler lowers a valid topology");
    equal(blueprint.linkCount, 2, "compiler preserves link count");

    var invalid = new RobotModel("invalid-arm");
    var root = invalid.addLink(new Link("root"));
    var branch = invalid.addLink(new Link("branch"));
    invalid.addLink(new Link("branch"));
    var cycle = invalid.addJoint(new Joint("cycle", JointType.Revolute, root, branch));
    cycle.limits.lower = 2.0;
    cycle.limits.upper = -2.0;
    invalid.addJoint(new Joint("cycle", JointType.Floating, branch, root));
    var diagnostics = RobotRuntimeCompiler.validate(invalid, new robotkit.profile.RobotProfile());
    check(hasDiagnostic(diagnostics, "RK_LINK_DUPLICATE"), "compiler reports duplicate link names");
    check(hasDiagnostic(diagnostics, "RK_JOINT_DUPLICATE"), "compiler reports duplicate joint names");
    check(hasDiagnostic(diagnostics, "RK_LIMITS"), "compiler reports invalid joint limits");
    check(hasDiagnostic(diagnostics, "RK_JOINT_UNSUPPORTED"), "compiler reports unsupported joint types");
    check(hasDiagnostic(diagnostics, "RK_TOPOLOGY_CYCLE"), "compiler reports topology cycles");
    check(hasDiagnostic(diagnostics, "RK_TOPOLOGY_DISCONNECTED"), "compiler reports links disconnected from the root");
    var forest = new RobotModel("forest");
    forest.addLink(new Link("left"));
    forest.addLink(new Link("right"));
    check(hasDiagnostic(RobotRuntimeCompiler.validate(forest, new robotkit.profile.RobotProfile()), "RK_TOPOLOGY_ROOT"),
      "compiler requires exactly one topology root");
    var threw = false;
    try {
      RobotRuntimeCompiler.compile(invalid, new robotkit.profile.RobotProfile());
    } catch (error:RobotCompileException) {
      threw = true;
      check(error.diagnostics.length >= 5, "compile exception retains all structured diagnostics");
      check(error.diagnostics[0].path != null && error.diagnostics[0].code != null,
        "compile diagnostics expose paths and stable codes");
    }
    check(threw, "invalid topology refuses native lowering");
  }

  static function testWorldHostComposition():Void {
    var model = new RobotModel("headless-arm");
    model.addLink(new Link("base"));
    var host = new WorldHost();
    var robot = host.addSimulatedRobot("headless-arm", model);
    var snapshot = host.step(Int64.ofInt(3000));
    check(snapshot.robot(robot.id()) != null, "worldd composes one world and one shared simulation");
    var deploymentPath = std.fs.Files.workingDirectory().toString()
      + "/robotkit/tests/fixtures/device-deployment/perception-worldd.json";
    if (!std.fs.Files.metadata(deploymentPath).isOk()) deploymentPath = std.fs.Files.workingDirectory().toString()
      + "/fixtures/device-deployment/perception-worldd.json";
    var remote = host.addRemoteRobot("worldd-camera", false, new SerialDeployment(deploymentPath));
    var pixels = std.bytes.Bytes.alloc(8 * 4 * 3);
    for (index in 0...pixels.length) pixels.set(index, 51);
    remote.onCamera(new robotkit.protocol.CameraFrameData(new CameraFrame(Int64.ofInt(42),
      "front_camera",
      "camera",
      "frame/front",
      Int64.ofInt(1),
      Int64.ofInt(10),
      Int64.ofInt(20),
      8,
      4,
      PixelFormat.RGB8),
      pixels));
    var worldObservation = false;
    for (index in 0...500) {
      host.step(Int64.ofInt(4000 + index));
      for (event in remote.events(Int64.ofInt(0), 8)) switch event {
        case robotkit.core.RobotEvent.Observation(_, value):
          if (value.sensorId == "front_camera" && value.sourceFrameId == "frame/front") worldObservation = true;
        case _:
      }
      if (worldObservation) break;
      std.time.Clock.sleep(0.005);
    }
    check(worldObservation, "worldd-hosted perception consumes subscribed remote camera frames");
    host.close();
  }

  static function testMixedSimulatedAndRemoteWorld():Void {
    var blueprint = new RobotRuntimeBlueprint(1, 2, 3);
    blueprint.addJoint(new RobotRuntimeJointBlueprint(0,
      RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE,
      0,
      1,
      -3.14,
      3.14,
      100.0));
    blueprint.addJoint(new RobotRuntimeJointBlueprint(1,
      RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE,
      1,
      2,
      -3.14,
      3.14,
      100.0));
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    var first = new SimulatedRobot("sim-a",
      simulation.addRobot(blueprint),
      "simulated A",
      ["base", "tool", "wrist"],
      ["shoulder", "wrist"]);
    var second = new SimulatedRobot("sim-b",
      simulation.addRobot(blueprint),
      "simulated B",
      ["base", "tool", "wrist"],
      ["shoulder", "wrist"]);
    var remote = new RemoteRobot("remote-c");
    var world = new RobotWorld();
    world.attach(first);
    world.attach(second);
    world.attach(remote);

    var duplicateRejected = false;
    try world.submit("sim-a",
      RobotCommand.JointTargets([robotkit.core.JointTarget.position(0, 0.1), robotkit.core.JointTarget.effort(0, 2.0)],
      null)) catch (_:Dynamic) duplicateRejected = true;
    check(duplicateRejected, "simulated adapter rejects an ambiguous atomic batch");
    world.submit("sim-a",
      RobotCommand.JointTargets([
        robotkit.core.JointTarget.position(0, 0.4),
        robotkit.core.JointTarget.position(1, -0.2)
      ],
      null));
    world.submit("sim-b", RobotCommand.JointTargets([robotkit.core.JointTarget.position(0, -0.3)], null));
    simulationHarness.step(Int64.ofInt(1000));

    var value = world.snapshot();
    var firstState = value.robot("sim-a");
    var secondState = value.robot("sim-b");
    var remoteState = value.robot("remote-c");
    check(firstState != null, "mixed world contains first simulated robot");
    check(secondState != null, "mixed world contains second simulated robot");
    check(remoteState != null, "mixed world contains remote robot");
    var firstValue:RobotSnapshot = cast firstState;
    var secondValue:RobotSnapshot = cast secondState;
    var remoteValue:RobotSnapshot = cast remoteState;
    check(Math.abs(firstValue.positions.get(0) - 0.4) < 0.000000001, "first simulated command routed independently");
    check(Math.abs(firstValue.positions.get(1) + 0.2) < 0.000000001,
      "simulated adapter applies both targets in one batch");
    check(Math.abs(secondValue.positions.get(0) + 0.3) < 0.000000001, "second simulated command routed independently");
    equal(firstValue.sourceTimestampNs, Int64.ofInt(10000000), "simulation clock reaches first robot");
    equal(secondValue.sourceTimestampNs, Int64.ofInt(10000000), "simulation clock reaches second robot");
    check(Int64.compare(firstValue.receivedTimestampNs, Int64.ofInt(1000)) > 0,
      "runtime receive clock is not simulation tick argument");
    check(Int64.compare(value.receivedTimestampNs, secondValue.receivedTimestampNs) >= 0,
      "world stamps its own publication after runtime acceptance");
    equal(value.sourceTimestampNs, Int64.ofInt(0), "mixed source clocks are not aggregated");
    equal(firstValue.sensors.length, 1, "first sample primes IMU derivative and publishes encoders plus LiDAR");
    equal(firstValue.sensors.get(0).sourceTimestampNs,
      Int64.ofInt(10000000),
      "sensor source clock matches robot source clock");
    equal(firstValue.streamSequences.length, 2, "sensor frame identity is explicit");
    var recording = new RobotRecording();
    recording.recordSnapshot(firstValue);
    recording.recordSnapshot(secondValue);
    recording.recordWorld(value);
    var replay = new ReplayRobot("sim-a", recording);
    var replayWorld = new RobotWorld();
    replayWorld.attach(replay);
    var replayInitial = replayWorld.snapshot().robot("sim-a");
    check(replayInitial != null, "replay world publishes a robot snapshot");
    var replayInitialValue:RobotSnapshot = cast replayInitial;
    equal(replayInitialValue.sourceTimestampNs, Int64.ofInt(10000000), "replay preserves source timestamps");
    check(replay.advance(), "replay advances through the same snapshot boundary");
    var replayNext = replayWorld.snapshot().robot("sim-a");
    var replayNextValue:RobotSnapshot = cast replayNext;
    check(replayNextValue != null && replayNextValue.sensors.length == 1, "replay preserves sensor frames");
    var behavior = new WorldBehaviorRunner(new HoldJointBehavior(0, 0.25));
    equal(behavior.update(first), 1, "world behavior emits a transport-neutral command");
    equal(behavior.update(first), 0, "world behavior does not repeat an unchanged snapshot");
    var replayBehavior = new WorldBehaviorRunner(new HoldJointBehavior(0, 0.25));
    equal(replayBehavior.update(replay), 1, "same behavior can consume replay state");
    replayWorld.close();
    equal(remoteValue.sourceSequence, Int64.ofInt(0), "remote state remains independently sourced");
    var remoteStatus = remote.status();
    check(switch remoteStatus {
      case RobotStatus.Disconnected:
        true;
      case _:
        false;
    }, "unconnected remote remains disconnected");

    world.close();
    simulationHarness.step(Int64.ofInt(2000));
    equal(simulation.stepIndex(), Int64.ofInt(2), "RobotWorld does not own shared simulation");
    simulationHarness.dispose();
  }

  static function testRuntimeUsesCompiledJointRate():Void {
    var model = new RobotModel("rate-limited-arm");
    var base = model.addLink(new Link("base"));
    var tool = model.addLink(new Link("tool"));
    var joint = model.addJoint(new Joint("shoulder", JointType.Revolute, base, tool));
    joint.limits.lower = -1.0;
    joint.limits.upper = 1.0;
    joint.limits.velocity = 2.0;
    model.addActuator(new Actuator("shoulder-motor", 100.0, 1.0, Transmission.SimpleTransmission(joint.id, 2.0, 0.0)));
    model.materializeLimits();
    equal(model.joints[0].limits.requireVelocity(), 0.5, "the compiled model derives its motor speed cap");
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    equal(blueprint.joints[0].maxRate, 0.5, "runtime blueprint reads the compiled joint rate");
    equal(blueprint.joints[0].maxEffort, 200.0, "runtime blueprint reads the compiled joint effort");

    var simulationHarness = new SimulationHarness(0.1);


    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    runtime.submitPosition(0, 0.8, 1);
    simulationHarness.step(Int64.ofInt(100));
    check(Math.abs(runtime.snapshot().q.get(0) - 0.05) < 0.000000001,
      "runtime applies the compiled rate limit on the first shared tick");
    simulationHarness.step(Int64.ofInt(200));
    check(Math.abs(runtime.snapshot().q.get(0) - 0.1) < 0.000000001,
      "runtime keeps advancing the same target on later shared ticks");
    simulationHarness.dispose();

    var segmentSimulationHarness = new SimulationHarness(0.1);


    var segmentSimulation = segmentSimulationHarness.simulation;
    var segmentRuntime = segmentSimulation.addRobot(blueprint);
    segmentRuntime.submitPlan(new robotkit.execution.ExecutionPlanSubmission(Int64.ofInt(1),
      Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      [0.0],
      [0.0],
      [0.0],
      [new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(200000000), [[0.0, 0.5]])]),
      1);
    segmentSimulationHarness.step(Int64.ofInt(100));
    check(segmentRuntime.snapshot().trajectoryQueueDepth == 1, "Haxe segment submission reaches native knot queue");
    segmentSimulationHarness.step(Int64.ofInt(200));
    check(Math.abs(segmentRuntime.snapshot().q.get(0) - 0.05) < 0.000000001,
      "Haxe segment submission executes polynomial target");
    segmentSimulationHarness.dispose();

    var planSimulationHarness = new SimulationHarness(0.1);


    var planSimulation = planSimulationHarness.simulation;
    var planRuntime = planSimulation.addRobot(blueprint);
    var planPath = '/tmp/robotkit-${std.process.Environment.id()}-plan-session.mcap';
    var writer = new McapRobotRecording(planPath, 1024 * 1024);
    var recorded = new RecordingRobot(new SimulatedRobot("plan-session", planRuntime, model.name, ["base", "tool"],
      ["shoulder"]),
      writer);
    var plan = new robotkit.execution.ExecutionPlanSubmission(Int64.ofInt(77),
      Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
      [0.0],
      [0.0],
      [0.0],
      [new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(200000000), [[0.0, 0.5]])],
      null,
      null,
      [0.0001],
      [0.0002],
      [0.0003],
      true,
      null,
      false,
      null,
      [0.4]);
    var portable = robotkit.protocol.PlanSubmission.fromWorld(Int64.ofInt(1), plan);
    var decodedPortable:robotkit.protocol.PlanSubmission =
      MessagePack.decode<robotkit.protocol.PlanSubmission>(MessagePack.encode(portable)).unwrap();
    equal(decodedPortable.toWorld().controlAcceleration.get(0),
      0.4,
      "wire plans preserve controlled stop acceleration independently of physical ratings");
    equal(plan.copy().controlAcceleration.get(0), 0.4, "copied plans preserve stopping limits");
    recorded.submit(RobotCommand.ExecutionPlan(plan));
    var progress:Array<String> = [];
    for (time in [100, 200, 300]) {
      planSimulationHarness.step(Int64.ofInt(time));
      var snapshot = recorded.snapshot();
      progress.push('${snapshot.sessionState}:${Int64.toStr(snapshot.activePlanId)}:'
        + '${Int64.toStr(snapshot.committedUntilNs)}:${Int64.toStr(snapshot.queueEndTimeNs)}');
    }
    check(recorded.recordingError == null, "plan session records without errors");
    writer.close();
    var loaded = McapRecordingReader.load(planPath);
    check(loaded.commands.length == 1, "MCAP retains the submitted plan command");
    switch loaded.commands[0] {
      case ExecutionPlan(replayedPlan):
        equal(replayedPlan.planId, Int64.ofInt(77), "MCAP preserves plan identity");
        equal(replayedPlan.positionTolerances.toArray()[0], 0.0001, "MCAP preserves plan start tolerances");
        check(replayedPlan.endsAtRest, "MCAP preserves declared plan completion");
        equal(replayedPlan.controlAcceleration.get(0), 0.4, "MCAP preserves controlled stop acceleration");
      case _:
        check(false, "MCAP decodes the plan command variant");
    }
    var replay = new ReplayRobot("plan-session", loaded);
    for (expected in progress) {
      var snapshot = replay.snapshot();
      var actual = '${snapshot.sessionState}:${Int64.toStr(snapshot.activePlanId)}:'
        + '${Int64.toStr(snapshot.committedUntilNs)}:${Int64.toStr(snapshot.queueEndTimeNs)}';
      equal(actual, expected, "MCAP replay preserves session progress");
      replay.advance();
    }
    replay.close();
    planSimulationHarness.dispose();
    std.fs.Files.delete(planPath).unwrap();
    std.fs.Files.delete(planPath + ".incomplete.status").unwrap();
  }

  static function testMultipleActuatorLimits():Void {
    var model = new RobotModel("dual-actuator-limits");
    var base = model.addLink(new Link("base"));
    var tool = model.addLink(new Link("tool"));
    var joint = model.addJoint(new Joint("shoulder", JointType.Revolute, base, tool));
    joint.limits.lower = -1.0;
    joint.limits.upper = 1.0;
    joint.limits.velocity = 2.0;
    var first = model.addActuator(new Actuator("first",
      100.0, 1.0, Transmission.SimpleTransmission(joint.id, 2.0, 0.0)));
    var second = model.addActuator(new Actuator("second",
      40.0,
      0.3,
      Transmission.SimpleTransmission(joint.id, -1.0, 0.0)));
    model.materializeLimits();
    var limits = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()).joints[0];
    equal(limits.maxRate, 0.3, "multiple actuators use the slowest joint rate");
    equal(limits.maxEffort, 240.0, "multiple actuators sum joint effort");
    second.transmission = Transmission.SimpleTransmission(joint.id, 1.0, 0.0);
    model.materializeLimits();
    var positive = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()).joints[0];
    equal(positive.maxRate, limits.maxRate, "negative ratio keeps the same rate limit");
    equal(positive.maxEffort, limits.maxEffort, "negative ratio keeps the same effort limit");
    var mechanical = joint.mechanicalLimits;
    if (mechanical == null) throw "The joint lost its mechanical limits";
    mechanical.velocity = 0.2;
    mechanical.effort = 200.0;
    model.materializeLimits();
    var tighter = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()).joints[0];
    equal(tighter.maxRate, 0.2, "joint rate remains the tighter claim");
    equal(tighter.maxEffort, 200.0, "joint effort remains the tighter claim");
    mechanical.velocity = 2.0;
    second.maxRate = 0.8;
    model.materializeLimits();
    equal(joint.limits.velocity, 0.5, "a rebuild can raise a formerly tighter motor cap");
    model.materializeLimits();
    equal(joint.limits.velocity, 0.5, "effective limits do not feed back into mechanical facts");
    var copied = RobotModelCodec.decode(RobotModelCodec.encode(model));
    copied.actuators[0].maxRate = 2.0;
    copied.materializeLimits();
    equal(copied.joints[0].limits.velocity, 0.8, "saved mechanical facts survive a rebuild");
    mechanical.velocity = 0.0;
    model.materializeLimits();
    equal(RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()).joints[0].maxRate,
      0.0,
      "a stated zero velocity remains a stopped joint");
  }

  /** MuJoCo check: trapped finite pressure still yields to a load exceeding pressure times area. */
  public static function testPneumaticLoadChecksMuJoCo():Void {
    var result = new RobotModel("load-check-overload");
    var root = result.addLink(new Link("base")), ram = result.addLink(new Link("ram"));
    ram.mass = 100;
    var joint = result.addJoint(new Joint("ram", JointType.Prismatic, root, ram));
    joint.axis = [0.0, 0.0, 1.0];
    joint.limits.lower = -0.2;
    joint.limits.upper = 0.2;
    var drive = new PneumaticDrive(0.032, 0.012, 0.4, 0.03, 600000, "air", "valve/a", "valve/b", false, 1, true);
    var actuator = new Actuator("cylinder",
      drive.extensionForce(),
      drive.ratedSpeed,
      Transmission.SimpleTransmission(joint.id, 1, 0));
    actuator.drive = drive;
    result.addActuator(actuator);
    var overload = new SimulationHarness(0.001, 1, robotkit.simulation.SimulationSpace.MUJOCO);
    try {
      var runtime = overload.simulation.addRobot(RobotRuntimeCompiler.compile(result,
        new robotkit.profile.RobotProfile()));
      runtime.writeDigitalOutput("valve/a", true);
      runtime.writeDigitalOutput("valve/b", false);
      overload.step();
      overload.simulation.setCylinderPressureRatio(0, 0, 0);
      for (_ in 0...250) overload.step();
      check(overload.simulation.jointSample(0, 0).get_position() < -0.001,
        "Trapped finite pressure cannot hold a load exceeding pressure times area; no position lock is added");
    } catch (error:Dynamic) {
      overload.dispose();
      throw error;
    }
    overload.dispose();
  }
}

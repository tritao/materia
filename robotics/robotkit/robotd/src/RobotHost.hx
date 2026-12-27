package robotd;

import robotd.behaviors.OscillateBehavior;
import robotkit.behavior.RobotBehavior;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotForkConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulationHarness;

class RobotHost {
  final args:Array<String>;

  public function new(args:Array<String>) {
    this.args = args;
  }

  public function run():Void {
    var current = args.copy();
    while (true) {
      var next = new RobotHost(current).runCycle();
      if (next == null) return;
      current = next;
    }
  }

  function runCycle():Null<Array<String>> {
    if (args.length > 0 && args[0] == "identify") {
      identify();
      return null;
    }
    if (args.contains("--help")) {
      println("Usage: robotd [--server [--once]] [--port=N] [--listen=IPv4] "
        + "[--robot-id=N] [--multi-joint] [--behavior=oscillate] [--in-memory] "
        + "[--deployment=FILE] [--auth=FILE] [--camera-fixture] [--camera-fixture-stream] "
        + "[--bulk-budget-bytes=N] [--help]");
      println("       robotd identify DEVICE_PATH BAUD   print the connected board's controller id");
      return null;
    }
    var authorization:Null<robotkit.auth.RobotAuthorization> = null;
    if (args.contains("--server")) {
      var authPath = optionValue("--auth=");
      if (authPath == null || authPath == "") throw "robotd requires --auth=FILE";
      authorization = new robotkit.auth.RobotAuthorization(authPath);
    }
    var requestedDeployment:Null<String> = null;
    var port = parsePort();
    var listenAddress = parseListenAddress();
    var robotId = parseRobotId();
    var bulkBudgetBytes = parseBulkBudget();
    var deploymentPath = optionValue("--deployment=");
    var perceptionFixtureModel = optionValue("--perception-fixture-model=");
    var deployment = deploymentPath == null ? null : new RobotDeployment(deploymentPath);
    if (optionValue("--serial=") != null || optionValue("--controller=") != null || optionValue("--target-error=")
      != null || optionValue("--baud=") != null) {
      throw "robotd: serial settings belong in --deployment";
    }
    if (deployment != null
      && args.contains("--multi-joint")) {
      throw "robotd: --deployment cannot be combined with --multi-joint";
    }
    if (deployment != null && !args.contains("--server")) throw "robotd: --deployment requires --server";
    if (deployment != null
      && args.contains("--in-memory")) {
      throw "robotd: --deployment cannot be combined with --in-memory";
    }
    if (perceptionFixtureModel != null
      && deployment != null) {
      throw "robotd: perception fixture requires the demo robot";
    }
    var behavior = parseBehavior();
    var multiJoint = args.contains("--multi-joint");
    var cameraFixtureStream = args.contains("--camera-fixture-stream") || perceptionFixtureModel != null;
    var cameraFixture = args.contains("--camera-fixture") || cameraFixtureStream;
    if (cameraFixture && deployment != null) throw "robotd: --camera-fixture requires the demo robot";
    // A deployment plans on its binding's model, whose actuator rates are what the step tick can drive.
    var profile = deployment?.profile ?? new robotkit.profile.RobotProfile();
    var robot = deployment?.binding?.model ?? new RobotModel(multiJoint ? "demo-forklift" : "demo-arm");
    if (deployment == null) {
      var base = robot.addLink(new Link("base"));
      if (multiJoint) {
        var leftWheel = robot.addLink(new Link("left wheel", "link/left-wheel"));
        var rightWheel = robot.addLink(new Link("right wheel", "link/right-wheel"));
        var carriage = robot.addLink(new Link("fork carriage", "link/carriage"));
        var leftWheelJoint = robot.addJoint(new Joint("left wheel joint",
          JointType.Continuous,
          base,
          leftWheel,
          "joint/left-wheel"));
        leftWheelJoint.axis = [0.0, 1.0, 0.0];
        leftWheelJoint.limits.lower = -100.0;
        leftWheelJoint.limits.upper = 100.0;
        leftWheelJoint.limits.effort = 100.0;
        leftWheelJoint.limits.maxAcceleration = 1.0;
        var rightWheelJoint = robot.addJoint(new Joint("right wheel joint",
          JointType.Continuous,
          base,
          rightWheel,
          "joint/right-wheel"));
        rightWheelJoint.axis = [0.0, 1.0, 0.0];
        rightWheelJoint.limits.lower = -100.0;
        rightWheelJoint.limits.upper = 100.0;
        rightWheelJoint.limits.effort = 100.0;
        rightWheelJoint.limits.maxAcceleration = 1.0;
        var liftJoint = robot.addJoint(new Joint("mast lift", JointType.Prismatic, base, carriage, "joint/lift"));
        liftJoint.limits.lower = 0.0;
        liftJoint.limits.upper = 1.0;
        liftJoint.limits.velocity = 2.0;
        liftJoint.limits.effort = 100.0;
        liftJoint.limits.maxAcceleration = 1.0;
        profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
          "joint/right-wheel", 0.1, 0.5),
          0.5,
          1.0,
          1.0,
          1.0);
        profile.forkMechanism = new RobotForkConfiguration("joint/lift", 1000.0, 600.0, 1.0);
      } else {
        var tool = robot.addLink(new Link("tool"));
        var shoulder = robot.addJoint(new Joint("shoulder", JointType.Revolute, base, tool));
        shoulder.limits.lower = -3.14;
        shoulder.limits.upper = 3.14;
        shoulder.limits.effort = 100.0;
      }
      var mount = robot.addFrame(new robotkit.model.Frame("sensor mount", base, "demo/sensor-mount"));
      mount.position = [0.2, 0.0, 0.0];
      for (kind in ["joint_encoder", "imu", "lidar"]) {
        var sensor = robot.addSensor(new robotkit.model.Sensor(kind, kind, 0, 'demo/$kind'));
        sensor.frame = mount;
      }
      if (cameraFixture) {
        var camera = robot.addSensor(new robotkit.model.Sensor("camera", "camera", 0, "demo/camera"));
        camera.frame = mount;
        if (cameraFixtureStream) {
          var secondCamera = robot.addSensor(new robotkit.model.Sensor("camera-right",
            "camera", 0, "demo/camera-right"));
          secondCamera.frame = mount;
          if (perceptionFixtureModel == null) {
            var oversizeCamera = robot.addSensor(new robotkit.model.Sensor("camera-oversize",
              "camera",
              0,
              "demo/camera-oversize"));
            oversizeCamera.frame = mount;
          }
        }
      }
    }
    var blueprint = RobotRuntimeCompiler.compile(robot, profile);
    if (deployment != null) {
      blueprint.ownerPeriodNs = deployment.ownerPeriodNs;
      blueprint.serialProcessingAllowanceNs = deployment.processingAllowanceNs;
      for (channel in deployment.channels) blueprint.channels.push(channel);
    }
    if (args.contains("--server")) {
      if (authorization == null) throw "robotd requires --auth=FILE";
      var serverSimulation:Null<SimulationHarness> = null;
      var serverRuntime:Null<RobotRuntime> = null;
      try {
        if (deployment != null) {
          serverRuntime = robotkit.serial.SerialRuntimeEndpoint.createRuntime(blueprint,
            deployment.serialPath,
            deployment.controller,
            deployment.binding,
            deployment.targetError,
            deployment.baud,
            deployment.linkLossTimeoutNs,
            deployment.clockSyncBoundNs);
        }
        else {
          var newServerSimulation = new SimulationHarness();
          serverSimulation = newServerSimulation;
          serverRuntime = newServerSimulation.simulation.addRobot(blueprint);
        }
        if (serverRuntime == null) throw "robotd: failed to create runtime";
        var hostedRuntime:RobotRuntime = serverRuntime;
        var fixtureTick:Null<() -> Void> = null;
        if (cameraFixtureStream) {
          var largeFixture = perceptionFixtureModel == null || args.contains("--perception-stall-large");
          var fixtureWidth = largeFixture ? 640 : 8;
          var fixtureHeight = largeFixture ? 480 : 4;
          var pixels = std.bytes.Bytes.alloc(fixtureWidth * fixtureHeight * 3);
          for (index in 0...pixels.length) pixels.set(index, perceptionFixtureModel == null ? index % 251 : 51);
          var image = new robotkit.streams.CameraImage(fixtureWidth, fixtureHeight, "rgb8", pixels);
          final oversizeImage = perceptionFixtureModel == null ? new robotkit.streams.CameraImage(1920,
            1080,
            "rgb8",
            std.bytes.Bytes.alloc(1920 * 1080 * 3)) : null;
          var fixtureSequence = std.Int64.ofInt(0);
          var nextFixtureNs = std.Int64.ofInt(0);
          fixtureTick = () -> {
            var now = nativekit.ffi.NativeKit.nk_time_now_ns();
            if (std.Int64.compare(now, nextFixtureNs) < 0) return;
            fixtureSequence = std.Int64.add(fixtureSequence, std.Int64.ofInt(1));
            var oversize = oversizeImage;
            if (oversize != null && std.Int64.compare(fixtureSequence,
              std.Int64.ofInt(1)) == 0) {
              hostedRuntime.publishCameraFrame("demo/camera-oversize",
                oversize,
                fixtureSequence,
                now,
                "camera.fixture");
            }
            hostedRuntime.publishCameraFrame("demo/camera", image, fixtureSequence, now, "camera.fixture");
            hostedRuntime.publishCameraFrame("demo/camera-right", image, fixtureSequence, now, "camera.fixture");
            nextFixtureNs = std.Int64.add(now, std.Int64.ofInt(20000000));
          };
        } else if (cameraFixture) {
          var pixels = std.bytes.Bytes.alloc(6);
          for (index in 0...6) pixels.set(index, index + 1);
          hostedRuntime.publishCameraFrame("demo/camera",
            new robotkit.streams.CameraImage(2, 1, "rgb8", pixels),
            std.Int64.ofInt(1),
            std.Int64.ofInt(1),
            "camera.fixture");
        }
        var server = new RobotServer(robot,
          blueprint,
          hostedRuntime,
          serverSimulation,
          port,
          robotId,
          authorization,
          behavior,
          listenAddress,
          bulkBudgetBytes,
          fixtureTick,
          deployment != null ? deployment.perception
          : perceptionFixtureModel == null ? [] : [new robotkit.deployment.PerceptionPipelineConfig("front_objects",
          "demo/camera",
          "object_detector",
          perceptionFixtureModel,
          robotkit.inference.InferenceSession.modelDigest(perceptionFixtureModel),
          "robotd",
          ["local", "worldd"],
          0.4,
          0.0,
          0.5)]);
        defer server.dispose();
        server.run(args.contains("--once"));
        requestedDeployment = server.nextDeployment;
      } catch (error:Exception) {
        if (serverSimulation != null) serverSimulation.dispose();
        else serverRuntime?.dispose();
        throw error;
      }
      serverRuntime?.dispose();
      serverSimulation?.dispose();
      if (requestedDeployment != null) {
        var restartArgs = [for (arg in args) if (!arg.startsWith("--deployment=") && arg != "--multi-joint" && arg
          != "--in-memory" && !arg.startsWith("--camera-fixture") && !arg.startsWith("--perception-fixture")) arg];
        restartArgs.push("--deployment=" + requestedDeployment);
        return restartArgs;
      }
      return null;
    }
    var inMemory = args.contains("--in-memory");
    var simulation:Null<SimulationHarness> = null;
    var runtime:RobotRuntime;
    if (deployment != null) {
      runtime = robotkit.serial.SerialRuntimeEndpoint.createRuntime(blueprint,
        deployment.serialPath,
        deployment.controller,
        deployment.binding,
        deployment.targetError,
        deployment.baud,
        deployment.linkLossTimeoutNs,
        deployment.clockSyncBoundNs);
    }
    else if (inMemory) {
      runtime = RobotRuntime.create(blueprint);
    }
    else {
      var newSimulation = new SimulationHarness();
      simulation = newSimulation;
      runtime = newSimulation.simulation.addRobot(blueprint);
    }
    runtime.submitPositions([0.5], 1);
    if (simulation == null) {
      runtime.start();
      std.time.Clock.sleep(0.02);
      runtime.stop();
    } else {
      simulation.step(std.Int64.ofInt(1));
    }
    var snapshot = runtime.snapshot();
    var endpoint = deployment != null ? "serial" : inMemory ? "in-memory" : "simkit";
    println('robotd: compiled ${robot.name} with ${blueprint.jointCount} joints via $endpoint; '
      + 'native position=${snapshot.q.get(0)}');
    runtime.dispose();
    simulation?.dispose();
    return null;
  }

  /** `robotd identify DEVICE_PATH BAUD`: prints the unique id of the board on a serial port. */
  function identify():Void {
    if (args.length != 3) throw "usage: robotd identify DEVICE_PATH BAUD";
    var baud = (switch Int.parse(args[2].trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    if (baud == null || (switch baud {
      case 115200 | 230400 | 460800 | 921600: false;
      default: true;
    })) {
      throw "robotd: identify baud must be one of 115200, 230400, 460800, 921600";
    }
    println(robotkit.serial.SerialRuntimeEndpoint.identify(args[1], baud));
  }

  function parsePort():Int {
    for (arg in args) {
      if (arg.startsWith("--port=")) {
        var value = (switch Int.parse(arg.removePrefix("--port=").trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (value == null || value <= 0 || value > 65535) throw "robotd: --port requires an integer from 1 to 65535";
        return value;
      }
    }
    return 17890;
  }

  function parseBulkBudget():Int {
    var raw = optionValue("--bulk-budget-bytes=");
    if (raw == null) return 0;
    var value = (switch Int.parse(raw.trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    if (value == null || value <= 0 || value > 4 * 1024 * 1024 - OutboundScheduler.MIN_ESSENTIAL_RESERVE)
      throw "robotd: --bulk-budget-bytes must leave at least 65536 bytes for essential traffic";
    return value;
  }

  static function isDecimal(text:String):Bool {
    var bytes = text.utf8Bytes();
    for (i in 0...bytes.length) {
      var code = bytes.get(i);
      if (code < "0".code || code > "9".code) return false;
    }
    return bytes.length > 0;
  }

  function parseListenAddress():String {
    var value = optionValue("--listen=");
    if (value == null) return "127.0.0.1";
    var parts = value.split(".");
    if (parts.length != 4) throw "robotd: --listen requires an IPv4 address";
    for (part in parts) {
      if (part == ""
        || part.byteLength() > 3 || !isDecimal(part)) {
        throw "robotd: --listen requires an IPv4 address";
      }
      var octet = (switch Int.parse(part.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (octet == null || octet > 255) throw "robotd: --listen requires an IPv4 address";
    }
    return value;
  }

  function parseRobotId():Int {
    for (arg in args) {
      if (arg.startsWith("--robot-id=")) {
        var value = (switch Int.parse(arg.removePrefix("--robot-id=").trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (value == null || value <= 0) throw "robotd: --robot-id requires a positive integer";
        return value;
      }
    }
    return 1;
  }

  function optionValue(prefix:String):Null<String> {
    for (arg in args) {
      if (arg.startsWith(prefix)) return arg.removePrefix(prefix).trim();
    }
    return null;
  }

  function parseBehavior():Null<RobotBehavior> {
    for (arg in args) {
      if (!arg.startsWith("--behavior=")) continue;
      return switch (arg.removePrefix("--behavior=")) {
        case "oscillate":
          new OscillateBehavior();
        case value:
          throw 'robotd: unsupported behavior "$value"';
      };
    }
    return null;
  }
}

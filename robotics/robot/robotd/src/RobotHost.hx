package robotd;

import materia.robot.behavior.RobotBehavior;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotForkConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import robotd.behaviors.OscillateBehavior;

class RobotHost {

  public function new(final args:Array<String>) {}

  public function run():Void {
    var current = args.copy();
    while (true) {
      final next = RobotHost(current).runCycle();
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
    var authorization:Null<materia.robot.auth.RobotAuthorization> = null;
    if (args.contains("--server")) {
      final authPath = optionValue("--auth=");
      if (authPath == null || authPath == "") throw "robotd requires --auth=FILE";
      authorization = materia.robot.auth.RobotAuthorization(authPath);
    }
    var requestedDeployment:Null<String> = null;
    final port = parsePort();
    final listenAddress = parseListenAddress();
    final robotId = parseRobotId();
    final bulkBudgetBytes = parseBulkBudget();
    final deploymentPath = optionValue("--deployment=");
    final perceptionFixtureModel = optionValue("--perception-fixture-model=");
    final deployment = deploymentPath == null ? null : RobotDeployment(deploymentPath);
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
    final behavior = parseBehavior();
    final multiJoint = args.contains("--multi-joint");
    final cameraFixtureStream = args.contains("--camera-fixture-stream") || perceptionFixtureModel != null;
    final cameraFixture = args.contains("--camera-fixture") || cameraFixtureStream;
    if (cameraFixture && deployment != null) throw "robotd: --camera-fixture requires the demo robot";
    // A deployment plans on its binding's model, whose actuator rates are what the step tick can drive.
    final profile = deployment?.profile ?? materia.robot.profile.RobotProfile();
    final robot = deployment?.binding?.model ?? RobotModel(multiJoint ? "demo-forklift" : "demo-arm");
    if (deployment == null) {
      final base = robot.addLink(Link("base"));
      if (multiJoint) {
        final leftWheel = robot.addLink(Link("left wheel", "link/left-wheel"));
        final rightWheel = robot.addLink(Link("right wheel", "link/right-wheel"));
        final carriage = robot.addLink(Link("fork carriage", "link/carriage"));
        final leftWheelJoint = robot.addJoint(Joint("left wheel joint",
          JointType.Continuous,
          base,
          leftWheel,
          "joint/left-wheel"));
        leftWheelJoint.axis = [0.0, 1.0, 0.0];
        leftWheelJoint.limits.lower = -100.0;
        leftWheelJoint.limits.upper = 100.0;
        leftWheelJoint.limits.effort = 100.0;
        leftWheelJoint.limits.maxAcceleration = 1.0;
        final rightWheelJoint = robot.addJoint(Joint("right wheel joint",
          JointType.Continuous,
          base,
          rightWheel,
          "joint/right-wheel"));
        rightWheelJoint.axis = [0.0, 1.0, 0.0];
        rightWheelJoint.limits.lower = -100.0;
        rightWheelJoint.limits.upper = 100.0;
        rightWheelJoint.limits.effort = 100.0;
        rightWheelJoint.limits.maxAcceleration = 1.0;
        final liftJoint = robot.addJoint(Joint("mast lift", JointType.Prismatic, base, carriage, "joint/lift"));
        liftJoint.limits.lower = 0.0;
        liftJoint.limits.upper = 1.0;
        liftJoint.limits.velocity = 2.0;
        liftJoint.limits.effort = 100.0;
        liftJoint.limits.maxAcceleration = 1.0;
        profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
          "joint/right-wheel", 0.1, 0.5),
          0.5,
          1.0,
          1.0,
          1.0);
        profile.forkMechanism = RobotForkConfiguration("joint/lift", 1000.0, 600.0, 1.0);
      } else {
        final tool = robot.addLink(Link("tool"));
        final shoulder = robot.addJoint(Joint("shoulder", JointType.Revolute, base, tool));
        shoulder.limits.lower = -3.14;
        shoulder.limits.upper = 3.14;
        shoulder.limits.effort = 100.0;
      }
      final mount = robot.addFrame(materia.robot.model.Frame("sensor mount", base, "demo/sensor-mount"));
      mount.position = [0.2, 0.0, 0.0];
      for (kind in ["joint_encoder", "imu", "lidar"]) {
        final sensor = robot.addSensor(materia.robot.model.Sensor(kind, kind, 0, 'demo/$kind'));
        sensor.frame = mount;
      }
      if (cameraFixture) {
        final camera = robot.addSensor(materia.robot.model.Sensor("camera", "camera", 0, "demo/camera"));
        camera.frame = mount;
        if (cameraFixtureStream) {
          final secondCamera = robot.addSensor(materia.robot.model.Sensor("camera-right",
            "camera", 0, "demo/camera-right"));
          secondCamera.frame = mount;
          if (perceptionFixtureModel == null) {
            final oversizeCamera = robot.addSensor(materia.robot.model.Sensor("camera-oversize",
              "camera",
              0,
              "demo/camera-oversize"));
            oversizeCamera.frame = mount;
          }
        }
      }
    }
    final blueprint = RobotRuntimeCompiler.compile(robot, profile);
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
          serverRuntime = materia.robot.serial.SerialRuntimeEndpoint.createRuntime(blueprint,
            deployment.serialPath,
            deployment.controller,
            deployment.binding,
            deployment.targetError,
            {
              baud: deployment.baud,
              linkLossTimeoutNs: deployment.linkLossTimeoutNs,
              clockSyncBoundNs: deployment.clockSyncBoundNs
            });
        }
        else {
          final newServerSimulation = SimulationHarness();
          serverSimulation = newServerSimulation;
          serverRuntime = newServerSimulation.simulation.addRobot(blueprint);
        }
        if (serverRuntime == null) throw "robotd: failed to create runtime";
        final hostedRuntime:RobotRuntime = serverRuntime;
        var fixtureTick:Null<() -> Void> = null;
        if (cameraFixtureStream) {
          final largeFixture = perceptionFixtureModel == null || args.contains("--perception-stall-large");
          final fixtureWidth = largeFixture ? 640 : 8;
          final fixtureHeight = largeFixture ? 480 : 4;
          final pixels = std.bytes.Bytes.alloc(fixtureWidth * fixtureHeight * 3);
          for (index in 0...pixels.length) pixels.set(index, perceptionFixtureModel == null ? index % 251 : 51);
          final image = materia.robot.streams.CameraImage(fixtureWidth, fixtureHeight, "rgb8", pixels);
          final oversizeImage = perceptionFixtureModel == null ? materia.robot.streams.CameraImage(1920,
            1080,
            "rgb8",
            std.bytes.Bytes.alloc(1920 * 1080 * 3)) : null;
          var fixtureSequence = std.Int64.ofInt(0);
          var nextFixtureNs = std.Int64.ofInt(0);
          fixtureTick = () -> {
            final now = nativekit.ffi.NativeKit.nk_time_now_ns();
            if (std.Int64.compare(now, nextFixtureNs) < 0) return;
            fixtureSequence = std.Int64.add(fixtureSequence, std.Int64.ofInt(1));
            final oversize = oversizeImage;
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
          final pixels = std.bytes.Bytes.alloc(6);
          for (index in 0...6) pixels.set(index, index + 1);
          hostedRuntime.publishCameraFrame("demo/camera",
            materia.robot.streams.CameraImage(2, 1, "rgb8", pixels),
            std.Int64.ofInt(1),
            std.Int64.ofInt(1),
            "camera.fixture");
        }
        final server = RobotServer(robot,
          blueprint,
          hostedRuntime,
          serverSimulation,
          {
            port: port,
            robotId: robotId,
            authorization: authorization,
            listenAddress: listenAddress,
            bulkBudgetBytes: bulkBudgetBytes
          },
          {
            behavior: behavior,
            fixtureTick: fixtureTick,
            perceptionConfigs: if (deployment != null) deployment.perception else if (perceptionFixtureModel == null) []
              else [materia.robot.deployment.PerceptionPipelineConfig("front_objects", "demo/camera", "object_detector",
              {
                path: perceptionFixtureModel,
                sha256: materia.robot.inference.InferenceSession.modelDigest(perceptionFixtureModel)
              }, {
                host: "robotd",
                consumers: ["local", "worldd"]
              }, {
                scoreThreshold: 0.4,
                maxRateHz: 0.0,
                iouThreshold: 0.5
              })]
          });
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
        final restartArgs = [for (arg in args) if (!arg.startsWith("--deployment=") && arg != "--multi-joint" && arg
          != "--in-memory" && !arg.startsWith("--camera-fixture") && !arg.startsWith("--perception-fixture")) arg];
        restartArgs.push("--deployment=" + requestedDeployment);
        return restartArgs;
      }
      return null;
    }
    final inMemory = args.contains("--in-memory");
    var simulation:Null<SimulationHarness> = null;
    var runtime:RobotRuntime;
    if (deployment != null) {
      runtime = materia.robot.serial.SerialRuntimeEndpoint.createRuntime(blueprint,
        deployment.serialPath,
        deployment.controller,
        deployment.binding,
        deployment.targetError,
        {
          baud: deployment.baud,
          linkLossTimeoutNs: deployment.linkLossTimeoutNs,
          clockSyncBoundNs: deployment.clockSyncBoundNs
        });
    }
    else if (inMemory) {
      runtime = RobotRuntime.create(blueprint);
    }
    else {
      final newSimulation = SimulationHarness();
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
    final snapshot = runtime.snapshot();
    final endpoint = if (deployment != null) "serial" else if (inMemory) "in-memory" else "simkit";
    println('robotd: compiled ${robot.name} with ${blueprint.jointCount} joints via $endpoint; '
      + 'native position=${snapshot.q.get(0)}');
    runtime.dispose();
    simulation?.dispose();
    return null;
  }

  /** `robotd identify DEVICE_PATH BAUD`: prints the unique id of the board on a serial port. */
  function identify():Void {
    if (args.length != 3) throw "usage: robotd identify DEVICE_PATH BAUD";
    final baud = (switch Int.parse(args[2].trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    if (baud == null || (switch baud {
      case 115200 | 230400 | 460800 | 921600: false;
      default: true;
    })) {
      throw "robotd: identify baud must be one of 115200, 230400, 460800, 921600";
    }
    println(materia.robot.serial.SerialRuntimeEndpoint.identify(args[1], baud));
  }

  function parsePort():Int {
    for (arg in args) {
      if (arg.startsWith("--port=")) {
        final value = (switch Int.parse(arg.removePrefix("--port=").trim()) {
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
    final raw = optionValue("--bulk-budget-bytes=");
    if (raw == null) return 0;
    final value = (switch Int.parse(raw.trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    if (value == null || value <= 0 || value > 4 * 1024 * 1024 - OutboundScheduler.MIN_ESSENTIAL_RESERVE)
      throw "robotd: --bulk-budget-bytes must leave at least 65536 bytes for essential traffic";
    return value;
  }

  static function isDecimal(text:String):Bool {
    final bytes = text.utf8Bytes();
    for (i in 0...bytes.length) {
      final code = bytes.get(i);
      if (code < "0".code || code > "9".code) return false;
    }
    return bytes.length > 0;
  }

  function parseListenAddress():String {
    final value = optionValue("--listen=");
    if (value == null) return "127.0.0.1";
    final parts = value.split(".");
    if (parts.length != 4) throw "robotd: --listen requires an IPv4 address";
    for (part in parts) {
      if (part == ""
        || part.byteLength() > 3 || !isDecimal(part)) {
        throw "robotd: --listen requires an IPv4 address";
      }
      final octet = (switch Int.parse(part.trim()) {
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
        final value = (switch Int.parse(arg.removePrefix("--robot-id=").trim()) {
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
          OscillateBehavior();
        case value:
          throw 'robotd: unsupported behavior "$value"';
      };
    }
    return null;
  }
}

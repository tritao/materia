package tests;

import materia.robot.device.DeviceLayout;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.scenarios.HydraulicRuntimeTests;
import materia.robot.scenarios.PassiveJointRuntimeTests;
import materia.robot.scenarios.SimulationPoseResetTests;
import materia.robot.scenarios.WallFinishingScenarioTests;
import std.test.Shards;
import tests.RobotWorldTestSupport.jsonSet;

class RobotWorldTests {
  static var assertions = 0;

  /** Rewrite authored current models/layouts through their codecs; unsupported versions stay rejection fixtures. */
  static function regenerateFixtures(directory:String):Void {
    for (name in [for (_e in std.fs.Files.list(directory).unwrap()) _e.name]) {
      final path = directory + "/" + name;
      if ((switch std.fs.Files.metadata(path) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) {
        regenerateFixtures(path);
      }
      else if (name.endsWith(".json")) {
        final value = std.json.Json.parse(std.fs.Files.readText(path).unwrap()).unwrap().asObject();
        if (value == null) continue;
        if (value.has("version") && value.has("value")
          && std.fs.Files.readText(path).unwrap().contains('"1:schemaVersion",' + RobotModel.CURRENT_VERSION)) {
          final model = RobotModelCodec.decode(std.fs.Files.read(path).unwrap());
          std.fs.Files.write(path, RobotModelCodec.encode(model)).unwrap();
        } else if (value.int("schemaVersion") == 6 && value.has("device")) {
          final profile = materia.robot.profile.RobotProfileCodec.fromJson(value.field("profile"));
          std.fs.Files.writeText(path,
            std.json.Json.print(jsonSet(value, "profile", materia.robot.profile.RobotProfileCodec.toJson(profile))))
            .unwrap();
        } else if (value.int("schemaVersion") == DeviceLayout.VERSION && value.has("channels")
          && !value.has("device") && !value.has("model")) {
          final layout = DeviceLayout.decode(std.fs.Files.read(path).unwrap());
          std.fs.Files.write(path, DeviceLayout.encode(layout)).unwrap();
        }
      }
    }
  }

  public static function main():Void {
    if (std.process.Environment.variable("ROBOTKIT_REGENERATE_FIXTURES") == "1") {
      var root = std.fs.Files.workingDirectory().toString();
      if (!std.fs.Files.metadata(root + "/robotics/robot/tests/fixtures").isOk()) root += "/../..";
      regenerateFixtures(root + "/robotics/robot/tests/fixtures");
      regenerateFixtures(root + "/robotics/robot/deployment/bench-nucleo-g474re");
      println("Current RobotKit fixtures regenerated");
      return;
    }
    if (std.process.Environment.variable("ROBOTKIT_ONLY") == "stepper-quantization") {
      StepperQuantizationTests.run();
      return;
    }
    if (std.process.Environment.variable("ROBOTKIT_ONLY") == "runtime-endpoint") {
      println('Runtime endpoint passed (${RuntimeEndpointTests.run()} assertions)');
      return;
    }
    if (std.process.Environment.variable("ROBOTKIT_ONLY") == "peripherals") {
      final count = HeaterDeviceTests.run() + WeldChannelTests.run();
      println('Device peripherals passed ($count assertions)');
      return;
    }
    if (std.process.Environment.variable("ROBOTKIT_ONLY") == "device-binding") {
      println('Device binding passed (${DeviceBindingTests.run()} assertions)');
      return;
    }
    if (std.process.Environment.variable("ROBOTKIT_ONLY") == "clearance") {
      ClearanceTests.run();
      return;
    }
    if (std.process.Environment.variable("ROBOTKIT_ONLY") == "wall-finishing") {
      println('Wall finishing passed (${WallFinishingScenarioTests.run()} assertions)');
      return;
    }
    // ROBOTKIT_ONLY=construction runs just the construction skills (they plan arm motions through MotionKit).
    if (std.process.Environment.variable("ROBOTKIT_ONLY") == "construction") {
      println('RobotKit construction skills passed (${ConstructionSkillTests.run()} assertions)');
      return;
    }
    final everything = Shards.run([{name: "RobotWorldCore", run: runCore, weight: 4.0},
      {name: "ExcavatorTests", run: () -> assertions += ExcavatorTests.run(), weight: 2.0},
      {name: "FloorMapTests", run: FloorMapTests.main, weight: 0.5},
      {name: "JointRouteTests", run: JointRouteTests.main, weight: 0.5},
      {name: "ClockObservationTests", run: ClockObservationTests.run, weight: 0.5},
      {name: "DriveLoadTests", run: DriveLoadTests.main, weight: 0.2},
      {name: "ToolCapabilityMain", run: ToolCapabilityMain.main, weight: 1.0},
      {name: "FasteningAndKinematicCellTests",
      run: () -> {
        FasteningMonitorTests.run();
        FasteningRetentionTests.run();
        KinematicCellTests.run();
      },
        weight: 0.3}]);
    if (everything) println('RobotKit world tests passed ($assertions assertions)');
  }

  static function testSimulationFidelity():Void {
    final space =
      materia.robot.simulation.SimulationSpace.create(materia.robot.simulation.SimulationSpace.DETERMINISTIC, 0.01);
    if (space.session.fidelity != nativekit.sim.SimulationFidelity.Test || !space.session.modelLayers.testDynamics) {
      space.dispose();
      throw "deterministic backend declares diagnostic Test fidelity";
    }
    space.dispose();
    assertions++;
    final explicit =
      materia.robot.simulation.SimulationSpace.create(materia.robot.simulation.SimulationSpace.DETERMINISTIC,
      0.01,
      1,
      {fidelity: nativekit.sim.SimulationFidelity.Test});
    if (explicit.session.fidelity != nativekit.sim.SimulationFidelity.Test) {
      explicit.dispose();
      throw "explicit Test selection agrees with deterministic backend default";
    }
    explicit.dispose();
    assertions++;
    for (level in [
      nativekit.sim.SimulationFidelity.Physical,
      nativekit.sim.SimulationFidelity.Ideal,
      nativekit.sim.SimulationFidelity.Kinematic
    ]) {
      var rejected = false;
      try {
        final unsupported =
          materia.robot.simulation.SimulationSpace.create(materia.robot.simulation.SimulationSpace.DETERMINISTIC,
          0.01,
          1,
          {fidelity: level});
        unsupported.dispose();
      } catch (_:Exception) {
        rejected = true;
      }
      if (!rejected) throw "SimulationSpace forwards explicit fidelity and rejects unsupported execution";
      assertions++;
    }
    var unknownRejected = false;
    try {
      final unsupported = materia.robot.simulation.SimulationSpace.create(99, 0.01);
      unsupported.dispose();
    } catch (_:Exception) {
      unknownRejected = true;
    }
    if (!unknownRejected) throw "unknown backend must not silently select deterministic execution";
    assertions++;
  }

  static function runCore():Void {
    MotorHoldTests.run();
    SimulationIntegrationLevelTests.run();
    testSimulationFidelity();
    assertions += SensorStreamTests.run();
    assertions += ForceTorqueMeasurementTests.run();
    assertions += RobotAuthorizationTests.run();
    assertions += RuntimeEndpointTests.run();
    assertions += StepperQuantizationTests.run();
    assertions += WorldCoreAndRecordingTests.run();
    assertions += ModelCodecAndImportTests.run();
    assertions += LocalizationAndPerceptionTests.run();
    assertions += MobileDriveAndNavigationTests.run();
    assertions += MaterialHandlingAndSafetyTests.run();
    assertions += SensorsAndProtocolTests.run();
    assertions += SerialProcessAndRuntimeWorldTests.run();
    PositionStiffnessTests.run();
    SimulationPoseResetTests.run(0);
    SimulationPoseResetTests.coupledLimits();
    assertions += DeviceBindingTests.run();
    SharedSessionTests.run();
    assertions += PassiveJointRuntimeTests.run(0);
    assertions += HydraulicRuntimeTests.run(0);
    assertions += HydraulicRuntimeTests.pressureLoss(0);
    assertions += SpatialTests.run();
    assertions += KinematicsTests.run();
    assertions += ClearanceTests.run();
    assertions += ToolTests.run();
    assertions += ProcessTests.run();
    assertions += WeldChannelTests.run();
    assertions += HeaterDeviceTests.run();
    assertions += WorkTests.run();
    assertions += PerceptionTests.run();
    assertions += PerceptionInferenceTests.run();
    assertions += RobotEventTests.run();
    assertions += ClockMappingTests.run();
    assertions += PlacementTests.run();
    assertions += WallFinishingScenarioTests.run();
    assertions += ConstructionSkillTests.run();
    assertions += TerrainTests.run();
  }
}

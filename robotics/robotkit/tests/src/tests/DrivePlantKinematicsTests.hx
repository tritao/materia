package tests;

import robotkit.autonomy.mobile.HolonomicOdometry;
import robotkit.autonomy.mobile.MobileBase;
import robotkit.core.RobotCommand;
import robotkit.core.RobotSnapshot;
import robotkit.core.SensorFrame;
import robotkit.core.StopMode;
import robotkit.mobile.Twist2;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Sensor;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.DifferentialDrivePlant;
import robotkit.simulation.HolonomicDrivePlant;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Pose2;
import std.Int64;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;

/** Differential and holonomic drive plants against their analytic motion. */
class DrivePlantKinematicsTests {
  public static function run():Void {
    testDifferentialDrivePlantKinematics();
    testHolonomicDrivePlantKinematics();
  }

  static function testDifferentialDrivePlantKinematics():Void {
    var profile = new robotkit.profile.RobotProfile();
    var model = new RobotModel("plant-kinematics");
    var baseLink = model.addLink(new Link("base", "link/base"));
    var leftLink = model.addLink(new Link("left wheel", "link/left-wheel"));
    var rightLink = model.addLink(new Link("right wheel", "link/right-wheel"));
    var left = new Joint("left wheel", JointType.Continuous, baseLink, leftLink, "joint/left-wheel") {
      axis = [0.0, 1.0, 0.0],
      limits = new JointLimits(-1000.0, 1000.0, 10.0, 100.0)
    };
    model.addJoint(left);
    var right = new Joint("right wheel", JointType.Continuous, baseLink, rightLink, "joint/right-wheel") {
      axis = [0.0, 1.0, 0.0],
      limits = new JointLimits(-1000.0, 1000.0, 10.0, 100.0)
    };
    model.addJoint(right);
    profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      0.8,
      1.5,
      100.0,
      100.0);
    var imu = model.addSensor(new Sensor("base imu", "imu", 0.0, "sensor/imu"));
    imu.frame = model.addFrame(new Frame("imu mount", baseLink, "frame/imu"));
    var blueprint = RobotRuntimeCompiler.compile(model, profile);
    var simulationHarness = new SimulationHarness(0.02);

    var simulation = simulationHarness.simulation;
    var robot = new SimulatedRobot("plant-kinematics",
      simulation.addRobot(blueprint),
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var base = MobileBase.fromBlueprint(robot, blueprint);
    var startYaw = 0.5;
    simulationHarness.teleportRobot(0, [1.0, 2.0, 0.3], [0.0, 0.0, Math.sin(startYaw * 0.5), Math.cos(startYaw * 0.5)]);
    var plant = new DifferentialDrivePlant(simulationHarness, 0, base);
    check(Math.abs(plant.pose.x - 1.0) < 1e-9 && Math.abs(plant.pose.y - 2.0) < 1e-9
      && Math.abs(plant.pose.yaw - startYaw) < 1e-9 && Math.abs(plant.baseHeight - 0.3) < 1e-9,
      "DifferentialDrivePlant starts from the simulated base pose and authored height");
    var tick = 1;
    function imuFrame(snapshot:RobotSnapshot):Null<SensorFrame> {
      for (index in 0...snapshot.sensors.length) {
        if (snapshot.sensors.get(index).sensorId
          == "sensor/imu") {
          return snapshot.sensors.get(index);
        }
      }
      return null; // Unpublished while the derivative is priming.
    }
    function imuSequence(snapshot:RobotSnapshot):Int64 {
      var frame = imuFrame(snapshot);
      return frame?.sequence ?? Int64.ofInt(0);
    }
    function imuValue(snapshot:RobotSnapshot, index:Int):Float {
      var frame = imuFrame(snapshot);
      if (frame == null) throw "IMU sample was not published";
      return frame.values.get(index);
    }
    // Straight line: 0.5 m/s is 5 rad/s on each 0.1 m wheel, so ten 0.02 s
    // ticks roll 0.1 m along the heading.
    base.command(new Twist2(0.5, 0.0));
    var firstImu = imuSequence(plant.step(Int64.ofInt(tick++)));
    var snapshot = plant.step(Int64.ofInt(tick++));
    for (_ in 0...8) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - (1.0 + 0.1 * Math.cos(startYaw))) < 1e-9
      && Math.abs(plant.pose.y - (2.0 + 0.1 * Math.sin(startYaw))) < 1e-9 && Math.abs(plant.pose.yaw - startYaw) < 1e-9,
      "DifferentialDrivePlant rolls equal wheel rates straight along the heading for v*dt per tick");
    var physics = simulation.robotPose(0);
    check(Math.abs(physics.position[0] - plant.pose.x) < 1e-6
      && Math.abs(physics.position[1] - plant.pose.y) < 1e-6 && Math.abs(physics.position[2] - 0.3) < 1e-6,
      "DifferentialDrivePlant drives the physics base and preserves its authored height");
    check(Int64.compare(imuSequence(snapshot), Int64.add(firstImu, Int64.ofInt(9))) == 0,
      "IMU keeps publishing every tick while the plant drives the base");
    check(Math.abs(imuValue(snapshot, 2)) < 1e-4 && Math.abs(imuValue(snapshot,
      3)) < 1e-2 && Math.abs(imuValue(snapshot, 4)) < 1e-2 && Math.abs(imuValue(snapshot,
      5) - 9.81) < 1e-6,
      "IMU measures a straight constant-speed run as no rotation and no acceleration");

    // Turn sign: a positive yaw rate spins the right wheel forward and turns
    // counter-clockwise at (vr - vl) / track.
    base.command(new Twist2(0.0, 1.0));
    var turnStart = plant.pose;
    for (_ in 0...10) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(Pose2.wrapAngle(plant.pose.yaw - turnStart.yaw) - 0.2) < 1e-9
      && Math.abs(plant.pose.x - turnStart.x) < 1e-9 && Math.abs(plant.pose.y - turnStart.y) < 1e-9,
      "DifferentialDrivePlant turns in place counter-clockwise at (vr-vl)/track");
    check(Math.abs(imuValue(snapshot, 2) - 1.0) < 1e-3 && Math.abs(imuValue(snapshot, 0)) < 1e-4
      && Math.abs(imuValue(snapshot,
      1)) < 1e-4 && Math.abs(imuValue(snapshot,
      3)) < 1e-2 && Math.abs(imuValue(snapshot,
      4)) < 1e-2,
      "IMU gyro reads the in-place turn rate with no linear acceleration");

    // An arc at 0.5 m/s and 1 rad/s pulls the IMU 0.5 m/s^2 to the left.
    base.command(new Twist2(0.5, 1.0));
    for (_ in 0...5) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(imuValue(snapshot, 2) - 1.0) < 1e-3 && Math.abs(imuValue(snapshot, 3)) < 2e-2
      && Math.abs(imuValue(snapshot,
      4) - 0.5) < 2e-2,
      "IMU measures the arc's yaw rate and centripetal acceleration");

    // Combined motion is scaled before submission, preserving curvature at the wheel ceiling.
    base.command(new Twist2(0.8, 1.5));
    var saturatedStart = plant.pose;
    plant.step(Int64.ofInt(tick++));
    var expectedSaturated = saturatedStart.integrateDisplacement((4.25 / 1.175 + 10.0) * 0.1 * 0.02 * 0.5,
      (10.0 - 4.25 / 1.175) * 0.1 * 0.02 / 0.5);
    check(Math.abs(plant.pose.x - expectedSaturated.x) < 1e-9
      && Math.abs(plant.pose.y - expectedSaturated.y) < 1e-9 && Math.abs(plant.pose.yaw - expectedSaturated.yaw) < 1e-9
      && Math.abs(plant.appliedWheelRates().right - 10.0) < 1e-12,
      "DifferentialDrivePlant preserves curvature within the compiled wheel envelope");

    // Wheel targets submitted straight to the robot, bypassing MobileBase,
    // drive the chassis on the tick they are applied.
    base.stop();
    plant.step(Int64.ofInt(tick++));
    var directStart = plant.pose;
    robot.submit(RobotCommand.JointTargets([
      robotkit.core.JointTarget.velocity(0, 3.0),
      robotkit.core.JointTarget.velocity(1, 3.0)
    ],
      null));
    plant.step(Int64.ofInt(tick++));
    var directExpected = directStart.integrateDisplacement(3.0 * 0.1 * 0.02, 0.0);
    check(base.currentCommand().linear == 0.0
      && Math.abs(plant.pose.x - directExpected.x) < 1e-9 && Math.abs(plant.pose.y - directExpected.y) < 1e-9,
      "DifferentialDrivePlant moves with wheel targets submitted directly to the robot");

    // A stop issued directly on the robot halts the chassis on the tick the
    // runtime applies it, even though MobileBase still caches its last command.
    base.command(new Twist2(0.5, 0.0));
    plant.step(Int64.ofInt(tick++));
    robot.stop(StopMode.Emergency);
    var stopped = plant.pose;
    for (_ in 0...4) plant.step(Int64.ofInt(tick++));
    check(base.currentCommand().linear > 0.0
      && Math.abs(plant.pose.x - stopped.x) < 1e-12 && Math.abs(plant.pose.y - stopped.y) < 1e-12,
      "DifferentialDrivePlant does not move a robot under a direct emergency stop");
    robot.resetSafety();
    for (_ in 0...3) plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - stopped.x) < 1e-12 && Math.abs(plant.pose.y - stopped.y) < 1e-12,
      "DifferentialDrivePlant ignores the stale cached command after a safety reset");
    base.command(new Twist2(0.5, 0.0));
    for (_ in 0...3) plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - stopped.x) > 1e-3, "DifferentialDrivePlant moves again after a new command");
    robot.stop(StopMode.Normal);
    var normalStopped = plant.pose;
    for (_ in 0...4) snapshot = plant.step(Int64.ofInt(tick++));
    check(base.currentCommand().linear > 0.0 && Math.abs(plant.pose.x - normalStopped.x) < 1e-12
      && Math.abs(plant.pose.y
      - normalStopped.y) < 1e-12 && snapshot.velocities.get(0) == 0.0 && snapshot.velocities.get(1) == 0.0,
      "DifferentialDrivePlant and the wheels stop during a direct normal stop");

    // Driving and teleporting never replace the reset pose chosen at add time.
    simulationHarness.resetRobot(0);
    simulationHarness.step(Int64.ofInt(tick++));
    var reset = simulation.robotPose(0);
    check(Math.abs(reset.position[0]) < 1e-6 && Math.abs(reset.position[1]) < 1e-6
      && Math.abs(reset.position[2]) < 1e-6,
      "resetRobot restores the addRobot default pose after driving and teleporting");
    robot.close();
    simulationHarness.dispose();
  }

  static function testHolonomicDrivePlantKinematics():Void {
    var profile = new robotkit.profile.RobotProfile();
    var model = new RobotModel("omni-plant-kinematics");
    var baseLink = model.addLink(new Link("base", "link/base"));
    var wheelRadius = 0.05, baseRadius = 0.3;
    var wheelIds:Array<String> = [];
    for (i in 0...3) {
      var wheel = model.addLink(new Link('wheel$i', 'link/wheel$i'));
      var joint = new Joint('wheel$i', JointType.Continuous, baseLink, wheel, 'joint/wheel$i');
      joint.limits = new JointLimits(-1000.0, 1000.0, 10.0, 100.0);
      model.addJoint(joint);
      wheelIds.push(joint.id);
    }
    profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Holonomic(wheelIds, wheelRadius,
      baseRadius),
      0.8,
      1.5,
      100.0,
      100.0);
    var imu = model.addSensor(new Sensor("base imu", "imu", 0.0, "sensor/imu"));
    imu.frame = model.addFrame(new Frame("imu mount", baseLink, "frame/imu"));
    var blueprint = RobotRuntimeCompiler.compile(model, profile);
    var simulationHarness = new SimulationHarness(0.02);

    var simulation = simulationHarness.simulation;
    var robot = new SimulatedRobot("omni-plant-kinematics",
      simulation.addRobot(blueprint),
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var base = MobileBase.fromBlueprint(robot, blueprint);
    var startYaw = 0.5;
    simulationHarness.teleportRobot(0, [1.0, 2.0, 0.3], [0.0, 0.0, Math.sin(startYaw * 0.5), Math.cos(startYaw * 0.5)]);
    var plant = new HolonomicDrivePlant(simulationHarness, 0, base);
    check(Math.abs(plant.pose.x - 1.0) < 1e-9 && Math.abs(plant.pose.y - 2.0) < 1e-9
      && Math.abs(plant.pose.yaw - startYaw) < 1e-9 && Math.abs(plant.baseHeight - 0.3) < 1e-9,
      "HolonomicDrivePlant starts from the simulated base pose and authored height");
    var tick = 1;
    function imuFrame(snapshot:RobotSnapshot):Null<SensorFrame> {
      for (index in 0...snapshot.sensors.length) {
        if (snapshot.sensors.get(index).sensorId
          == "sensor/imu") {
          return snapshot.sensors.get(index);
        }
      }
      return null;
    }
    function imuSequence(snapshot:RobotSnapshot):Int64 {
      var frame = imuFrame(snapshot);
      return frame?.sequence ?? Int64.ofInt(0);
    }
    function imuValue(snapshot:RobotSnapshot, index:Int):Float {
      var frame = imuFrame(snapshot);
      if (frame == null) throw "IMU sample was not published";
      return frame.values.get(index);
    }

    // Forward at 0.3 m/s: ten 0.02 s ticks move 0.06 m along the heading.
    base.command(new Twist2(0.3, 0.0));
    var firstImu = imuSequence(plant.step(Int64.ofInt(tick++)));
    var snapshot = plant.step(Int64.ofInt(tick++));
    for (_ in 0...8) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - (1.0 + 0.06 * Math.cos(startYaw))) < 1e-9 && Math.abs(plant.pose.y
      - (2.0 + 0.06 * Math.sin(startYaw))) < 1e-9 && Math.abs(plant.pose.yaw - startYaw) < 1e-9,
      "HolonomicDrivePlant drives a forward twist along the heading for v*dt per tick");
    var physics = simulation.robotPose(0);
    check(Math.abs(physics.position[0] - plant.pose.x) < 1e-6
      && Math.abs(physics.position[1] - plant.pose.y) < 1e-6 && Math.abs(physics.position[2] - 0.3) < 1e-6,
      "HolonomicDrivePlant drives the physics base and preserves its authored height");
    check(Int64.compare(imuSequence(snapshot), Int64.add(firstImu, Int64.ofInt(9))) == 0,
      "IMU keeps publishing every tick while the holonomic plant drives the base");

    // An arc at 0.3 m/s and 1 rad/s turns 0.02 rad per tick.
    base.command(new Twist2(0.3, 1.0));
    var arcStart = plant.pose;
    for (_ in 0...5) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.yaw - arcStart.yaw - 0.1) < 1e-9 && Math.abs(imuValue(snapshot, 2) - 1.0) < 1e-3,
      "HolonomicDrivePlant turns at the commanded yaw rate and the gyro reads it");

    // Wheels driven straight on the robot can strafe, which Twist2 cannot
    // express: 0.3 m/s along body +Y for ten ticks is 0.06 m to the left.
    base.stop();
    var strafeBaseline = plant.step(Int64.ofInt(tick++));
    var strafeStart = plant.pose;
    var strafeOdometry = new HolonomicOdometry([0, 1, 2], wheelRadius, baseRadius, strafeStart);
    strafeOdometry.update(strafeBaseline);
    base.command(new Twist2(0.0, 0.0, 0.3));
    for (_ in 0...10) snapshot = plant.step(Int64.ofInt(tick++));
    var expectedStrafe = new Twist2(0.0, 0.0, 0.3).integrate(strafeStart, 0.2);
    check(Math.abs(plant.pose.x - expectedStrafe.x) < 1e-9
      && Math.abs(plant.pose.y - expectedStrafe.y) < 1e-9 && Math.abs(plant.pose.yaw - expectedStrafe.yaw) < 1e-9,
      "HolonomicDrivePlant drives a pure lateral twist along body +Y");
    strafeOdometry.update(snapshot);
    check(Math.abs(strafeOdometry.current().x - plant.pose.x) < 1e-9
      && Math.abs(strafeOdometry.current().y - plant.pose.y)
      < 1e-9 && Math.abs(strafeOdometry.current().yaw - plant.pose.yaw) < 1e-9,
      "Holonomic odometry agrees with the simulated pure lateral drive");
    base.command(new Twist2(0.2, 0.5, 0.15));
    var diagonalStart = plant.pose;
    for (_ in 0...10) snapshot = plant.step(Int64.ofInt(tick++));
    var expectedDiagonal = new Twist2(0.2, 0.5, 0.15).integrate(diagonalStart, 0.2);
    check(Math.abs(plant.pose.x - expectedDiagonal.x) < 1e-9
      && Math.abs(plant.pose.y - expectedDiagonal.y) < 1e-9 && Math.abs(plant.pose.yaw - expectedDiagonal.yaw) < 1e-9,
      "HolonomicDrivePlant integrates diagonal translation with yaw");
    base.stop();
    plant.step(Int64.ofInt(tick++));
    var wheelStart = plant.pose;
    var strafe = [for (i in 0...3) {
      var angle = Math.PI * 0.5 + i * Math.PI * 2.0 / 3.0;
      robotkit.core.JointTarget.velocity(i, Math.cos(angle) * 0.3 / wheelRadius);
    }];
    robot.submit(RobotCommand.JointTargets(strafe, null));
    for (_ in 0...10) plant.step(Int64.ofInt(tick++));
    check(base.currentCommand().linear == 0.0
      && Math.abs(plant.pose.x - (wheelStart.x - 0.06 * Math.sin(wheelStart.yaw)))
      < 1e-9 && Math.abs(plant.pose.y - (wheelStart.y + 0.06 * Math.cos(wheelStart.yaw))) < 1e-9
      && Math.abs(plant.pose.yaw - wheelStart.yaw) < 1e-9,
      "HolonomicDrivePlant strafes with wheel targets submitted directly to the robot");

    // A stop issued directly on the robot halts the chassis at once, even
    // though MobileBase still caches its last command.
    base.command(new Twist2(0.3, 0.0));
    plant.step(Int64.ofInt(tick++));
    robot.stop(StopMode.Emergency);
    var stopped = plant.pose;
    for (_ in 0...4) plant.step(Int64.ofInt(tick++));
    var rates = plant.appliedWheelRates();
    check(base.currentCommand().linear > 0.0 && Math.abs(plant.pose.x - stopped.x) < 1e-12
      && Math.abs(plant.pose.y - stopped.y) < 1e-12 && rates[0] == 0.0 && rates[1] == 0.0 && rates[2] == 0.0,
      "HolonomicDrivePlant does not move a robot under a direct emergency stop");

    // Teleport keeps the authored height.
    plant.teleport(new Pose2(3.0, 4.0, 0.0));
    plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - 3.0) < 1e-9
      && Math.abs(plant.pose.y - 4.0) < 1e-9 && Math.abs(simulation.robotPose(0).position[2] - 0.3) < 1e-6,
      "HolonomicDrivePlant teleports to a planar pose at the authored height");
    robot.close();
    simulationHarness.dispose();
  }
}

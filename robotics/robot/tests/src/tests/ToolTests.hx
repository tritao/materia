package tests;

import materia.kinematics.FrameOrientation;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.Manipulator;
import materia.robot.manipulation.PayloadChecker;
import materia.robot.manipulation.ReachLoadBand;
import materia.robot.manipulation.ReachLoadChart;
import materia.robot.manipulation.RobotPayloadLimit;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.spatial.Inertia3;
import materia.robot.tool.MassProperties;
import materia.robot.tool.SimulatedSprayer;
import materia.robot.tool.SuctionCapacityChecker;
import materia.robot.tool.SuctionGrip;
import materia.robot.tool.SuctionMotionSample;
import materia.robot.tool.Tool;
import materia.robot.tool.WorkpieceLoad;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** M3 acceptance tests for materia.robot.tool: Tool/TCP offsets and simulated capability state. */
class ToolTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testTcpOffsetUnderRotation();
    testIkToTcpTarget();
    testMaskedToolTasks();
    testSimulatedSprayerStateHistory();
    testWorkpieceMassRollup();
    testPayloadChartAcrossJointMotion();
    testSuctionCapacityAcrossMotion();
    println('RobotKit tool tests passed ($assertions assertions)');
    return assertions;
  }

  static function testTcpOffsetUnderRotation():Void {
    // Single revolute joint about +Z; a tool offset of 0.2m along local +X
    // at the flange should land at +Y once the arm has rotated 90 degrees.
    final fixture = buildSingleJointFixture();
    final tool = Tool("probe", "probe", Transform3.from(Vec3(0.2, 0.0, 0.0), Quat.identity()), [], 0.1);
    final manipulator = fixture.arm.withTool(tool.flangeTTcp);

    final zero = manipulator.tcpPose([0.0]);
    check(approx(zero.translation().x, 1.2, 1e-9) && approx(zero.translation().y, 0.0, 1e-9),
      "TCP pose at zero joint angle offsets straight out along the flange's +X");

    final rotated = manipulator.tcpPose([Math.PI * 0.5]);
    check(approx(rotated.translation().x, 0.0, 1e-9) && approx(rotated.translation().y, 1.2, 1e-9),
      "TCP pose rotates the tool offset with the flange, landing at +Y after a 90deg turn");
  }

  static function testIkToTcpTarget():Void {
    final fixture = buildUR5Fixture();
    final tool = Tool("sprayer", "sprayer", Transform3.from(Vec3(0.0, 0.0, 0.08), Quat.identity()));
    final manipulator = fixture.arm.withTool(tool.flangeTTcp);

    final qTrue = [0.3, -0.6, 0.9, -0.4, 0.5, -0.2];
    final target = manipulator.tcpPose(qTrue);
    final seed = [for (i in 0...6) qTrue[i] + 0.05];
    final result = manipulator.solve(target, seed, IkOptions(1e-4, 1e-3, 100, 0.02));
    check(result.converged, "IK to a TCP target converges");
    final achieved = manipulator.tcpPose(result.q);
    check(approx(achieved.translation().x, target.translation().x, 1e-3) && approx(achieved.translation().y,
      target.translation().y,
      1e-3) && approx(achieved.translation().z,
      target.translation().z,
      1e-3),
      "IK solution's TCP pose matches the requested TCP target position");
    check(achieved.rotation().angularDistance(target.rotation()) < 1e-3,
      "IK solution's TCP pose matches the requested TCP target orientation");
  }

  static function testMaskedToolTasks():Void {
    final model = RobotModel("xyz-masked-tool");
    final base = model.addLink(Link("base"));
    var parent = base;
    for (i in 0...3) {
      final child = model.addLink(Link('slide-$i'));
      final joint = model.addJoint(Joint('axis-$i', JointType.Prismatic, parent, child));
      joint.axis = [for (j in 0...3) j == i ? 1.0 : 0.0];
      joint.limits.lower = -1.0;
      joint.limits.upper = 1.0;
      parent = child;
    }
    final flange = model.addFrame(Frame("flange", parent));
    final group = Manipulator(model, base.id, flange.id);
    final seed = [0.0, 0.0, 0.0];
    final spun = Transform3.from(Vec3(0.2, -0.3, 0.1), Quat.fromAxisAngle(Vec3(0, 0, 1), 0.7));
    final axisOptions = IkOptions().freedom(Axis(0, 0, 1));
    final copied = axisOptions.copy();
    axisOptions.freedom(Full, 1);
    check(copied.positionAxes == 7, "Copied IK options preserve the position mask");
    final axis = group.solve(spun, seed, copied);
    check(axis.converged && axis.positionError < 1e-4 && axis.orientationError < 1e-3,
      "XYZ follows a tool-Z task while leaving unreachable spin free");
    check(group.tcpPose(axis.q).rotation().angularDistance(spun.rotation()) > 0.6,
      "Free spin is not secretly solved as a full orientation");
    final full = group.solve(spun, seed, IkOptions());
    check(!full.converged && full.orientationError > 0.6,
      "The same XYZ target fails when spin is a hard orientation row");
    final tilted = Transform3.from(spun.translation(), Quat.fromAxisAngle(Vec3(1, 0, 0), 0.4));
    final free = group.solve(tilted, seed, IkOptions().freedom(Free));
    check(free.converged && free.positionError < 1e-4 && free.orientationError == 0.0,
      "Position-only XYZ task drops every orientation row");
    final tiltedAxis = group.solve(tilted, seed, copied);
    check(!tiltedAxis.converged && tiltedAxis.orientationError > 0.3,
      "Tool-axis task retains unreachable tilt as an orientation residual");
    final masked = group.solve(Transform3.from(Vec3(0.25, 0.4, -0.6), Quat.identity()),
      seed,
      IkOptions().freedom(Free, 1));
    check(masked.converged && approx(masked.q[0], 0.25, 1e-4) && approx(masked.q[1], 0, 1e-12) && approx(masked.q[2],
      0,
      1e-12),
      "A selected position axis moves only its constrained XYZ DOF");
    final worldMasked = group.solve(Transform3.from(Vec3(0.15, -0.4, 0.7), Quat.identity()),
      seed,
      IkOptions().freedom(Free, 1).movingBase(Transform3.identity(), 0));
    check(worldMasked.converged && approx(worldMasked.q[0], 0.15, 1e-4) && approx(worldMasked.q[1], 0, 1e-12)
      && approx(worldMasked.q[2],
      0,
      1e-12),
      "World-target moving-base solve receives the selected position and orientation rows");
    final preference = IkOptions().freedom(Axis(0, 0, 1)).preferringOrientation(spun.rotation(), 0.2).copy();
    check(preference.orientationPreference == spun.rotation() && preference.orientationPreferenceWeight == 0.2,
      "Copied IK options preserve their immutable soft orientation preference");
  }

  static function testSimulatedSprayerStateHistory():Void {
    final sprayer = SimulatedSprayer();
    sprayer.setFlow(0.5, Int64.ofInt(1000));
    sprayer.setPressure(3.0, Int64.ofInt(1500));
    sprayer.setFlow(0.8, Int64.ofInt(2000));

    check(sprayer.history.length == 3, "Simulated sprayer records one event per command");
    check(approx(sprayer.history[0].flow, 0.5, 1e-9) && Int64.toInt(sprayer.history[0].timestampNs) == 1000,
      "First recorded event captures the commanded flow and its timestamp");
    check(approx(sprayer.history[1].flow, 0.5,
      1e-9) && approx(sprayer.history[1].pressure, 3.0, 1e-9) && Int64.toInt(sprayer.history[1].timestampNs) == 1500,
      "Pressure command records the flow unchanged alongside the new pressure");
    check(approx(sprayer.history[2].flow, 0.8, 1e-9) && Int64.toInt(sprayer.history[2].timestampNs) == 2000,
      "Later flow command overwrites the recorded flow and advances the timestamp");
    check(approx(sprayer.flow(), 0.8, 1e-9) && approx(sprayer.pressure(), 3.0, 1e-9),
      "Simulated sprayer exposes its latest commanded state");
  }

  static function testWorkpieceMassRollup():Void {
    final tool = MassProperties(2.0, Vec3(0.1, 0, 0), Inertia3(0.02, 0, 0, 0.03, 0, 0.04));
    final part = WorkpieceLoad("pick-a",
      MassProperties(1.0, Vec3(0.1, 0, 0), Inertia3(0.01, 0, 0, 0.02, 0, 0.01)),
      Transform3.from(Vec3(0, 0.2, 0), Quat.fromAxisAngle(Vec3(0, 0, 1), Math.PI * 0.5)));
    final combined = tool.combined(part.atFlange());
    check(approx(combined.massKg, 3.0, 1e-12) && approx(combined.centerOfMass.x, 1.0 / 15.0, 1e-12)
      && approx(combined.centerOfMass.y,
      0.1,
      1e-12),
      "Pick-specific workpiece pose changes the combined flange centre of mass");
    check(combined.inertia != null && approx(combined.inertia.zz, 7.0 / 60.0, 1e-12),
      "Combined centroidal inertia uses the parallel-axis theorem");
    final rotated = Inertia3(1, 0, 0, 2, 0, 3).rotated(Quat.fromAxisAngle(Vec3(1, 0, 0), Math.PI * 0.5));
    check(approx(rotated.xx, 1, 1e-12) && approx(rotated.yy, 3, 1e-12) && approx(rotated.zz, 2, 1e-12),
      "Inertia rotates with the workpiece frame");
  }

  static function testPayloadChartAcrossJointMotion():Void {
    final model = RobotModel("payload-slide");
    final base = model.addLink(Link("base"));
    final carriage = model.addLink(Link("carriage"));
    final joint = model.addJoint(Joint("slide", JointType.Prismatic, base, carriage));
    joint.axis = [1.0, 0.0, 0.0];
    joint.limits.lower = 0.0;
    joint.limits.upper = 3.0;
    final flange = model.addFrame(Frame("flange", carriage));
    final manipulator = Manipulator(model, base.id, flange.id);
    final tool = Tool("pickup",
      "pickup",
      Transform3.identity(),
      [],
      1.0,
      MassProperties(1.0, Vec3(0.1, 0, 0), Inertia3.zero()));
    final part = WorkpieceLoad("part-a",
      MassProperties(2.0, Vec3(0.1, 0, 0), Inertia3.zero()),
      Transform3.identity());
    final chart = ReachLoadChart([
      ReachLoadBand(0.5, RobotPayloadLimit(4.0, 4.0)),
      ReachLoadBand(2.0, RobotPayloadLimit(4.0, 2.0))
    ]);
    final bare = PayloadChecker.checkPath(manipulator, tool, null, chart, [[0.2], [1.2]], 0.1);
    check(bare.safe, "Tool alone fits the load chart through the move");
    final loaded = PayloadChecker.checkPath(manipulator, tool, part, chart, [[0.2], [1.2]], 0.1);
    check(!loaded.safe && loaded.firstFailureSegment == 1 && loaded.segmentFraction > 0
      && loaded.segmentFraction < 1 && loaded.reason != null && loaded.reason.contains("moment"),
      "Workpiece load violates the chart between two sampled waypoints");
    check(loaded.checkedSamples > 2, "Payload checker samples the joint path between waypoints");
    final outside = PayloadChecker.checkPath(manipulator, tool, null, chart, [[2.0]]);
    check(outside.safe, "Last chart band includes its reach boundary");
    final beyond = PayloadChecker.checkPath(manipulator, tool, null, chart, [[2.1]]);
    check(!beyond.safe && beyond.reason != null && beyond.reason.contains("outside"),
      "Robot poses beyond the load chart are rejected");
    var missingCentre = false;
    try PayloadChecker.checkPath(manipulator,
      Tool("mass-only", "mass-only", Transform3.identity(), [], 1.0),
      null,
      chart,
      [[0.2]]) catch (error:Exception) missingCentre = '$error'.contains("centre of mass");
    check(missingCentre, "Payload check rejects legacy tools with mass but no centre of mass");
  }

  static function testSuctionCapacityAcrossMotion():Void {
    final part = WorkpieceLoad("panel", MassProperties(2.0, Vec3.zero(), Inertia3.zero()), Transform3.identity());
    final down = Transform3.from(Vec3.zero(), Quat.fromAxisAngle(Vec3(1, 0, 0), Math.PI));
    final area = Math.PI * 0.02 * 0.02;
    final grip = SuctionGrip(down, area, 60, 0.5, 2.0);
    final staticSample = SuctionMotionSample(Transform3.identity(), Vec3.zero());
    final staticResult = SuctionCapacityChecker.checkPath(part, grip, [staticSample]);
    check(staticResult.safe && approx(staticResult.normalCapacityN, 60e3 * area, 1e-9),
      "Cup capacity uses minimum vacuum at the sealed area");
    final moving = SuctionCapacityChecker.checkPath(part,
      grip,
      [staticSample, SuctionMotionSample(Transform3.identity(), Vec3(4, 0, 0))]);
    check(moving.safe && moving.worstShearMarginN > 0,
      "Moderate sideways acceleration stays within the friction margin");
    final slipping = SuctionCapacityChecker.checkPath(part,
      grip,
      [staticSample, SuctionMotionSample(Transform3.identity(), Vec3(5, 0, 0))]);
    check(!slipping.safe
      && slipping.firstFailureIndex == 1 && slipping.reason != null && slipping.reason.contains("Tangential"),
      "Path reports the first sideways slip risk separately from suction tension");
    final lifting = SuctionCapacityChecker.checkPath(part,
      grip,
      [SuctionMotionSample(Transform3.identity(), Vec3(0, 0, 10))]);
    check(!lifting.safe && lifting.reason != null && lifting.reason.contains("Normal"),
      "Upward acceleration can exceed normal suction capacity");
    final weakVacuum = SuctionCapacityChecker.checkPath(part, SuctionGrip(down, area, 10, 0.5, 2.0), [staticSample]);
    check(!weakVacuum.safe && weakVacuum.worstNormalMarginN < 0,
      "Low cup vacuum fails even with no commanded acceleration");
    final sidewaysCup = Transform3.from(Vec3.zero(), Quat.fromAxisAngle(Vec3(0, 1, 0), Math.PI * 0.5));
    final vertical = SuctionCapacityChecker.checkPath(part,
      SuctionGrip(sidewaysCup, area, 60, 0.5, 2.0),
      [staticSample]);
    check(!vertical.safe && vertical.reason != null && vertical.reason.contains("Tangential"),
      "A vertical cup must hold the workpiece through friction");
    final offsetPart = WorkpieceLoad("offset",
      MassProperties(2.0, Vec3(0.1, 0, 0), Inertia3.zero()),
      Transform3.identity());
    final unknownMoment = SuctionCapacityChecker.checkPath(offsetPart, grip, [staticSample]);
    check(!unknownMoment.safe && unknownMoment.reason != null && unknownMoment.reason.contains("unverified"),
      "An offset workpiece cannot pass without a cup moment rating");
    final ratedMoment = SuctionCapacityChecker.checkPath(offsetPart,
      SuctionGrip(down, area, 60, 0.5, 2.0, 5.0),
      [staticSample]);
    check(ratedMoment.safe && ratedMoment.worstMomentMarginNm != null && ratedMoment.worstMomentMarginNm > 0,
      "A rated cup can carry the offset moment within its safety margin");
  }

  // -- fixtures --------------------------------------------------------

  static function buildSingleJointFixture():{model:RobotModel, arm:Manipulator} {
    final model = RobotModel("single-joint-arm");
    final base = model.addLink(Link("base"));
    final link1 = model.addLink(Link("link1"));
    final joint1 = model.addJoint(Joint("joint1", JointType.Revolute, base, link1));
    joint1.axis = [0.0, 0.0, 1.0];
    final flange = model.addFrame(Frame("flange", link1));
    flange.position = [1.0, 0.0, 0.0];
    final arm = Manipulator(model, base.id, flange.id);
    return {model: model, arm: arm};
  }

  /** A 6R arm laid out with the axis pattern and published DH-equivalent offsets of a UR5. */
  static function buildUR5Fixture():{model:RobotModel, arm:Manipulator} {
    final d1 = 0.089159,
      shoulderOffset = 0.13585,
      elbowOffset = -0.1197,
      a2 = 0.425,
      a3 = 0.39225,
      d4 = 0.10915,
      d5 = 0.09465,
      d6 = 0.0823;
    final model = RobotModel("ur5-fixture");
    final linkNames = [
      "base_link",
      "shoulder_link",
      "upper_arm_link",
      "forearm_link",
      "wrist_1_link",
      "wrist_2_link",
      "wrist_3_link"
    ];
    final links = [for (name in linkNames) model.addLink(Link(name))];
    final offsets = [
      Vec3(0.0, 0.0, d1),
      Vec3(0.0, shoulderOffset, 0.0),
      Vec3(0.0, elbowOffset, a2),
      Vec3(0.0, 0.0, a3),
      Vec3(0.0, d4, 0.0),
      Vec3(0.0, 0.0, d5)
    ];
    final axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    final jointNames = [
      "shoulder_pan_joint",
      "shoulder_lift_joint",
      "elbow_joint",
      "wrist_1_joint",
      "wrist_2_joint",
      "wrist_3_joint"
    ];
    for (i in 0...6) {
      final joint = model.addJoint(Joint(jointNames[i], JointType.Revolute, links[i], links[i + 1]));
      joint.parentFramePosition = offsets[i].toArray();
      joint.axis = axes[i];
      joint.limits.lower = -2.0 * Math.PI;
      joint.limits.upper = 2.0 * Math.PI;
      joint.limits.velocity = null;
    }
    final flangeOffset = Vec3(0.0, d6, 0.0);
    final flange = model.addFrame(Frame("flange", links[6]));
    flange.position = flangeOffset.toArray();
    final arm = Manipulator(model, links[0].id, flange.id);
    return {model: model, arm: arm};
  }

  static function approx(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}

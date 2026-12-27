import RobotKitRuntime;
import motionkit.AxisTarget;
import motionkit.MotionOptions;
import motionkit.axis.MotionAxisBlueprint;
import motionkit.event.ChannelKind;
import motionkit.event.EventValue;
import motionkit.event.PathEvent;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.PathRequest;
import motionkit.kinematics.Twist6;
import motionkit.path.LineSegment;
import motionkit.path.OrientationPolicy;
import motionkit.path.PathPoint;
import motionkit.path.PoseArc;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PoseWaypoint;
import motionkit.planner.JointPathSamples;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.robot.AxisKinematics;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.MotionSystem;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.testing.MotionKitTestSupport;
import motionkit.trajectory.ValidationLimits;
import robotkit.execution.ProcessEventValue;
import robotkit.model.Actuator;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Transmission;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/** Kinematics groups, their differentials and the mapping between axes and joints. */
class KinematicsContractTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  /** One group serves several threads at once: each evaluates in data of its own. */
  public function testSharedGroupAcrossThreads():Void {
    var arm = buildContractArmFixture().arm;
    var configurations = [for (k in 0...64) [for (j in 0...6) 0.3 * Math.sin(0.7 * k + j)]];
    var expected = [for (q in configurations) arm.tcpPose(q).translation()];
    var mismatches = [0, 0, 0, 0], done = new std.thread.Semaphore();
    for (t in 0...4) {
      std.thread.Thread.spawn("KinematicsTests", () -> {
        for (_ in 0...200) {
          for (k in 0...configurations.length) {
            var reached = arm.tcpPose(configurations[(k + t * 7) % configurations.length]).translation();
            var wanted = expected[(k + t * 7) % configurations.length];
            if (Math.abs(reached.x - wanted.x) + Math.abs(reached.y - wanted.y) + Math.abs(reached.z - wanted.z)
              > 1e-12) {
              mismatches[t]++;
            }
          }
        }
        done.release();
      });
    }
    for (_ in 0...4) done.acquire();
    for (t in 0...4) {
      check(mismatches[t] == 0,
        'thread $t evaluates the shared arm as one thread does (${mismatches[t]} off)');
    }
    var own = arm.newData();
    var withOwn = arm.tcpPose(configurations[5], own).translation();
    near(withOwn.x, expected[5].x, "a caller's own data evaluates the same", 1e-12);
    check(arm.numericSolveCount() == 0 && arm.numericSolveCount(own) == 0,
      "forward queries do not count as numeric IK");
    arm.solve(arm.tcpPose(configurations[5], own), configurations[5], null, own);
    check(arm.numericSolveCount(own) == 1 && arm.numericSolveCount() == 0,
      "numeric IK diagnostics stay with their caller-owned context");
    var countDone = new std.thread.Semaphore();
    var workerCount = [0];
    std.thread.Thread.spawn("KinematicsTests", () -> {
      arm.solve(arm.tcpPose(configurations[5]), configurations[5]);
      workerCount[0] = arm.numericSolveCount();
      countDone.release();
    });
    countDone.acquire();
    check(workerCount[0] == 1 && arm.numericSolveCount() == 0,
      "numeric IK diagnostics stay isolated between planning threads");
  }

  public function testKinematicsContract():Void {
    var fixture = buildContractArmFixture();
    var solver = new ManipulatorKinematics(fixture.arm, 1e-8);
    check(solver.jointCount() == 6, "kinematics adapter reports the manipulator joint count");

    var q = [0.3, -0.5, 0.8, -0.2, 0.6, -0.4];
    var target = solver.forward(q);
    var seed = [for (value in q) value + 0.03];
    var tolerance = new IkTolerance(1e-5, 1e-4, 200, 0.02, 1e-3);
    var solved = solver.solvePose(target, seed, tolerance, null);
    check(solved != null, "kinematics adapter solves a reachable TCP pose");
    var achieved = solver.forward(solved ?? throw new Exception("Missing IK solution"));
    near(achieved.x, target.x, "forward/solve round trip preserves TCP x", 1e-5);
    near(achieved.y, target.y, "forward/solve round trip preserves TCP y", 1e-5);
    near(achieved.z, target.z, "forward/solve round trip preserves TCP z", 1e-5);
    near(Math.abs(achieved.qx * target.qx + achieved.qy * target.qy + achieved.qz * target.qz + achieved.qw
      * target.qw),
      1.0,
      "forward/solve round trip preserves TCP orientation",
      1e-4);

    var zeroTarget = solver.forward([0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
    var firstCandidates = solver.sampleCandidates(zeroTarget, 4, tolerance, null);
    var secondCandidates = solver.sampleCandidates(zeroTarget, 4, tolerance, null);
    check(firstCandidates.length > 0 && firstCandidates.length == secondCandidates.length,
      "candidate sampling returns a deterministic non-empty set");
    for (candidate in 0...firstCandidates.length) {
      check(firstCandidates[candidate].length == 6, "candidate sampling returns complete joint vectors");
      for (joint in 0...6) {
        near(firstCandidates[candidate][joint],
          secondCandidates[candidate][joint],
          "candidate sampling is identical for identical inputs",
          1e-12);
      }
    }

    var expectedQdot = [0.08, -0.04, 0.05, 0.03, -0.02, 0.06];
    var jacobian = fixture.arm.jacobian(q);
    var requested:Array<Float> = [];
    for (row in 0...6) {
      var value = 0.0;
      for (joint in 0...6) value += jacobian[row][joint] * expectedQdot[joint];
      requested.push(value);
    }
    var qdot = solver.solveDifferential(q,
      new Twist6(requested[0], requested[1], requested[2], requested[3], requested[4], requested[5]),
      null,
      null);
    check(qdot != null, "differential IK solves a reachable tool twist");
    if (qdot == null) throw "differential IK returned null";
    var epsilon = 1e-6;
    var plus = q.copy();
    var minus = q.copy();
    for (joint in 0...6) {
      plus[joint] += qdot[joint] * epsilon;
      minus[joint] -= qdot[joint] * epsilon;
    }
    var posePlus = solver.forward(plus);
    var poseMinus = solver.forward(minus);
    near((posePlus.x - poseMinus.x) / (2.0 * epsilon),
      requested[0],
      "differential IK linear x matches a finite difference",
      1e-5);
    near((posePlus.y - poseMinus.y) / (2.0 * epsilon),
      requested[1],
      "differential IK linear y matches a finite difference",
      1e-5);
    near((posePlus.z - poseMinus.z) / (2.0 * epsilon),
      requested[2],
      "differential IK linear z matches a finite difference",
      1e-5);
    var angular = poseRotationDelta(poseMinus, posePlus, 1.0 / (2.0 * epsilon));
    near(angular[0], requested[3], "differential IK angular x matches a finite difference", 1e-5);
    near(angular[1], requested[4], "differential IK angular y matches a finite difference", 1e-5);
    near(angular[2], requested[5], "differential IK angular z matches a finite difference", 1e-5);

    throws(() -> new PoseWaypoint(new Transform3(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2.0), 1e-3, 1e-3),
      "MotionKit pose rejects a non-unit quaternion");
    throws(() -> new Twist6(Math.NaN, 0.0, 0.0, 0.0, 0.0, 0.0), "MotionKit twist rejects non-finite components");
    throws(() -> new IkTolerance(0.0, 1e-3), "IK tolerance rejects a non-positive position tolerance");
  }

  function testCartesianAxisDifferential():Void {
    var model = new RobotModel("axis-task-differential"), base = model.addLink(new Link("base")), parent = base;
    for (j in 0...5) {
      var child = model.addLink(new Link('axis-link-$j'));
      var joint = model.addJoint(new Joint('axis-joint-$j',
        j < 3 ? JointType.Prismatic : JointType.Revolute,
        parent,
        child));
      joint.axis = j < 3 ? [for (k in 0...3) k == j ? 1.0 : 0.0] : j == 3 ? [0.0, 0, 1] : [1.0, 0, 0];
      joint.limits.lower = -4;
      joint.limits.upper = 4;
      parent = child;
    }
    var tip = model.addFrame(new Frame("tip", parent));
    tip.position = [0.03, 0.02, 0.15];
    var group = new robotkit.manipulation.KinematicGroup(model,
      base.id, tip.id),
      solver = new ManipulatorKinematics(group);
    function joints(t:Float):Array<Float> return [
      0.1 + 0.2 * t + 0.03 * t * t,
      -0.2 + 0.1 * t - 0.04 * t * t,
      0.3 - 0.1 * t + 0.02 * t * t,
      0.4 + 0.5 * t + 0.06 * t * t,
      0.8 - 0.3 * t + 0.05 * t * t
    ];
    function target(t:Float):Transform3 {
      var physical = solver.forward(joints(t));
      var rotation = new Quat(physical.qx, physical.qy, physical.qz,
        physical.qw).multiply(Quat.fromAxisAngle(new Vec3(0, 0, 1),
        0.7 + 1.2 * t + 0.4 * t * t));
      return new Transform3(physical.x, physical.y, physical.z, rotation.x, rotation.y, rotation.z,
        rotation.w);
    }
    for (t in [0.0, 0.3, 0.7, 1.0]) {
      var h = 1e-4, minus = target(t - h), centre = target(t), plus = target(t + h);
      var omega = poseRotationDelta(minus, plus, 1 / (2 * h));
      var before = poseRotationDelta(target(t - 2 * h), centre, 1 / (2 * h));
      var after = poseRotationDelta(centre, target(t + 2 * h), 1 / (2 * h));
      var velocity = [(plus.x - minus.x) / (2 * h),
        (plus.y - minus.y) / (2 * h), (plus.z - minus.z) / (2 * h)].concat(omega);
      var acceleration = [
        (plus.x - 2 * centre.x + minus.x) / (h * h),
        (plus.y - 2 * centre.y + minus.y) / (h * h),
        (plus.z - 2 * centre.z + minus.z) / (h * h)
      ].concat([for (i in 0...3)(after[i] - before[i]) / (2 * h)]);
      var rates = motionkit.robot.PathDifferential.solve(group,
        joints(t),
        velocity,
        acceleration,
        [false, false, false, false, false],
        [0.0, 0, 0, 0, 0],
        [0.0, 0, 0, 0, 0],
        1e-6,
        true);
      var expectedFirst = [0.2 + 0.06 * t, 0.1 - 0.08 * t, -0.1 + 0.04 * t, 0.5 + 0.12 * t, -0.3 + 0.1 * t];
      var expectedSecond = [0.06, -0.08, 0.04, 0.12, 0.1];
      for (j in 0...5) {
        near(rates.first[j], expectedFirst[j], "CA reduced velocity ignores uncommanded tool spin", 1e-6);
        near(rates.second[j], expectedSecond[j], "CA reduced acceleration matches independent joint polynomial", 1e-5);
      }
    }
  }

  public function testOrientationDifferential():Void {
    testCartesianAxisDifferential();
    for (angle in [0.01, 0.06, 0.1, 1.2, 3.0]) {
      var initial = Quat.fromAxisAngle(new Vec3(1, 0, 0), 0.7);
      var finalRotation = Quat.fromAxisAngle(new Vec3(0, 0, 1), angle).multiply(initial);
      var a = new PoseWaypoint(new Transform3(0, 0, 0, initial.x, initial.y, initial.z, initial.w), 1e-6,
        1e-6);
      var b = new PoseWaypoint(new Transform3(1, 0, 0, finalRotation.x, finalRotation.y, finalRotation.z,
        finalRotation.w),
        1e-6,
        1e-6);
      var line = new PoseLine(a, b, motionkit.path.OrientationPolicy.Interpolated, 0.1, 0.1), h = 1e-4;
      for (distance in [0.1, 0.3, 0.5, 0.7, 0.9]) {
        var rates = line.derivativesAt(distance), p = line.waypointAt(distance).pose;
        var omega = poseRotationDelta(line.waypointAt(distance - h).pose,
          line.waypointAt(distance + h).pose,
          1 / (2 * h));
        var before = poseRotationDelta(line.waypointAt(distance - 2 * h).pose, p, 1 / (2 * h));
        var after = poseRotationDelta(p, line.waypointAt(distance + 2 * h).pose, 1 / (2 * h));
        var conePolicy = motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of([0.2, 0.3, 1.0]), 0.2);
        var projected = motionkit.robot.OrientationDifferential.cone(new Quat(p.qx, p.qy, p.qz, p.qw),
          rates.angular,
          rates.angularSecond,
          [0.2, 0.3, 1.0]);
        function projectedPose(s:Float):Transform3 return motionkit.robot.OrientationLattice
          .centre(line.waypointAt(s).pose,
          conePolicy);
        var centre = projectedPose(distance),
          centreMinus = projectedPose(distance - h),
          centrePlus = projectedPose(distance + h);
        var centreOmega = poseRotationDelta(centreMinus, centrePlus, 1 / (2 * h));
        var centreBefore = poseRotationDelta(projectedPose(distance - 2 * h), centre, 1 / (2 * h));
        var centreAfter = poseRotationDelta(centre, projectedPose(distance + 2 * h), 1 / (2 * h));
        near(motionkit.path.PoseMath.angle(new Transform3(centre.x,
          centre.y,
          centre.z,
          projected.rotation.x,
          projected.rotation.y,
          projected.rotation.z,
          projected.rotation.w),
          centre),
          0,
          "cone differential uses the lattice centre rotation",
          1e-7);
        for (axis in 0...3) {
          near(projected.velocity[axis],
            centreOmega[axis],
            "cone centre velocity matches independent quaternion differences",
            1e-7);
          near(projected.acceleration[axis],
            (centreAfter[axis] - centreBefore[axis]) / (2 * h),
            "cone centre acceleration matches independent quaternion differences",
            1e-5);
        }
        for (axis in 0...3) {
          near(rates.angular[axis], omega[axis], "primitive angular velocity matches quaternion differences", 1e-7);
          near(rates.angularSecond[axis],
            (after[axis] - before[axis]) / (2 * h),
            "primitive angular acceleration matches quaternion differences",
            1e-6);
        }
      }
    }
    function rotationAt(s:Float):Quat {
      var x = 0.3 + 0.2 * s - 0.03 * s * s, y = -0.2 + 0.1 * s + 0.04 * s * s, tilt = Math.sqrt(x * x + y * y);
      var swing = new Quat(-y * Math.sin(tilt / 2) / tilt, x * Math.sin(tilt / 2) / tilt, 0, Math.cos(tilt / 2));
      return Quat.fromAxisAngle(new Vec3(0,
        0, 1), 0.2 + 0.4 * s + 0.05 * s * s).multiply(swing).multiply(Quat.fromAxisAngle(new Vec3(0, 0, 1),
        0.7 - 0.3 * s + 0.06 * s * s));
    }
    function finiteOmega(s:Float):Array<Float> {
      var h = 1e-5, relative = rotationAt(s + h).multiply(rotationAt(s - h).conjugate());
      var length = Math.sqrt(relative.x * relative.x + relative.y * relative.y + relative.z * relative.z);
      var factor = 2 * Math.atan2(length, relative.w) / (2 * h * length);
      return [relative.x * factor, relative.y * factor, relative.z * factor];
    }
    for (i in 0...21) {
      var s = i / 20.0, centre = Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.2 + 0.4 * s + 0.05 * s * s);
      var motion = motionkit.robot.OrientationDifferential.refine(centre,
        [0.0, 0.0, 0.4 + 0.1 * s],
        [0.0, 0.0, 0.1],
        new motionkit.robot.RedundancySpline.SplineSample(0.3 + 0.2 * s - 0.03 * s * s, 0.2 - 0.06 * s, -0.06),
        new motionkit.robot.RedundancySpline.SplineSample(-0.2 + 0.1 * s + 0.04 * s * s, 0.1 + 0.08 * s, 0.08),
        new motionkit.robot.RedundancySpline.SplineSample(0.7 - 0.3 * s + 0.06 * s * s, -0.3 + 0.12 * s, 0.12));
      var expected = rotationAt(s), actual = motion.rotation;
      near(Math.abs(actual.x * expected.x + actual.y * expected.y + actual.z * expected.z + actual.w * expected.w),
        1,
        "orientation jet reproduces direct quaternion composition",
        1e-10);
      var omega = finiteOmega(s), h = 1e-4, before = finiteOmega(s - h), after = finiteOmega(s + h);
      for (axis in 0...3) {
        near(motion.velocity[axis], omega[axis], "analytic angular velocity matches quaternion differences", 1e-7);
        near(motion.acceleration[axis],
          (after[axis] - before[axis]) / (2 * h),
          "analytic angular acceleration matches quaternion differences",
          1e-5);
      }
    }
    var zero = motionkit.robot.OrientationDifferential.refine(Quat.identity(),
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0],
      new motionkit.robot.RedundancySpline.SplineSample(0, 0.2, 0.1),
      new motionkit.robot.RedundancySpline.SplineSample(0, 0.3, -0.2),
      new motionkit.robot.RedundancySpline.SplineSample(0, 0.4, 0.5));
    for (axis in 0...3) {
      near(zero.velocity[axis], [-0.3, 0.2, 0.4][axis], "zero swing has finite exact angular rates", 1e-12);
      near(zero.acceleration[axis],
        [0.28, 0.22, 0.5][axis],
        "zero swing includes swing-roll acceleration coupling",
        1e-12);
    }
  }

  public function testTransmissionDerivedAxisMapping():Void {
    var model = new RobotModel("dual-drive-map");
    var base = model.addLink(new Link("base"));
    var left = model.addLink(new Link("left"));
    var right = model.addLink(new Link("right"));
    var first = model.addJoint(new Joint("x.left", JointType.Prismatic, base, left));
    var second = model.addJoint(new Joint("x.right", JointType.Prismatic, left, right));
    first.limits.lower = 0.0;
    first.limits.upper = 0.08;
    second.limits.lower = -0.16;
    second.limits.upper = 0.01;
    model.addActuator(new Actuator("left-motor", null, 1.0, Transmission.SimpleTransmission(first.id, 1.0, 0.0)));
    model.addActuator(new Actuator("right-motor", null, 1.0, Transmission.SimpleTransmission(second.id, -0.5, 0.01)));
    var authored = new MotionAxisBlueprint("x", [first.id, second.id], 0.0, 0.08, 0.08, 0.4);
    var derived = MotionSystemBlueprint.fromRobotModel(model, [authored]);
    near(derived.axes[0].jointScales[0], 1.0, "first transmitted joint defines the logical coordinate");
    near(derived.axes[0].jointScales[1], -2.0, "transmission ratio derives the old dual-motor scale");
    near(derived.axes[0].jointOffsets[1], 0.01, "transmission offset is retained in joint coordinates");
    var explicit = new MotionAxisBlueprint("x",
      [first.id, second.id],
      0.0,
      0.08,
      0.08,
      0.4,
      0.0,
      [1.0, -3.0],
      [0.0, 0.02]);
    var overridden = MotionSystemBlueprint.fromRobotModel(model, [explicit]);
    near(overridden.axes[0].jointScales[1], -3.0, "deprecated explicit scale still overrides the transmission");
    near(overridden.axes[0].jointOffsets[1], 0.02, "deprecated explicit offset still overrides the transmission");
    model.addCoupling(new JointCoupling("gantry-gears", first.id, second.id, -1.5, 0.02));
    var coupled = MotionSystemBlueprint.fromRobotModel(model, [authored]);
    near(coupled.axes[0].jointScales[1], -1.5, "model joint coupling derives the axis follower scale");
    near(coupled.axes[0].jointOffsets[1], 0.02, "model joint coupling derives the axis follower offset");
    check(coupled.runtime.couplings.length == 1, "runtime blueprint retains the model joint coupling");
    model.actuators.pop();
    var leaderDriven = MotionSystemBlueprint.fromRobotModel(model, [authored]);
    near(leaderDriven.axes[0].jointScales[1], -1.5, "one transmitted leader drives a coupled follower axis");
  }

  public function testAxisKinematics():Void {
    var model = new RobotModel("coupled-xyz");
    var links = [for (index in 0...5) model.addLink(new Link('axis-link-$index'))];
    var ids = ["x.leader", "x.follower", "y", "z"];
    for (index in 0...4) {
      var joint = model.addJoint(new Joint(ids[index], JointType.Prismatic, links[index], links[index + 1]));
      joint.limits.lower = -0.1;
      joint.limits.upper = 0.1;
    }
    model.addCoupling(new JointCoupling("x-gears", "x.leader", "x.follower", -1.5, 0.02));
    var blueprint = MotionSystemBlueprint.fromRobotModel(model,
      [
        new MotionAxisBlueprint("x", ["x.leader", "x.follower"], -0.05, 0.05, 0.1, 0.4),
        new MotionAxisBlueprint("y", ["y"], -0.05, 0.05, 0.1, 0.4),
        new MotionAxisBlueprint("z", ["z"], -0.05, 0.05, 0.1, 0.4)
      ]);
    var solver = new AxisKinematics(blueprint);
    var target = new Transform3(0.01, 0.02, -0.03);
    var q = solver.solvePose(target, [0.0, 0.02, 0.0, 0.0], new IkTolerance(), null);
    check(q != null, "axis IK reaches a pose within logical limits");
    if (q == null) throw "axis IK returned no solution";
    near(q[0], 0.01, "axis IK maps the X leader");
    near(q[1], 0.005, "axis IK keeps the coupled follower in proportion");
    near(solver.forward(q).y, 0.02, "axis FK maps Y to the tool");
    check(solver.sampleCandidates(target, 8, new IkTolerance(), null).length == 1,
      "axis IK exposes one exact candidate");
    var velocity = solver.solveDifferential(q, new Twist6(0.02, 0.01, -0.01, 0.0, 0.0, 0.0), null, null);
    check(velocity != null, "axis differential IK maps a linear twist");
    if (velocity == null) throw "axis differential IK returned no solution";
    near(velocity[0], 0.02, "axis differential IK maps X velocity");
    near(velocity[1], -0.03, "axis differential IK keeps follower velocity in proportion");
    // The solver declares itself exactly affine, and its map is the one its IK follows.
    var affine = solver.affineMap();
    check(affine != null && affine.jointCount() == 4, "axis kinematics declares an exact affine map");
    if (affine == null) throw "axis kinematics declared no affine map";
    for (joint in 0...4) {
      near(affine.offsets[joint]
        + affine.columns[0][joint] * 0.01 + affine.columns[1][joint] * 0.02 + affine.columns[2][joint] * -0.03,
        q[joint],
        'the affine map reproduces IK joint $joint');
    }
    near(affine.columns[0][1], -1.5, "the affine map keeps the follower's ratio on X");
    near(affine.rate(1, 0.02, 0.01, -0.01), velocity[1], "the affine map's rate is the differential IK's");
    var independent = q.copy();
    independent[1] += 0.003;
    var witnessed = affine.forwardPosition(independent), actual = solver.forward(independent);
    near(witnessed[0], actual.x, "affine forward witness uses the actual leader, not a rounded follower");
    near(witnessed[1], actual.y, "affine forward witness maps Y");
    near(witnessed[2], actual.z, "affine forward witness maps Z");
    var translated = new AxisKinematics(new MotionSystemBlueprint(model,
      blueprint.runtime,
      [
        new MotionAxisBlueprint("x",
          ["x.leader", "x.follower"],
          -0.05,
          0.05,
          0.1,
          0.4,
          0,
          [0.001, -0.0015],
          [1e12, -1.5e12 + 0.02]),
        blueprint.axes[1],
        blueprint.axes[2]
      ]));
    var translatedMap = translated.affineMap();
    if (translatedMap == null) throw "Translated Cartesian solver lost its affine declaration";
    check(translatedMap.columns[0][0] == 0.001, "affine scales do not subtract two translated positions");
    var translatedQ = translatedMap.offsets.copy();
    translatedQ[0] += 0.001;
    near(translatedMap.forwardPosition(translatedQ)[0],
      translated.forward(translatedQ).x,
      "forward witness centers the offset before evaluating a small displacement",
      1e-12);
    // The same Cartesian lowering allowance must be reserved when physical
    // joint units are very different from logical metres. Treating the new
    // Euclidean budget as the old uniform joint-space scalar under-reserved
    // the error at large scales and exhausted the budget at small scales.
    for (scale in [0.001, 1.0, 100.0]) {
      var scaled = new AxisKinematics(new MotionSystemBlueprint(model,
        blueprint.runtime,
        [
          new MotionAxisBlueprint("x",
            ["x.leader", "x.follower"],
            -0.05,
            0.05,
            0.1,
            0.4,
            0,
            [scale, -1.5 * scale],
            [0.0, 0.02]),
          new MotionAxisBlueprint("y", ["y"], -0.05, 0.05, 0.1, 0.4, 0, [scale], [0.0]),
          new MotionAxisBlueprint("z", ["z"], -0.05, 0.05, 0.1, 0.4, 0, [scale], [0.0])
        ]));
      var map = scaled.affineMap();
      if (map == null) throw "Scaled axes lost their affine declaration";
      var length = 0.01, start = map.offsets.copy(), finish = [for (j in 0...4) start[j] + length * map.columns[0][j]];
      var zeros = [0.0, 0.0, 0.0, 0.0];
      var curve = new JointPathSamples([0.0, length],
        [start, finish],
        [map.columns[0], map.columns[0]],
        [zeros, zeros]);
      var geometry = new LineSegment(new PathPoint(0, 0, 0),
        new PathPoint(length, 0, 0));
      var path = new PosePath("work", [new motionkit.path.PoseGeometry(geometry, 0.01, 1e-4, 0.02)]);
      var timing = new motionkit.planner.AffinePathTiming(1e-6, map);
      var budget = new motionkit.robot.PathMergeBudget(scaled, timing, path, curve, 0.01, null).budget;
      check(budget != null, 'mapped lowering retains the Cartesian merge allowance at scale $scale');
      if (budget == null) throw "Scaled Cartesian merge allowance was lost";
      var radius = 0.0;
      for (axis in [scaled.x, scaled.y, scaled.z]) {
        var value = budget.position[axis.jointIndices[0]] / Math.abs(axis.jointScale(0));
        radius += value * value;
      }
      radius = Math.sqrt(radius);
      check(radius <= 1e-4 - 0.99e-6 && radius >= 1e-4 - 1.01e-6,
        'merge budget reserves the actual 1 um Euclidean lowering bound at scale $scale');
      var copy = timing.loweringJointTolerances(4);
      copy[0] = 1.0;
      check(timing.loweringJointTolerances(4)[0] < 1e-3, "published lowering budgets are independent snapshots");
    }
    check(new motionkit.robot.JointKinematics(4).affineMap() == null, "a joint-space solver declares no affine map");
    var path = new PosePath("work",
      [new PoseLine(new PoseWaypoint(target, 1e-6, 1e-6),
      new PoseWaypoint(new Transform3(0.03, 0.02, -0.03), 1e-6, 1e-6),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    var planner = new motionkit.robot.AxisJointPathPlanner(solver);
    var curve = planner.plan(path,
      new PathRequest([0.0, path.length()],
      [target, path.poseAt(path.length())],
      q,
      new IkTolerance(),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      32,
      [OrientationPolicy.Fixed, OrientationPolicy.Fixed]));
    near(curve.q[1][1], -0.025, "axis path retains follower offset");
    near(curve.qPrime[1][0], 1.0, "axis path has exact leader derivative");
    near(curve.qPrime[1][1], -1.5, "axis path has exact follower derivative");
    near(curve.qDoublePrime[1][1], 0.0, "axis line has zero follower curvature");
    var freePath = new PosePath("work",
      [new PoseLine(new PoseWaypoint(target, 1e-6, 1e-6),
      new PoseWaypoint(new Transform3(0.03, 0.02, -0.03, 0.0, 0.0, Math.sin(0.2), Math.cos(0.2)), 1e-6,
      1e-6),
      OrientationPolicy.Free,
      0.1,
      0.1)]);
    var freeCurve = planner.plan(freePath,
      new PathRequest([0.0, freePath.length()],
      [target, freePath.poseAt(freePath.length())],
      q,
      new IkTolerance(),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      32,
      [OrientationPolicy.Free, OrientationPolicy.Free]));
    near(freeCurve.q[1][0], 0.03, "axis free-orientation path ignores authored rotation");
    var axisCompiler = new ProgramCompiler(solver,
      new ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.4],
      [for (_ in 0...4) 4.0],
      [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(4, 0.001, 0.001, 0.001));
    check((axisCompiler.jointPathPlanner is motionkit.robot.AxisJointPathPlanner),
      "compiler defaults to the exact logical-axis planner");
    check(axisCompiler.forWorker().jointPathPlanner != axisCompiler.jointPathPlanner,
      "axis worker owns its path planner");
    axisCompiler.pathEventSchedule = (op, offset, last, ds, ts,
      events) -> events.concat([new PathEvent(ds[1],
      "timed-dose",
      motionkit.event.EventValue.Analog(ts[1]))]);
    var scheduledProgram = new MotionProgram([motionkit.program.MotionOp.FollowPath(path,
      "work",
      0.1,
      [])]);
    for (scheduledCompiler in [axisCompiler, axisCompiler.forWorker()]) {
      var compiled = scheduledCompiler.compile(scheduledProgram, q, Int64.ofInt(400));
      defer compiled.dispose();
      var event = compiled.blocks[0].plans[0].events[0];
      check(event.channel == "timed-dose",
        "final timing callback reaches the native execution plan and its worker copy");
      switch event.value {
        case Analog(seconds):
          near(Int64.toFloat(event.timeNs) * 1e-9, seconds, "scheduled output uses the actual section clock", 1e-9);
        case _:
          throw "Expected timed analog output";
      }
    }
    axisCompiler.pathEventSchedule = null;
    var measured = q.copy();
    measured[0] += 0.00009;
    measured[1] -= 0.000135;
    var measuredCurve = planner.plan(path,
      new PathRequest([0.0, path.length()],
      [target, path.poseAt(path.length())],
      measured,
      new IkTolerance(0.0001, 0.0001),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      32,
      [OrientationPolicy.Fixed, OrientationPolicy.Fixed]));
    near(measuredCurve.q[0][0], measured[0], "axis planner preserves an admissible measured leader start");
    near(measuredCurve.q[0][1], measured[1], "axis planner preserves the measured follower in logical tolerance");
    var arcStart = new Transform3(0.02, 0.0, 0.0);
    var joined = new PosePath("work",
      [
        new PoseLine(new PoseWaypoint(new Transform3(0.02, -0.01, 0.0), 1e-6, 1e-6),
          new PoseWaypoint(arcStart, 1e-6, 1e-6),
          OrientationPolicy.Fixed,
          0.1,
          0.1),
        new PoseArc(new PoseWaypoint(arcStart, 1e-6, 1e-6),
          new PoseWaypoint(new Transform3(0.02 / Math.sqrt(2.0), 0.02 / Math.sqrt(2.0), 0.0), 1e-6, 1e-6),
          new PoseWaypoint(new Transform3(0.0, 0.02, 0.0), 1e-6, 1e-6),
          OrientationPolicy.Fixed,
          0.1)
      ]);
    var distances = [0.0, joined.primitives[0].length(), joined.length()];
    var start = solver.solvePose(joined.poseAt(0.0), q, new IkTolerance(), OrientationPolicy.Fixed);
    if (start == null) throw "joined axis path start pose is unreachable";
    var joinedCurve = planner.plan(joined,
      new PathRequest(distances,
      [for (s in distances) joined.poseAt(s)],
      start,
      new IkTolerance(),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      32,
      [for (_ in distances) OrientationPolicy.Fixed]));
    near(joinedCurve.qDoublePrime[1][0], -50.0, "axis arc preserves exact outgoing curvature", 1e-6);
    near(joinedCurve.qDoublePrime[1][1], 75.0, "axis arc scales follower curvature", 1e-6);
    near(joinedCurve.qDoublePrimeBefore[1][1], 0.0, "axis join retains incoming line curvature");
    var invalidStart = q.copy();
    invalidStart[1] += 0.001;
    var failure = "";
    try planner.plan(path,
      new PathRequest([0.0, path.length()],
      [target, path.poseAt(path.length())],
      invalidStart,
      new IkTolerance(),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      32,
      [OrientationPolicy.Fixed, OrientationPolicy.Fixed])) catch (error:Exception) failure = '$error';
    check(failure.contains("joint mapping"), "axis planner rejects an inconsistent pinned follower");
    check(solver.solvePose(new Transform3(0.06), q, new IkTolerance(), null) == null,
      "axis IK rejects poses beyond logical limits");
  }

  public function testDualMotorAxisRunsThroughSimulation():Void {
    var model = new RobotModel("dual-motor-x");
    var base = model.addLink(new Link("gantry.base"));
    var left = model.addLink(new Link("gantry.left"));
    var right = model.addLink(new Link("gantry.right"));
    var leftJoint = model.addJoint(new Joint("x.left", JointType.Prismatic, base, left, "x.left"));
    var rightJoint = model.addJoint(new Joint("x.right", JointType.Prismatic, left, right, "x.right"));
    for (joint in [leftJoint, rightJoint]) {
      joint.limits.lower = 0.0;
      joint.limits.upper = 0.08;
      joint.limits.velocity = 0.1;
    }
    var blueprint = MotionSystemBlueprint.fromRobotModel(model,
      [new MotionAxisBlueprint("x", ["x.left", "x.right"], 0.0, 0.08, 0.08, 0.4)]);
    var simulationHarness = new SimulationHarness(0.01);
    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint.runtime);
    var robot = new SimulatedRobot("dual-motor-x",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    var machine = MotionSystem.fromBlueprint(robot, blueprint);
    var logicalAxis = machine.axis("x");
    check(logicalAxis != null && logicalAxis.jointIndices.length == 2,
      "one logical axis exposes both dual-motor joints");

    machine.home();
    runMotion(machine, simulationHarness);
    machine.moveAxes([new AxisTarget("x", 0.035)], new MotionOptions(0.08, 0.4));
    runMotion(machine, simulationHarness);
    var snapshot = robot.snapshot();
    near(snapshot.positions.get(0), 0.035, "dual-motor axis reaches its logical target on motor one", 1e-5);
    near(snapshot.positions.get(1), 0.035, "dual-motor axis reaches its logical target on motor two", 1e-5);
    simulationHarness.dispose();
  }
}

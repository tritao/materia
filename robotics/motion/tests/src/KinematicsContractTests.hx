import RobotKitRuntime;
import materia.motion.AxisTarget;
import materia.motion.MotionOptions;
import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.Twist6;
import materia.motion.path.LineSegment;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PathPoint;
import materia.motion.path.PoseArc;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.JointPathSamples;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.MotionSystem;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.Actuator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Kinematics groups, their differentials and the mapping between axes and joints. */
class KinematicsContractTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  /** One group serves several threads at once: each evaluates in data of its own. */
  public function testSharedGroupAcrossThreads():Void {
    final arm = buildContractArmFixture().arm;
    final configurations = [for (k in 0...64) [for (j in 0...6) 0.3 * Math.sin(0.7 * k + j)]];
    final expected = [for (q in configurations) arm.tcpPose(q).translation()];
    final mismatches = [0, 0, 0, 0];
    final done = std.thread.Semaphore();
    for (t in 0...4) {
      std.thread.Thread.spawn("KinematicsTests", () -> {
        for (_ in 0...200) {
          for (k in 0...configurations.length) {
            final reached = arm.tcpPose(configurations[(k + t * 7) % configurations.length]).translation();
            final wanted = expected[(k + t * 7) % configurations.length];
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
    final own = arm.newData();
    final withOwn = arm.tcpPose(configurations[5], own).translation();
    near(withOwn.x, expected[5].x, "a caller's own data evaluates the same", 1e-12);
    check(arm.numericSolveCount() == 0 && arm.numericSolveCount(own) == 0,
      "forward queries do not count as numeric IK");
    arm.solve(arm.tcpPose(configurations[5], own), configurations[5], null, own);
    check(arm.numericSolveCount(own) == 1 && arm.numericSolveCount() == 0,
      "numeric IK diagnostics stay with their caller-owned context");
    final countDone = std.thread.Semaphore();
    final workerCount = [0];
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
    final fixture = buildContractArmFixture();
    final solver = ManipulatorKinematics(fixture.arm, 1e-8);
    check(solver.jointCount() == 6, "kinematics adapter reports the manipulator joint count");

    final q = [0.3, -0.5, 0.8, -0.2, 0.6, -0.4];
    final target = solver.forward(q);
    final seed = [for (value in q) value + 0.03];
    final tolerance = IkTolerance(1e-5, 1e-4, 200, 0.02, 1e-3);
    final solved = solver.solvePose(target, seed, tolerance, null);
    check(solved != null, "kinematics adapter solves a reachable TCP pose");
    final achieved = solver.forward(solved ?? throw Exception("Missing IK solution"));
    near(achieved.x, target.x, "forward/solve round trip preserves TCP x", 1e-5);
    near(achieved.y, target.y, "forward/solve round trip preserves TCP y", 1e-5);
    near(achieved.z, target.z, "forward/solve round trip preserves TCP z", 1e-5);
    near(Math.abs(achieved.qx * target.qx + achieved.qy * target.qy + achieved.qz * target.qz + achieved.qw
      * target.qw),
      1.0,
      "forward/solve round trip preserves TCP orientation",
      1e-4);

    final zeroTarget = solver.forward([0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
    final firstCandidates = solver.sampleCandidates(zeroTarget, 4, tolerance, null);
    final secondCandidates = solver.sampleCandidates(zeroTarget, 4, tolerance, null);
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

    final expectedQdot = [0.08, -0.04, 0.05, 0.03, -0.02, 0.06];
    final jacobian = fixture.arm.jacobian(q);
    final requested:Array<Float> = [];
    for (row in 0...6) {
      var value = 0.0;
      for (joint in 0...6) value += jacobian[row][joint] * expectedQdot[joint];
      requested.push(value);
    }
    final qdot = solver.solveDifferential(q,
      Twist6(requested[0], requested[1], requested[2], requested[3], requested[4], requested[5]),
      null,
      null);
    check(qdot != null, "differential IK solves a reachable tool twist");
    if (qdot == null) throw "differential IK returned null";
    final epsilon = 1e-6;
    final plus = q.copy();
    final minus = q.copy();
    for (joint in 0...6) {
      plus[joint] += qdot[joint] * epsilon;
      minus[joint] -= qdot[joint] * epsilon;
    }
    final posePlus = solver.forward(plus);
    final poseMinus = solver.forward(minus);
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
    final angular = poseRotationDelta(poseMinus, posePlus, 1.0 / (2.0 * epsilon));
    near(angular[0], requested[3], "differential IK angular x matches a finite difference", 1e-5);
    near(angular[1], requested[4], "differential IK angular y matches a finite difference", 1e-5);
    near(angular[2], requested[5], "differential IK angular z matches a finite difference", 1e-5);

    throws(() -> PoseWaypoint(Transform3(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2.0), 1e-3, 1e-3),
      "MotionKit pose rejects a non-unit quaternion");
    throws(() -> Twist6(Math.NaN, 0.0, 0.0, 0.0, 0.0, 0.0), "MotionKit twist rejects non-finite components");
    throws(() -> IkTolerance(0.0, 1e-3), "IK tolerance rejects a non-positive position tolerance");
  }

  function testCartesianAxisDifferential():Void {
    final model = RobotModel("axis-task-differential");
    final base = model.addLink(Link("base"));
    var parent = base;
    for (j in 0...5) {
      final child = model.addLink(Link('axis-link-$j'));
      final joint = model.addJoint(Joint('axis-joint-$j',
        j < 3 ? JointType.Prismatic : JointType.Revolute,
        parent,
        child));
      joint.axis = if (j < 3) [for (k in 0...3)(if (k == j) 1.0 else 0.0)] else if (j == 3) [0.0, 0, 1] else [1.0, 0,
        0];
      joint.limits.lower = -4;
      joint.limits.upper = 4;
      parent = child;
    }
    final tip = model.addFrame(Frame("tip", parent));
    tip.position = [0.03, 0.02, 0.15];
    final group = materia.robot.manipulation.KinematicGroup(model,
      base.id, tip.id);
    final solver = ManipulatorKinematics(group);
    function joints(t:Float):Array<Float> return [
      0.1 + 0.2 * t + 0.03 * t * t,
      -0.2 + 0.1 * t - 0.04 * t * t,
      0.3 - 0.1 * t + 0.02 * t * t,
      0.4 + 0.5 * t + 0.06 * t * t,
      0.8 - 0.3 * t + 0.05 * t * t
    ];
    function target(t:Float):Transform3 {
      final physical = solver.forward(joints(t));
      final rotation = Quat(physical.qx, physical.qy, physical.qz,
        physical.qw).multiply(Quat.fromAxisAngle(Vec3(0, 0, 1),
        0.7 + 1.2 * t + 0.4 * t * t));
      return Transform3(physical.x, physical.y, physical.z, rotation.x, rotation.y, rotation.z,
        rotation.w);
    }
    for (t in [0.0, 0.3, 0.7, 1.0]) {
      final h = 1e-4;
      final minus = target(t - h);
      final centre = target(t);
      final plus = target(t + h);
      final omega = poseRotationDelta(minus, plus, 1 / (2 * h));
      final before = poseRotationDelta(target(t - 2 * h), centre, 1 / (2 * h));
      final after = poseRotationDelta(centre, target(t + 2 * h), 1 / (2 * h));
      final velocity = [(plus.x - minus.x) / (2 * h),
        (plus.y - minus.y) / (2 * h), (plus.z - minus.z) / (2 * h)].concat(omega);
      final acceleration = [
        (plus.x - 2 * centre.x + minus.x) / (h * h),
        (plus.y - 2 * centre.y + minus.y) / (h * h),
        (plus.z - 2 * centre.z + minus.z) / (h * h)
      ].concat([for (i in 0...3)(after[i] - before[i]) / (2 * h)]);
      final rates = materia.motion.robot.PathDifferential.solve(group,
        joints(t),
        {velocity: velocity, acceleration: acceleration},
        {known: [false, false, false, false, false], first: [0.0, 0, 0, 0, 0], second: [0.0, 0, 0, 0, 0]},
        1e-6,
        true);
      final expectedFirst = [0.2 + 0.06 * t, 0.1 - 0.08 * t, -0.1 + 0.04 * t, 0.5 + 0.12 * t, -0.3 + 0.1 * t];
      final expectedSecond = [0.06, -0.08, 0.04, 0.12, 0.1];
      for (j in 0...5) {
        near(rates.first[j], expectedFirst[j], "CA reduced velocity ignores uncommanded tool spin", 1e-6);
        near(rates.second[j], expectedSecond[j], "CA reduced acceleration matches independent joint polynomial", 1e-5);
      }
    }
  }

  public function testOrientationDifferential():Void {
    testCartesianAxisDifferential();
    for (angle in [0.01, 0.06, 0.1, 1.2, 3.0]) {
      final initial = Quat.fromAxisAngle(Vec3(1, 0, 0), 0.7);
      final finalRotation = Quat.fromAxisAngle(Vec3(0, 0, 1), angle).multiply(initial);
      final a = PoseWaypoint(Transform3(0, 0, 0, initial.x, initial.y, initial.z, initial.w), 1e-6,
        1e-6);
      final b = PoseWaypoint(Transform3(1, 0, 0, finalRotation.x, finalRotation.y, finalRotation.z,
        finalRotation.w),
        1e-6,
        1e-6);
      final line = PoseLine(a, b, materia.motion.path.OrientationPolicy.Interpolated, 0.1, 0.1);
      final h = 1e-4;
      for (distance in [0.1, 0.3, 0.5, 0.7, 0.9]) {
        final rates = line.derivativesAt(distance);
        final p = line.waypointAt(distance).pose;
        final omega = poseRotationDelta(line.waypointAt(distance - h).pose,
          line.waypointAt(distance + h).pose,
          1 / (2 * h));
        final before = poseRotationDelta(line.waypointAt(distance - 2 * h).pose, p, 1 / (2 * h));
        final after = poseRotationDelta(p, line.waypointAt(distance + 2 * h).pose, 1 / (2 * h));
        final conePolicy =
          materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of([0.2, 0.3, 1.0]), 0.2);
        final projected = materia.motion.robot.OrientationDifferential.cone(Quat(p.qx, p.qy, p.qz, p.qw),
          rates.angular,
          rates.angularSecond,
          [0.2, 0.3, 1.0]);
        function projectedPose(s:Float):Transform3 return materia.motion.robot.OrientationLattice
          .centre(line.waypointAt(s).pose,
          conePolicy);
        final centre = projectedPose(distance);
        final centreMinus = projectedPose(distance - h);
        final centrePlus = projectedPose(distance + h);
        final centreOmega = poseRotationDelta(centreMinus, centrePlus, 1 / (2 * h));
        final centreBefore = poseRotationDelta(projectedPose(distance - 2 * h), centre, 1 / (2 * h));
        final centreAfter = poseRotationDelta(centre, projectedPose(distance + 2 * h), 1 / (2 * h));
        near(materia.motion.path.PoseMath.angle(Transform3(centre.x,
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
      final x = 0.3 + 0.2 * s - 0.03 * s * s;
      final y = -0.2 + 0.1 * s + 0.04 * s * s;
      final tilt = Math.sqrt(x * x + y * y);
      final swing = Quat(-y * Math.sin(tilt / 2) / tilt, x * Math.sin(tilt / 2) / tilt, 0, Math.cos(tilt / 2));
      return Quat.fromAxisAngle(Vec3(0,
        0, 1), 0.2 + 0.4 * s + 0.05 * s * s).multiply(swing).multiply(Quat.fromAxisAngle(Vec3(0, 0, 1),
        0.7 - 0.3 * s + 0.06 * s * s));
    }
    function finiteOmega(s:Float):Array<Float> {
      final h = 1e-5;
      final relative = rotationAt(s + h).multiply(rotationAt(s - h).conjugate());
      final length = Math.sqrt(relative.x * relative.x + relative.y * relative.y + relative.z * relative.z);
      final factor = 2 * Math.atan2(length, relative.w) / (2 * h * length);
      return [relative.x * factor, relative.y * factor, relative.z * factor];
    }
    for (i in 0...21) {
      final s = i / 20.0;
      final centre = Quat.fromAxisAngle(Vec3(0, 0, 1), 0.2 + 0.4 * s + 0.05 * s * s);
      final motion = materia.motion.robot.OrientationDifferential.refine(centre,
        [0.0, 0.0, 0.4 + 0.1 * s],
        [0.0, 0.0, 0.1],
        materia.motion.robot.RedundancySpline.SplineSample(0.3 + 0.2 * s - 0.03 * s * s, 0.2 - 0.06 * s, -0.06),
        materia.motion.robot.RedundancySpline.SplineSample(-0.2 + 0.1 * s + 0.04 * s * s, 0.1 + 0.08 * s, 0.08),
        materia.motion.robot.RedundancySpline.SplineSample(0.7 - 0.3 * s + 0.06 * s * s, -0.3 + 0.12 * s, 0.12));
      final expected = rotationAt(s);
      final actual = motion.rotation;
      near(Math.abs(actual.x * expected.x + actual.y * expected.y + actual.z * expected.z + actual.w * expected.w),
        1,
        "orientation jet reproduces direct quaternion composition",
        1e-10);
      final omega = finiteOmega(s);
      final h = 1e-4;
      final before = finiteOmega(s - h);
      final after = finiteOmega(s + h);
      for (axis in 0...3) {
        near(motion.velocity[axis], omega[axis], "analytic angular velocity matches quaternion differences", 1e-7);
        near(motion.acceleration[axis],
          (after[axis] - before[axis]) / (2 * h),
          "analytic angular acceleration matches quaternion differences",
          1e-5);
      }
    }
    final zero = materia.motion.robot.OrientationDifferential.refine(Quat.identity(),
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0],
      materia.motion.robot.RedundancySpline.SplineSample(0, 0.2, 0.1),
      materia.motion.robot.RedundancySpline.SplineSample(0, 0.3, -0.2),
      materia.motion.robot.RedundancySpline.SplineSample(0, 0.4, 0.5));
    for (axis in 0...3) {
      near(zero.velocity[axis], [-0.3, 0.2, 0.4][axis], "zero swing has finite exact angular rates", 1e-12);
      near(zero.acceleration[axis],
        [0.28, 0.22, 0.5][axis],
        "zero swing includes swing-roll acceleration coupling",
        1e-12);
    }
  }

  public function testTransmissionDerivedAxisMapping():Void {
    final model = RobotModel("dual-drive-map");
    final base = model.addLink(Link("base"));
    final left = model.addLink(Link("left"));
    final right = model.addLink(Link("right"));
    final first = model.addJoint(Joint("x.left", JointType.Prismatic, base, left));
    final second = model.addJoint(Joint("x.right", JointType.Prismatic, left, right));
    first.limits.lower = 0.0;
    first.limits.upper = 0.08;
    second.limits.lower = -0.16;
    second.limits.upper = 0.01;
    model.addActuator(Actuator("left-motor", null, 1.0, Transmission.SimpleTransmission(first.id, 1.0, 0.0)));
    model.addActuator(Actuator("right-motor", null, 1.0, Transmission.SimpleTransmission(second.id, -0.5, 0.01)));
    final authored = MotionAxisBlueprint("x", [first.id, second.id], 0.0, 0.08, 0.08, 0.4);
    final derived = MotionSystemBlueprint.fromRobotModel(model, [authored]);
    near(derived.axes[0].jointScales[0], 1.0, "first transmitted joint defines the logical coordinate");
    near(derived.axes[0].jointScales[1], -2.0, "transmission ratio derives the old dual-motor scale");
    near(derived.axes[0].jointOffsets[1], 0.01, "transmission offset is retained in joint coordinates");
    final explicit = MotionAxisBlueprint("x",
      [first.id, second.id],
      0.0,
      0.08,
      0.08,
      0.4,
      {homePosition: 0.0, jointScales: [1.0, -3.0], jointOffsets: [0.0, 0.02]});
    final overridden = MotionSystemBlueprint.fromRobotModel(model, [explicit]);
    near(overridden.axes[0].jointScales[1], -3.0, "deprecated explicit scale still overrides the transmission");
    near(overridden.axes[0].jointOffsets[1], 0.02, "deprecated explicit offset still overrides the transmission");
    model.addCoupling(JointCoupling("gantry-gears", first.id, second.id, -1.5, 0.02));
    final coupled = MotionSystemBlueprint.fromRobotModel(model, [authored]);
    near(coupled.axes[0].jointScales[1], -1.5, "model joint coupling derives the axis follower scale");
    near(coupled.axes[0].jointOffsets[1], 0.02, "model joint coupling derives the axis follower offset");
    check(coupled.runtime.couplings.length == 1, "runtime blueprint retains the model joint coupling");
    model.actuators.pop();
    final leaderDriven = MotionSystemBlueprint.fromRobotModel(model, [authored]);
    near(leaderDriven.axes[0].jointScales[1], -1.5, "one transmitted leader drives a coupled follower axis");
  }

  public function testAxisKinematics():Void {
    final model = RobotModel("coupled-xyz");
    final links = [for (index in 0...5) model.addLink(Link('axis-link-$index'))];
    final ids = ["x.leader", "x.follower", "y", "z"];
    for (index in 0...4) {
      final joint = model.addJoint(Joint(ids[index], JointType.Prismatic, links[index], links[index + 1]));
      joint.limits.lower = -0.1;
      joint.limits.upper = 0.1;
    }
    model.addCoupling(JointCoupling("x-gears", "x.leader", "x.follower", -1.5, 0.02));
    final blueprint = MotionSystemBlueprint.fromRobotModel(model,
      [
        MotionAxisBlueprint("x", ["x.leader", "x.follower"], -0.05, 0.05, 0.1, 0.4),
        MotionAxisBlueprint("y", ["y"], -0.05, 0.05, 0.1, 0.4),
        MotionAxisBlueprint("z", ["z"], -0.05, 0.05, 0.1, 0.4)
      ]);
    final solver = AxisKinematics(blueprint);
    final target = Transform3(0.01, 0.02, -0.03);
    final q = solver.solvePose(target, [0.0, 0.02, 0.0, 0.0], IkTolerance(), null);
    check(q != null, "axis IK reaches a pose within logical limits");
    if (q == null) throw "axis IK returned no solution";
    near(q[0], 0.01, "axis IK maps the X leader");
    near(q[1], 0.005, "axis IK keeps the coupled follower in proportion");
    near(solver.forward(q).y, 0.02, "axis FK maps Y to the tool");
    check(solver.sampleCandidates(target, 8, IkTolerance(), null).length == 1,
      "axis IK exposes one exact candidate");
    final velocity = solver.solveDifferential(q, Twist6(0.02, 0.01, -0.01, 0.0, 0.0, 0.0), null, null);
    check(velocity != null, "axis differential IK maps a linear twist");
    if (velocity == null) throw "axis differential IK returned no solution";
    near(velocity[0], 0.02, "axis differential IK maps X velocity");
    near(velocity[1], -0.03, "axis differential IK keeps follower velocity in proportion");
    // The solver declares itself exactly affine, and its map is the one its IK follows.
    final affine = solver.affineMap();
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
    final independent = q.copy();
    independent[1] += 0.003;
    final witnessed = affine.forwardPosition(independent);
    final actual = solver.forward(independent);
    near(witnessed[0], actual.x, "affine forward witness uses the actual leader, not a rounded follower");
    near(witnessed[1], actual.y, "affine forward witness maps Y");
    near(witnessed[2], actual.z, "affine forward witness maps Z");
    final translated = AxisKinematics(MotionSystemBlueprint(model,
      blueprint.runtime,
      [
        MotionAxisBlueprint("x",
          ["x.leader", "x.follower"],
          -0.05,
          0.05,
          0.1,
          0.4,
          {homePosition: 0, jointScales: [0.001, -0.0015], jointOffsets: [1e12, -1.5e12 + 0.02]}),
        blueprint.axes[1],
        blueprint.axes[2]
      ]));
    final translatedMap = translated.affineMap();
    if (translatedMap == null) throw "Translated Cartesian solver lost its affine declaration";
    check(translatedMap.columns[0][0] == 0.001, "affine scales do not subtract two translated positions");
    final translatedQ = translatedMap.offsets.copy();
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
      final scaled = AxisKinematics(MotionSystemBlueprint(model,
        blueprint.runtime,
        [
          MotionAxisBlueprint("x",
            ["x.leader", "x.follower"],
            -0.05,
            0.05,
            0.1,
            0.4,
            {homePosition: 0, jointScales: [scale, -1.5 * scale], jointOffsets: [0.0, 0.02]}),
          MotionAxisBlueprint("y", ["y"], -0.05, 0.05, 0.1, 0.4,
            {homePosition: 0, jointScales: [scale], jointOffsets: [0.0]}),
          MotionAxisBlueprint("z", ["z"], -0.05, 0.05, 0.1, 0.4,
            {homePosition: 0, jointScales: [scale], jointOffsets: [0.0]})
        ]));
      final map = scaled.affineMap();
      if (map == null) throw "Scaled axes lost their affine declaration";
      final length = 0.01;
      final start = map.offsets.copy();
      final finish = [for (j in 0...4) start[j] + length * map.columns[0][j]];
      final zeros = [0.0, 0.0, 0.0, 0.0];
      final curve = JointPathSamples([0.0, length],
        [start, finish],
        [map.columns[0], map.columns[0]],
        [zeros, zeros]);
      final geometry = LineSegment(PathPoint(0, 0, 0),
        PathPoint(length, 0, 0));
      final path = PosePath("work", [materia.motion.path.PoseGeometry(geometry, 0.01, 1e-4, 0.02)]);
      final timing = materia.motion.planner.AffinePathTiming(1e-6, map);
      final budget = materia.motion.robot.PathMergeBudget(scaled, timing, path, curve, 0.01, null).budget;
      check(budget != null, 'mapped lowering retains the Cartesian merge allowance at scale $scale');
      if (budget == null) throw "Scaled Cartesian merge allowance was lost";
      var radius = 0.0;
      for (axis in [scaled.x, scaled.y, scaled.z]) {
        final value = budget.position[axis.jointIndices[0]] / Math.abs(axis.jointScale(0));
        radius += value * value;
      }
      radius = Math.sqrt(radius);
      check(radius <= 1e-4 - 0.99e-6 && radius >= 1e-4 - 1.01e-6,
        'merge budget reserves the actual 1 um Euclidean lowering bound at scale $scale');
      final copy = timing.loweringJointTolerances(4);
      copy[0] = 1.0;
      check(timing.loweringJointTolerances(4)[0] < 1e-3, "published lowering budgets are independent snapshots");
    }
    check(materia.motion.robot.JointKinematics(4).affineMap() == null, "a joint-space solver declares no affine map");
    final path = PosePath("work",
      [PoseLine(PoseWaypoint(target, 1e-6, 1e-6),
      PoseWaypoint(Transform3(0.03, 0.02, -0.03), 1e-6, 1e-6),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    final planner = materia.motion.robot.AxisJointPathPlanner(solver);
    final curve = planner.plan(path,
      PathRequest([0.0, path.length()],
      [target, path.poseAt(path.length())],
      q,
      IkTolerance(),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      {maxCandidates: 32, freedoms: [OrientationPolicy.Fixed, OrientationPolicy.Fixed]}));
    near(curve.q[1][1], -0.025, "axis path retains follower offset");
    near(curve.qPrime[1][0], 1.0, "axis path has exact leader derivative");
    near(curve.qPrime[1][1], -1.5, "axis path has exact follower derivative");
    near(curve.qDoublePrime[1][1], 0.0, "axis line has zero follower curvature");
    final freePath = PosePath("work",
      [PoseLine(PoseWaypoint(target, 1e-6, 1e-6),
      PoseWaypoint(Transform3(0.03, 0.02, -0.03, 0.0, 0.0, Math.sin(0.2), Math.cos(0.2)), 1e-6,
      1e-6),
      OrientationPolicy.Free,
      0.1,
      0.1)]);
    final freeCurve = planner.plan(freePath,
      PathRequest([0.0, freePath.length()],
      [target, freePath.poseAt(freePath.length())],
      q,
      IkTolerance(),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      {maxCandidates: 32, freedoms: [OrientationPolicy.Free, OrientationPolicy.Free]}));
    near(freeCurve.q[1][0], 0.03, "axis free-orientation path ignores authored rotation");
    final axisCompiler = ProgramCompiler(solver,
      ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0)),
      "work",
      {
        maxVelocity: [for (_ in 0...4) 0.1],
        maxAcceleration: [for (_ in 0...4) 0.4],
        maxJerk: [for (_ in 0...4) 4.0],
        jerkProvenance: [for (_ in 0...4) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(4, 0.001, 0.001, 0.001)
      });
    check((axisCompiler.jointPathPlanner is materia.motion.robot.AxisJointPathPlanner),
      "compiler defaults to the exact logical-axis planner");
    check(axisCompiler.forWorker().jointPathPlanner != axisCompiler.jointPathPlanner,
      "axis worker owns its path planner");
    axisCompiler.pathEventSchedule = (op, offset, last, ds, ts,
      events) -> events.concat([PathEvent(ds[1],
      "timed-dose",
      materia.motion.event.EventValue.Analog(ts[1]))]);
    final scheduledProgram = MotionProgram([materia.motion.program.MotionOp.FollowPath(path,
      "work",
      0.1,
      [])]);
    for (scheduledCompiler in [axisCompiler, axisCompiler.forWorker()]) {
      final compiled = scheduledCompiler.compile(scheduledProgram, q, Int64.ofInt(400));
      defer compiled.dispose();
      final event = compiled.blocks[0].plans[0].events[0];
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
    final measured = q.copy();
    measured[0] += 0.00009;
    measured[1] -= 0.000135;
    final measuredCurve = planner.plan(path,
      PathRequest([0.0, path.length()],
      [target, path.poseAt(path.length())],
      measured,
      IkTolerance(0.0001, 0.0001),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      {maxCandidates: 32, freedoms: [OrientationPolicy.Fixed, OrientationPolicy.Fixed]}));
    near(measuredCurve.q[0][0], measured[0], "axis planner preserves an admissible measured leader start");
    near(measuredCurve.q[0][1], measured[1], "axis planner preserves the measured follower in logical tolerance");
    final arcStart = Transform3(0.02, 0.0, 0.0);
    final joined = PosePath("work",
      [
        PoseLine(PoseWaypoint(Transform3(0.02, -0.01, 0.0), 1e-6, 1e-6),
          PoseWaypoint(arcStart, 1e-6, 1e-6),
          OrientationPolicy.Fixed,
          0.1,
          0.1),
        PoseArc(PoseWaypoint(arcStart, 1e-6, 1e-6),
          PoseWaypoint(Transform3(0.02 / Math.sqrt(2.0), 0.02 / Math.sqrt(2.0), 0.0), 1e-6, 1e-6),
          PoseWaypoint(Transform3(0.0, 0.02, 0.0), 1e-6, 1e-6),
          OrientationPolicy.Fixed,
          0.1)
      ]);
    final distances = [0.0, joined.primitives[0].length(), joined.length()];
    final start = solver.solvePose(joined.poseAt(0.0), q, IkTolerance(), OrientationPolicy.Fixed);
    if (start == null) throw "joined axis path start pose is unreachable";
    final joinedCurve = planner.plan(joined,
      PathRequest(distances,
      [for (s in distances) joined.poseAt(s)],
      start,
      IkTolerance(),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      {maxCandidates: 32, freedoms: [for (_ in distances) OrientationPolicy.Fixed]}));
    near(joinedCurve.qDoublePrime[1][0], -50.0, "axis arc preserves exact outgoing curvature", 1e-6);
    near(joinedCurve.qDoublePrime[1][1], 75.0, "axis arc scales follower curvature", 1e-6);
    near(joinedCurve.qDoublePrimeBefore[1][1], 0.0, "axis join retains incoming line curvature");
    final invalidStart = q.copy();
    invalidStart[1] += 0.001;
    var failure = "";
    try planner.plan(path,
      PathRequest([0.0, path.length()],
      [target, path.poseAt(path.length())],
      invalidStart,
      IkTolerance(),
      [for (_ in 0...4) 0.1],
      [for (_ in 0...4) 0.1],
      {maxCandidates: 32, freedoms: [OrientationPolicy.Fixed, OrientationPolicy.Fixed]})) catch (error:Exception)
      failure = '$error';
    check(failure.contains("joint mapping"), "axis planner rejects an inconsistent pinned follower");
    check(solver.solvePose(Transform3(0.06), q, IkTolerance(), null) == null,
      "axis IK rejects poses beyond logical limits");
  }

  public function testDualMotorAxisRunsThroughSimulation():Void {
    final model = RobotModel("dual-motor-x");
    final base = model.addLink(Link("gantry.base"));
    final left = model.addLink(Link("gantry.left"));
    final right = model.addLink(Link("gantry.right"));
    final leftJoint = model.addJoint(Joint("x.left", JointType.Prismatic, base, left, "x.left"));
    final rightJoint = model.addJoint(Joint("x.right", JointType.Prismatic, left, right, "x.right"));
    for (joint in [leftJoint, rightJoint]) {
      joint.limits.lower = 0.0;
      joint.limits.upper = 0.08;
      joint.limits.velocity = 0.1;
    }
    final blueprint = MotionSystemBlueprint.fromRobotModel(model,
      [MotionAxisBlueprint("x", ["x.left", "x.right"], 0.0, 0.08, 0.08, 0.4)]);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("dual-motor-x",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    final logicalAxis = machine.axis("x");
    check(logicalAxis != null && logicalAxis.jointIndices.length == 2,
      "one logical axis exposes both dual-motor joints");

    machine.home();
    runMotion(machine, simulationHarness);
    machine.moveAxes([AxisTarget("x", 0.035)], MotionOptions(0.08, 0.4));
    runMotion(machine, simulationHarness);
    final snapshot = robot.snapshot();
    near(snapshot.positions.get(0), 0.035, "dual-motor axis reaches its logical target on motor one", 1e-5);
    near(snapshot.positions.get(1), 0.035, "dual-motor axis reaches its logical target on motor two", 1e-5);
    simulationHarness.dispose();
  }
}

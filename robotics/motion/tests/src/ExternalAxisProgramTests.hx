import RobotKitRuntime;
import TrajectoryCore;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PosePrimitive;
import materia.motion.path.PoseWaypoint;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.ProgramPlanner;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.core.RobotCommand;
import materia.robot.model.JointType;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Transform3;
import std.Int64;
import std.crypto.Sha256;
import std.fs.Files;
import std.json.JsonValue;

/** Programs with more axes than the tool needs: redundant arms, rails and positioners. */
class ExternalAxisProgramTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  /** D3: a 7-axis arm keeps its swivel point by point, and a path picks and smooths it as a whole. */
  public function testRedundantArmPaths():Void {
    final fixture = buildSevenAxisArmFixture();
    final arm = fixture.arm;
    check(arm.redundant(), "a 7-axis arm has a swivel by default");
    final start = [0.3, 0.6, 0.5, -1.2, 0.3, 0.8, 0.2];
    final swivel = arm.swivelAngle(start);
    check(Math.isFinite(swivel), 'the swivel is defined at the start ($swivel)');
    final pose = arm.tcpPose(start);
    final turned = arm.solve(pose, start, materia.robot.manipulation.IkOptions().atSwivel(swivel + 0.5));
    check(turned.converged, "the same tool pose solves at another swivel");
    near(arm.swivelAngle(turned.q), swivel + 0.5, "the arm turns to the asked swivel", 1e-3);
    final reached = arm.tcpPose(turned.q).translation();
    near(reached.x, pose.translation().x, "the tool stays put while the elbow turns (x)", 1e-4);
    near(reached.z, pose.translation().z, "the tool stays put while the elbow turns (z)", 1e-4);

    // Point by point, the elbow no longer drifts with each solve.
    final solver = ManipulatorKinematics(arm, 1e-8);

    // A joint rate for a tool twist moves the swivel exactly at the asked rate.
    final askedSwivelRate = 0.7;
    final twist = Twist6(0.05, 0.0, -0.02, 0.0, 0.1, 0.0);
    final rate = solver.solveDifferential(start, twist, [askedSwivelRate], null);
    check(rate != null, "a 7-axis arm has a joint rate for a tool twist");
    if (rate == null) throw "expected joint rate for tool twist";
    final tool = arm.tcpJacobian(start);
    final wanted = twist.toArray();
    for (row in 0...6) {
      var made = 0.0;
      for (j in 0...7) made += tool[row * 7 + j] * rate[j];
      near(made, wanted[row], 'the rate makes the twist (row $row)', 1e-9);
    }
    final gradient = arm.swivelJacobian(start);
    if (gradient == null) throw "expected swivel Jacobian";
    var swivelRate = 0.0;
    for (j in 0...7) swivelRate += gradient[j] * rate[j];
    near(swivelRate, askedSwivelRate, "the swivel moves at the asked rate", 1e-9);
    final step = 1e-6;
    near(gradient[3],
      (arm.swivelAngle([for (j in 0...7) j == 3 ? start[j] + step
      : start[j]]) - arm.swivelAngle([for (j in 0...7) j == 3 ? start[j] - step : start[j]])) / (2 * step),
      "the swivel Jacobian is the angle's derivative",
      1e-5);
    final tolerance = IkTolerance();
    final startPose = solver.forward(start);
    var q = start;
    var drift = 0.0;
    for (i in 1...21) {
      final target = Transform3(startPose.x,
        startPose.y + 0.01 * i,
        startPose.z,
        startPose.qx,
        startPose.qy,
        startPose.qz,
        startPose.qw);
      final solved = solver.solvePose(target, q, tolerance, null);
      check(solved != null, 'point IK reaches step $i');
      if (solved == null) throw 'point IK returned null at step $i';
      q = solved;
      drift = Math.max(drift, Math.abs(arm.swivelAngle(q) - swivel));
    }
    check(drift < 1e-3, 'point IK keeps the swivel along a 20 cm move ($drift rad)');

    // The same line solved point by point, each solve seeded by the last: the baseline.
    final endPose = Transform3(startPose.x - 0.1,
      startPose.y + 0.3,
      startPose.z - 0.15,
      startPose.qx,
      startPose.qy,
      startPose.qz,
      startPose.qw);
    var pointTravel = 0.0;
    {
      var chain = start;
      for (i in 1...36) {
        final f = i / 35.0;
        final target = Transform3(startPose.x - 0.1 * f,
          startPose.y + 0.3 * f,
          startPose.z - 0.15 * f,
          startPose.qx,
          startPose.qy,
          startPose.qz,
          startPose.qw);
        final solved = solver.solvePose(target, chain, tolerance, null);
        check(solved != null, 'the line solves point by point at $f');
        if (solved == null) throw 'point-by-point IK returned null at $f';
        for (j in 0...7) pointTravel += Math.abs(solved[j] - chain[j]);
        chain = solved;
      }
    }

    // The resolver's rate of its smoothed swivel along the line is the curve's own derivative: it matches the
    // centred difference of the solved swivels (which sit exactly on that curve) to the difference's own accuracy.
    {
      final distances = [for (i in 0...36) 0.5 * i / 35.0];
      final poses:Array<Transform3> = [];
      for (i in 0...36) {
        final f = i / 35.0;
        poses.push(Transform3(startPose.x - 0.1 * f,
          startPose.y + 0.3 * f,
          startPose.z - 0.15 * f,
          startPose.qx,
          startPose.qy,
          startPose.qz,
          startPose.qw));
      }
      final solved = solver.solvePathWithRates(materia.motion.kinematics.PathRequest(distances,
        poses,
        start,
        tolerance,
        [for (_ in 0...7) 0.5],
        [for (_ in 0...7) 2.0],
        {maxCandidates: 48}));
      final exact = solved.redundancyRates;
      check(exact != null && exact.length == 36 && exact[0].length == 1, "a redundant path reports its swivel rates");
      if (exact != null) {
        var worstRate = 0.0;
        var scale = 0.0;
        // Away from the ends: the first sample is pinned to the start, which the smoothed curve is not.
        for (i in 4...32) {
          final nextConfig = solved.configurations[i + 1];
          final prevConfig = solved.configurations[i - 1];
          if (nextConfig == null || prevConfig == null) throw 'missing solved configuration around $i';
          var turn = arm.swivelAngle(nextConfig) - arm.swivelAngle(prevConfig);
          while (turn > Math.PI) turn -= 2.0 * Math.PI;
          while (turn < -Math.PI) turn += 2.0 * Math.PI;
          worstRate = Math.max(worstRate, Math.abs(exact[i][0] - turn / (distances[i + 1] - distances[i - 1])));
          scale = Math.max(scale, Math.abs(exact[i][0]));
        }
        check(worstRate <= 0.05 * Math.max(scale, 1e-3) + 1e-4,
          'the swivel rates are the smoothed curve\'s derivative (worst ${worstRate} against a scale of ${scale})');
      }
    }

    // A compiled line: the swivel is chosen for the whole path and changes smoothly.
    final limits = ValidationLimits(7, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...7) limits.jerk(joint, 20.0);
    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...7) 2.0],
        maxAcceleration: [for (_ in 0...7) 4.0],
        maxJerk: [for (_ in 0...7) 20.0],
        jerkProvenance: [for (_ in 0...7) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(7, 0.02, 0.02, 0.02)
      });
    final line = compiler.compile(MotionProgram([MotionOp.MoveL(endPose, "work", 0.1, Blend.ExactStop)]),
      start,
      Int64.ofInt(400));
    final plan = line.blocks[0].plans[0];
    check(plan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "the 7-axis line meets the Cartesian tolerance");
    final samples = 200;
    final angles:Array<Float> = [];
    var worstJump = 0.0;
    var planTravel = 0.0;
    var previous:Null<Array<Float>> = null;
    for (k in 0...(samples + 1)) {
      final joints = plan.evaluate(plan.durationSeconds * k / samples).positions;
      angles.push(arm.swivelAngle(joints));
      if (previous != null) {
        for (j in 0...7) {
          worstJump = Math.max(worstJump, Math.abs(joints[j] - previous[j]));
          planTravel += Math.abs(joints[j] - previous[j]);
        }
      }
      previous = joints;
    }
    var worstBend = 0.0;
    for (k in 1...samples) worstBend = Math.max(worstBend, Math.abs(angles[k + 1] - 2.0 * angles[k] + angles[k - 1]));
    check(worstJump < 0.05, 'the 7-axis line moves its joints smoothly ($worstJump rad per sample)');
    check(worstBend < 5e-3, 'the swivel changes smoothly along the line ($worstBend)');
    // Choosing the swivel for the whole path moves the joints less than solving point by point.
    check(planTravel < 0.8 * pointTravel,
      'the path moves the joints less than point-by-point IK ($planTravel vs $pointTravel rad)');
    line.dispose();
  }

  /** D6: a path on a turning workpiece, planned over the arm, its rail and the positioner as one plan. */
  public function testExternalPathPosture():Void {
    final fixture = buildWorkcellFixture();
    final flange = [for (frame in fixture.model.frames) if (frame.name == "flange") frame][0];
    // The last wrist axis is local +Y; make it the tool's free wire axis.
    flange.rotation = [-Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5)];
    final work = [for (frame in fixture.model.frames) if (frame.name == "work") frame][0];
    final group = materia.robot.manipulation.KinematicGroup(fixture.model, fixture.model.links[0].id, flange.id,
      work.id,
      null);
    final solver = ManipulatorKinematics(group, 1e-8);
    final preferred = [0.75, 1.57, -1.2, 1.6, -1.97, -1.57, 0.0, 0.0];
    final start = preferred.copy();
    start[6] = 0.5;
    solver.preferredPosture = preferred;
    final target = solver.forward(preferred);
    // Posture preference is a cost per metre of path against time-like
    // motion: held over half a metre, it outweighs the motion of unwinding
    // the free spin, which a short path would keep.
    final count = 11;
    final route = solver.solvePath(materia.motion.kinematics.PathRequest([for (i in 0...count) 0.05 * i],
      [for (i in 0...count) i == 0 ? solver.forward(start) : target],
      start,
      IkTolerance(),
      [for (_ in 0...8) 1.0],
      [for (_ in 0...8) 1.0],
      {maxCandidates: 4, freedoms: [for (_ in 0...count) OrientationPolicy.FreeAboutTool]}));
    final end = route[count - 1];
    check(end != null && Math.abs(end[6]) < 0.01,
      "whole-path external redundancy retains the requested arm posture instead of the seed's wrist winding");
    if (end != null) {
      final reached = solver.forward(end);
      check(Math.sqrt(Math.pow(reached.x - target.x, 2) + Math.pow(reached.y - target.y,
        2) + Math.pow(reached.z - target.z,
        2)) < 1e-4,
        "posture preference preserves the hard TCP target");
      check(materia.motion.robot.ToolFreedom.orientationError(reached, target, OrientationPolicy.FreeAboutTool) < 0.001,
        "posture preference preserves the hard wire direction");
    }
  }

  public function testCoordinatedExternalAxes():Void {
    final fixture = buildWorkcellFixture();
    final cell = fixture.group;
    check(cell.dofCount() == 8, 'the group holds the rail, the arm and the turntable (${cell.dofCount()})');
    check(cell.external[0] && !cell.external[1] && cell.external[7], "the rail and the turntable are external axes");
    check(cell.swivel == null, "six arm joints plus external axes do not create a seven-joint swivel");
    final solver = ManipulatorKinematics(cell, 1e-8);
    check(solver.redundancy() == null, "derived external axes are ladder coordinates, not a swivel parameterization");
    final tolerance = IkTolerance();
    // Rail in front of the table, arm reaching forward with the tool pointing down.
    final start = [0.75, 1.57, -1.2, 1.6, -1.97, -1.57, 0.0, 0.0];
    final preferred = cell.solve(cell.tcpPose(start), start, materia.robot.manipulation.IkOptions().preferring(start));
    check(preferred.converged && preferred.q.length == 8, "posture preference retains the external coordinates");

    // The relative Jacobian is the derivative of the tool pose in the work frame.
    final jacobian = cell.tcpJacobian(start);
    final eps = 1e-6;
    for (column in [0, 2, 7]) {
      final plus = start.copy();
      plus[column] += eps;
      final minus = start.copy();
      minus[column] -= eps;
      final a = solver.forward(plus);
      final b = solver.forward(minus);
      near(jacobian[column], (a.x - b.x) / (2 * eps), 'relative Jacobian x column $column', 1e-6);
      near(jacobian[8 + column], (a.y - b.y) / (2 * eps), 'relative Jacobian y column $column', 1e-6);
    }

    // A 0.3 m circle round the workpiece, starting on the side facing the arm, the tool pointing down and
    // turning with the circle's tangent (as a torch or cutter follows a seam). The far side is out of the
    // arm's reach, so the turntable must bring it round, and in the world the tool then barely turns.
    final radius = 0.3;
    final lines:Array<PosePrimitive> = [];
    function onCircle(turn:Float):Transform3 {
      final angle = -0.5 * Math.PI + turn;
      final half = 0.5 * turn;
      // Rz(turn) · (pointing down: half a turn about X).
      return Transform3(radius * Math.cos(angle), radius * Math.sin(angle), 0.15, Math.cos(half), Math.sin(half), 0,
        0);
    }
    final points = [for (k in 0...33) onCircle(2.0 * Math.PI * k / 32)];
    // Enter the circle in the configuration that leaves the turntable nearest home.
    final options = solver.sampleCandidates(points[0], 8, tolerance, null);
    check(options.length > 0, "the circle's first point is reachable");
    var entry = options[0];
    for (option in options) {
      if (Math.abs(option[7]) < Math.abs(entry[7])) entry = option;
    }
    solver.preferredPosture = entry;
    final moved = entry.copy();
    moved[0] += 0.5;
    moved[7] += 1.0;
    final preferences = materia.motion.robot.JointPathPreferences(solver);
    near(preferences.cost(cell, points[0], moved),
      preferences.cost(cell, points[0], entry),
      "the preferred posture is the arm's: moving the rail and turntable costs nothing",
      1e-12);
    for (k in 0...32) {
      lines.push(PoseLine(PoseWaypoint(points[k], 0.0005, 0.005),
        PoseWaypoint(points[k + 1], 0.0005, 0.005),
        OrientationPolicy.Interpolated,
        0.1,
        0.1));
    }
    final path = PosePath("work", lines);
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    final limits = ValidationLimits(8, Int64.ofInt(blueprint.revision), Int64.ofInt(blueprint.calibrationRevision));
    for (joint in 0...8) limits.jerk(joint, 20.0);
    final compiler = ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...8) 1.0],
        maxAcceleration: [for (_ in 0...8) 2.0],
        maxJerk: [for (_ in 0...8) 20.0],
        jerkProvenance: [for (_ in 0...8) "ProgramTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(8, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.0025
      });
    final compiled = compiler.compile(MotionProgram([MotionOp.FollowPath(path, "work", 0.05, [])]),
      entry,
      Int64.ofInt(500));
    // The polygon's corners are sharp, so the circle is one plan per side, each stopping at its corner.
    final plans = [for (block in compiled.blocks) for (plan in block.plans) plan];
    check(plans.length == 32, 'the circle is planned side by side (${plans.length} plans)');
    for (plan in plans) {
      check(plan.report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
        == TrajectoryCoreConstants.MK_CHECK_PASSED,
        "the tool follows the circle on the turning workpiece");
    }
    final plan = plans[plans.length - 1];
    var turned = 0.0;
    var railMoved = 0.0;
    var armMoved = 0.0;
    final first = plans[0].evaluate(0.0).positions;
    for (each in plans) {
      for (k in 0...11) {
        final q = each.evaluate(each.durationSeconds * k / 10).positions;
        turned = Math.max(turned, Math.abs(q[7] - first[7]));
        railMoved = Math.max(railMoved, Math.abs(q[0] - first[0]));
        for (j in 1...7) armMoved = Math.max(armMoved, Math.abs(q[j] - first[j]));
      }
    }
    check(turned > Math.PI, 'the positioner turns the workpiece round ($turned rad)');
    // The search weighs external-axis motion at a tenth of the arm's: the work turns, the arm barely moves.
    check(armMoved < 0.1 * turned, 'the arm moves far less than the turntable ($armMoved rad against $turned)');

    // One plan drives every joint of the cell on one clock.
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint);
    final robot = SimulatedRobot("workcell",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    robot.submit(RobotCommand.JointTargets([for (j in 0...8) materia.robot.core.JointTarget.position(j, entry[j])],
      null));
    var tick = 0;
    for (_ in 0...300) harness.step(Int64.ofInt(++tick));
    // Executed through the program runner, which streams the long plan to the runtime in chunks.
    final motion = ManipulatorMotion(robot,
      compiler,
      _ -> null,
      function() return {events: [], overflow: false},
      cell.jointIndices());
    motion.run(MotionProgram([MotionOp.FollowPath(path, "work", 0.05, [])]));
    function offPath(tool:Transform3):Float {
      var best = Math.POSITIVE_INFINITY;
      for (k in 0...32) {
        final a = points[k];
        final b = points[k + 1];
        final dx = b.x - a.x;
        final dy = b.y - a.y;
        final dz = b.z - a.z;
        final f = Math.max(0.0,
          Math.min(1.0,
          ((tool.x - a.x) * dx + (tool.y - a.y) * dy + (tool.z - a.z) * dz) / (dx * dx + dy * dy + dz * dz)));
        final ex = tool.x - a.x - f * dx;
        final ey = tool.y - a.y - f * dy;
        final ez = tool.z - a.z - f * dz;
        best = Math.min(best, Math.sqrt(ex * ex + ey * ey + ez * ez));
      }
      return best;
    }
    var worst = 0.0;
    var guard = 0;
    while (!motion.completed && motion.failure == null && guard++ < 10000) {
      motion.update(0.01);
      harness.step(Int64.ofInt(++tick));
      final q = [for (j in 0...8) robot.snapshot().positions.get(j)];
      worst = Math.max(worst, offPath(solver.forward(q)));
    }
    check(motion.completed, 'the coordinated program completes (${motion.failure})');
    check(worst < 1e-3, 'executed, the tool stays on the path in the work frame ($worst m)');
    near(robot.snapshot().positions.get(7),
      plan.evaluate(plan.durationSeconds).positions[7],
      "the turntable ends where the plan does",
      1e-4);
    harness.dispose();
    compiled.dispose();
  }
}

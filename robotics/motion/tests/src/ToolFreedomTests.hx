import materia.kinematics.LinearAlgebra;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.robot.ToolFreedom;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Tool freedom reaches pose IK, differential IK, path search and checked plans. */
class ToolFreedomTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testFreeSpinPath():Void {
    final rounded = Transform3(0, 0, 0, 0.1, 0.2, 0.3, Math.sqrt(0.86) * (1 - 1e-15));
    near(PoseMath.angle(rounded, rounded), 0, "Identical rounded quaternion has zero error", 1e-12);
    near(ToolFreedom.orientationError(rounded, rounded, OrientationPolicy.FreeAboutTool),
      0,
      "Identical rounded tool axis has zero error",
      1e-12);
    final small = Transform3(0, 0, 0, 0, 0, Math.sin(5e-10), Math.cos(5e-10));
    near(PoseMath.angle(Transform3(0, 0, 0, 0, 0, 0, 1), small),
      1e-9,
      "Tiny distinct rotations remain distinguishable",
      1e-15);
    final solver = cartesian(true);
    final seed = [0.0, 0.0, 0.0, 0.0];
    final target = Transform3(0.2, 0.1, 0.1, 0, 0, Math.sin(0.5), Math.cos(0.5));
    final tolerance = IkTolerance(1e-5, 1e-5, 200, 0.01);
    check(solver.solvePose(target, seed, tolerance, OrientationPolicy.Interpolated) == null,
      "XYZ+C cannot follow spin beyond its C travel");
    final free = solver.solvePose(target, seed, tolerance, OrientationPolicy.FreeAboutTool);
    check(free != null, "The same XYZ+C target is reachable with free spin");
    if (free == null) throw "expected free-spin solution";
    near(free[3], 0, "Free spin does not consume C travel", 1e-12);
    near(ToolFreedom.orientationError(solver.forward(free), target, OrientationPolicy.FreeAboutTool),
      0,
      "The constrained tool axis has zero orientation error",
      1e-12);
    final twist = Twist6(1, 0, 0, 0, 0, 8);
    final rate = solver.solveDifferential(seed, twist, null, OrientationPolicy.FreeAboutTool);
    check(rate != null, "Differential IK drops the free spin row");
    if (rate == null) throw "expected free-spin differential rate";
    near(rate[0], 1, "Differential IK retains the position row", 1e-8);
    near(rate[3], 0, "Differential IK leaves unneeded C still", 1e-12);
    solver.preferredOrientation = target;
    final preferred = solver.solvePose(Transform3(target.x, target.y, target.z),
      seed,
      tolerance,
      OrientationPolicy.FreeAboutTool);
    check(preferred != null, "An unreachable full orientation preference falls back to hard tool-axis rows");
    if (preferred == null) throw "expected preferred orientation fallback";
    near(preferred[3], 0.2, "Soft orientation preference reaches the closest permitted C orientation", 1e-5);
    final forked = cast(solver.fork(), ManipulatorKinematics);
    check(forked.preferredOrientation == solver.preferredOrientation,
      "Worker retains the immutable orientation preference");
    solver.preferredOrientation = null;
    solver.preferTargetOrientation = true;
    final authored = solver.solvePose(target, seed, tolerance, OrientationPolicy.FreeAboutTool);
    check(authored != null, "A target orientation preference leaves unreachable spin free");
    if (authored == null) throw "expected target-orientation preference solution";
    near(authored[3], 0.2, "An explicit target preference selects the closest permitted spin", 1e-5);
    final targetFork = cast(solver.fork(), ManipulatorKinematics);
    check(targetFork.preferTargetOrientation, "Worker retains the target orientation preference");
    solver.preferTargetOrientation = false;
    final compiler = compilerFor(solver);
    final path = PosePath("work",
      [PoseLine(PoseWaypoint(solver.forward(seed), 1e-4, 1e-4),
      PoseWaypoint(target, 1e-4, 1e-4),
      OrientationPolicy.FreeAboutTool,
      0.1,
      0.1)]);
    final compiled = compiler.compile(MotionProgram([MotionOp.FollowPath(path, "work", 0.1, [])]),
      seed,
      Int64.ofInt(20));
    final plan = compiled.blocks[0].plans[0];
    for (i in 0...101) {
      final q = plan.evaluate(plan.durationSeconds * i / 100).positions;
      check(Math.abs(q[3]) < 1e-10, "Compiled free-spin path holds C within its travel");
      near(ToolFreedom.orientationError(solver.forward(q), target, OrientationPolicy.FreeAboutTool),
        0,
        "Compiled path preserves the tool axis",
        1e-12);
    }
    compiled.dispose();
    final line = compiler.compile(MotionProgram([MotionOp.MoveL(target, "work", 0.1, Blend.ExactStop,
      OrientationPolicy.FreeAboutTool)]),
      seed,
      Int64.ofInt(21));
    check(line.blocks[0].plans.length == 1, "MoveL carries its explicit freedom into planning");
    line.dispose();
    final middle = PoseWaypoint(Transform3(0.1, 0.05, 0.05, 0, 0, Math.sin(0.2), Math.cos(0.2)), 1e-4,
      1e-4);
    final segmented = PosePath("work",
      [
        PoseLine(PoseWaypoint(solver.forward(seed), 1e-4, 1e-4),
          middle,
          OrientationPolicy.FreeAboutTool,
          0.1,
          0.1),
        PoseLine(middle, PoseWaypoint(target, 1e-4, 1e-4), OrientationPolicy.FreeAboutTool, 0.1, 0.1)
      ]);
    final joined = compiler.compile(MotionProgram([MotionOp.FollowPath(segmented, "work", 0.1, [])]),
      seed,
      Int64.ofInt(22));
    check(joined.blocks[0].plans.length == 1,
      "Continuous path tolerates a change in the free spin rate at its junction");
    joined.dispose();
    final fullMiddle = PoseWaypoint(Transform3(0.1, 0.05, 0.05, 0, 0, Math.sin(0.01), Math.cos(0.01)),
      1e-4, 1e-4);
    final fullEnd = PoseWaypoint(Transform3(0.2, 0.1, 0.1, 0, 0, Math.sin(0.05), Math.cos(0.05)), 1e-4,
      1e-4);
    final hardSpin = PosePath("work",
      [
        PoseLine(PoseWaypoint(solver.forward(seed), 1e-4, 1e-4),
          fullMiddle,
          OrientationPolicy.Interpolated,
          0.1,
          0.1),
        PoseLine(fullMiddle, fullEnd, OrientationPolicy.Interpolated, 0.1, 0.1)
      ]);
    final stopped = compiler.compile(MotionProgram([MotionOp.FollowPath(hardSpin, "work", 0.1, [])]),
      seed,
      Int64.ofInt(23));
    check(stopped.blocks[0].plans.length == 2,
      "Hard spin rate discontinuity still creates an exact stop at its junction");
    stopped.dispose();
  }

  public function testNumericalZeroMove():Void {
    final solver = cartesian(true);
    final seed = [0.1, 0.1, 0.1, 0.0];
    final target = Transform3(seed[0] + 1e-16, seed[1], seed[2], 0, 0, Math.sin(0.5), Math.cos(0.5));
    final compiled = compilerFor(solver).compile(MotionProgram([
      MotionOp.SetOutput("torch.enable", materia.motion.event.EventValue.Digital(true)),
      MotionOp.MoveL(target, "work", 0.1, Blend.ExactStop, OrientationPolicy.FreeAboutTool)
    ]),
      seed,
      Int64.ofInt(32));
    final plan = compiled.blocks[0].plans[0];
    check(plan.events.length == 1, "Numerically stationary MoveL retains its leading output");
    final end = plan.evaluate(plan.durationSeconds).positions;
    for (i in 0...seed.length) near(end[i], seed[i], "Free spin at an unchanged tip holds the joints", 1e-12);
    compiled.dispose();
    final rotated = Transform3(seed[0] + 1e-16, seed[1], seed[2], 0, 0, Math.sin(0.05), Math.cos(0.05));
    final turn = compilerFor(solver).compile(MotionProgram([MotionOp.MoveL(rotated, "work", 0.1, Blend.ExactStop,
      OrientationPolicy.Interpolated)]),
      seed,
      Int64.ofInt(33));
    near(turn.blocks[0].plans[0].evaluate(turn.blocks[0].plans[0].durationSeconds).positions[3],
      0.1,
      "Numerical translation does not erase a constrained rotation",
      1e-4);
    turn.dispose();
  }

  public function testUnreachableTilt():Void {
    final solver = cartesian(false);
    final seed = [0.0, 0.0, 0.0];
    final target = Transform3(0.2, 0.1, 0.1, Math.sin(0.2), 0, 0, Math.cos(0.2));
    final compiler = compilerFor(solver);
    check(solver.solvePose(target, seed, IkTolerance(), OrientationPolicy.Fixed) == null,
      "XYZ rejects a tilted fixed-orientation target");
    var diagnostic = "";
    try compiler.compile(MotionProgram([MotionOp.MoveL(target, "work", 0.1, Blend.ExactStop,
      OrientationPolicy.Fixed)]),
      seed,
      Int64.ofInt(30)) catch (error:Exception) diagnostic = '$error';
    check(diagnostic.contains("orientation residual"),
      "A fixed-orientation MoveL cannot silently discard a tilted endpoint");
    final path = PosePath("work",
      [PoseLine(PoseWaypoint(target, 1e-4, 1e-4),
      PoseWaypoint(Transform3(0.3, 0.1, 0.1, target.qx, target.qy, target.qz, target.qw), 1e-4,
      1e-4),
      OrientationPolicy.Fixed,
      0.1,
      0.1)]);
    diagnostic = "";
    try compiler.compile(MotionProgram([MotionOp.FollowPath(path,
      "work", 0.1, [])]), seed, Int64.ofInt(31)) catch (error:Exception) diagnostic = '$error';
    check(diagnostic.contains("orientation residual") && diagnostic.contains("position residual"),
      'Unreachable fixed tilt names both hard residuals: $diagnostic');
    check(solver.solveDifferential(seed, Twist6(1, 0, 0, 0.4, 0, 0), null, OrientationPolicy.Fixed) == null,
      "XYZ rejects an impossible hard angular rate");
    final lastFailure = solver.lastFailure;
    check(lastFailure != null && lastFailure.contains("orientation velocity residual"),
      "Impossible differential IK names its angular residual");
    check(solver.solvePose(target, seed, IkTolerance(), OrientationPolicy.Free) != null,
      "Position-only XYZ ignores the same tilt");
    check(solver.solvePose(target, seed, IkTolerance(), OrientationPolicy.FreeAboutTool) == null,
      "Free spin retains tilt as a hard constraint");
  }

  public function testConeAndRedundancy():Void {
    final actual = Transform3(0, 0, 0);
    final spun = Transform3(0, 0, 0, Math.sin(0.5), 0, 0, Math.cos(0.5));
    near(ToolFreedom.orientationError(actual, spun,
      OrientationPolicy.Cone(materia.motion.path.Direction3.of([0, 0, 2]), 0.2)),
      0,
      "Cone axis is in the path frame, independently of waypoint orientation",
      1e-12);
    final cone = ToolFreedom.of(actual, OrientationPolicy.Cone(materia.motion.path.Direction3.of([1, 0, 0]), 0.3),
      0.01);
    final axis = ToolFreedom.toolAxis(cone.target);
    near(axis[0], 1, "Cone IK target aligns local tool Z with its path-frame axis", 1e-12);
    near(cone.orientationTolerance, 0.3, "Cone aperture becomes the IK orientation tolerance", 1e-12);
    final solver = cartesian(true, true);
    final start = [0.0, 0.0, 0.0, 0.0, 0.0];
    final poses:Array<Transform3> = [];
    final distances:Array<Float> = [];
    final policies:Array<OrientationPolicy> = [];
    for (i in 0...11) {
      final t = i / 10;
      poses.push(Transform3(0.2 * t, 0.1 * t, 0, 0, 0, Math.sin(t * 0.5), Math.cos(t * 0.5)));
      distances.push(0.224 * t);
      policies.push(OrientationPolicy.FreeAboutTool);
    }
    final request = PathRequest(distances,
      poses,
      start,
      IkTolerance(),
      [for (_ in start) 0.5],
      [for (_ in start) 1.0],
      {maxCandidates: 8, freedoms: policies});
    solver.preferredOrientation = poses[poses.length - 1];
    final result = solver.solvePathWithRates(request);
    check(result.configurations.length == poses.length, "External-axis path search preserves aligned freedom samples");
    for (i in 0...poses.length) {
      final q = result.configurations[i];
      check(q != null, "External-axis lattice and refinement solve the reduced tool task");
      if (q == null) throw 'missing configuration at $i';
      near(ToolFreedom.orientationError(solver.forward(q), poses[i], policies[i]),
        0,
        "External-axis route leaves impossible spin free",
        1e-12);
    }
    final last = result.configurations[result.configurations.length - 1];
    if (last == null) throw "missing final configuration";
    near(last[4], 0.2, "External-axis lattice and refinement retain the soft orientation preference", 1e-5);
  }

  public function testFullOrientationIdentity():Void {
    final fixture = buildContractArmFixture();
    final solver = ManipulatorKinematics(fixture.arm);
    final seed = [0.2, -0.3, 0.4, 0.1, 0.2, -0.1];
    final target = solver.forward([0.25, -0.35, 0.45, 0.15, 0.25, -0.15]);
    final tolerance = IkTolerance();
    final original = solver.solvePose(target, seed, tolerance, null);
    final legacy = fixture.arm.solve(Transform3.from(Vec3(target.x, target.y, target.z),
      Quat(target.qx, target.qy, target.qz, target.qw)),
      seed,
      IkOptions(tolerance.position, tolerance.orientation, tolerance.maxIterations, tolerance.damping));
    check(legacy.converged && original != null, "The G0 full-task solve reaches the comparison target");
    if (original == null) throw "expected G0 full-task solution";
    for (i in 0...6) check(original[i] == legacy.q[i], "Full pose IK retains G0 solver bits");
    final fixed = solver.solvePose(target, seed, tolerance, OrientationPolicy.Fixed);
    final interpolated = solver.solvePose(target, seed, tolerance, OrientationPolicy.Interpolated);
    check(fixed != null && interpolated != null, "Full 6R variants solve the same target");
    if (fixed == null || interpolated == null) throw "expected fixed and interpolated full 6R solutions";
    for (i in 0...6) {
      check(original[i] == fixed[i] && original[i] == interpolated[i],
        "Fixed and Interpolated preserve the original full IK bits");
    }
    final twist = Twist6(0.02, -0.01, 0.03, 0.01, 0.02, -0.03);
    final rates = solver.solveDifferential(seed, twist, null, null);
    final legacyRates = LinearAlgebra.dampedStep(fixture.arm.tcpJacobian(seed),
      6,
      6,
      [0, 1, 2, 3, 4, 5],
      twist.toArray(),
      solver.differentialDamping);
    if (rates == null || legacyRates == null) throw "expected full differential IK rates";
    for (i in 0...6) check(rates[i] == legacyRates[i], "Full differential IK retains G0 solver bits");
    final fixedRates = solver.solveDifferential(seed, twist, null, OrientationPolicy.Fixed);
    final interpolatedRates = solver.solveDifferential(seed, twist, null, OrientationPolicy.Interpolated);
    if (fixedRates == null || interpolatedRates == null) throw "expected fixed and interpolated differential rates";
    for (i in 0...6) {
      check(rates[i] == fixedRates[i] && rates[i] == interpolatedRates[i],
        "Fixed and Interpolated preserve the original full differential IK bits");
    }
    final redundant = buildSevenAxisArmFixture();
    final seven = ManipulatorKinematics(redundant.arm);
    final sevenSeed = [0.2, -0.4, 0.3, 0.6, -0.2, 0.4, 0.1];
    final sevenTarget = seven.forward([0.22, -0.42, 0.32, 0.62, -0.22, 0.42, 0.12]);
    final swivel = redundant.arm.swivelAngle(sevenSeed);
    final oldSeven = redundant.arm.solve(Transform3.from(Vec3(sevenTarget.x, sevenTarget.y, sevenTarget.z),
      Quat(sevenTarget.qx, sevenTarget.qy, sevenTarget.qz, sevenTarget.qw)),
      sevenSeed,
      IkOptions(tolerance.position, tolerance.orientation, tolerance.maxIterations,
      tolerance.damping).atSwivel(swivel,
      false));
    final newSeven = seven.solvePose(sevenTarget, sevenSeed, tolerance, OrientationPolicy.Interpolated);
    check(oldSeven.converged && newSeven != null, "The G0 swivel-preserving solve reaches the comparison target");
    if (newSeven == null) throw "expected redundant pose IK solution";
    for (i in 0...7) check(newSeven[i] == oldSeven.q[i], "Full redundant pose IK retains G0 solver bits");
  }

  public function testCaNearCableLimit():Void {
    final model = RobotModel("xyz-ca-bent-torch");
    final base = model.addLink(Link("base"));
    var parent = base;
    for (i in 0...5) {
      final child = model.addLink(Link('ca-link-$i'));
      final joint = model.addJoint(Joint('ca-joint-$i',
        i < 3 ? JointType.Prismatic : JointType.Revolute,
        parent,
        child));
      joint.axis = if (i == 0) [0.0, 1.0, 0.0] else if (i == 1) [1.0, 0.0, 0.0] else if (i == 2) [0.0, 0.0,
        -1.0] else if (i == 3) [
          0.0,
          0.0,
          1.0
        ] else [
          1.0,
          0.0,
          0.0
        ];
      joint.limits.lower = if (i < 3) 0 else if (i == 3) -Math.PI else -Math.PI / 2;
      joint.limits.upper = if (i == 0) 1 else if (i == 1) 1.2 else if (i == 2) 0.6 else if (i == 3) Math.PI
        else Math.PI / 2;
      if (i == 3) {
        joint.parentFramePosition = [0.0, -0.367, 1.4025];
        joint.parentFrameRotation = [Math.cos(Math.PI / 8), Math.sin(Math.PI / 8), 0.0, 0.0];
      }
      if (i == 4) joint.parentFramePosition = [-0.074, 0.0, 0.122];
      parent = child;
    }
    final flange = model.addFrame(Frame("ca-flange", parent));
    flange.position = [0.074, 0.0, 0.070];
    final clock = Quat.fromAxisAngle(Vec3(0, 0, 1), Math.PI / 4);
    final offset = Transform3.from(clock.rotate(Vec3(0.1365, 0, 0.3105)),
      clock.multiply(Quat.fromAxisAngle(Vec3(0, 1, 0), Math.PI / 4)));
    final solver = ManipulatorKinematics(KinematicGroup(model, base.id, flange.id, null, offset, {externalAxes: [
      "ca-joint-0",
      "ca-joint-1",
      "ca-joint-2"
    ]}));
    solver.preferTargetOrientation = true;
    final goal = [0.9081, 0.5779, 0.0922, -2.91185, -0.02117];
    final target = solver.forward(goal);
    final tolerance = IkTolerance(5e-5, 1e-3, 300, 0.03);
    final candidates = solver.sampleCandidates(target, 12, tolerance, OrientationPolicy.FreeAboutTool);
    check(candidates.length > 0, "Bent torch CA sampling reaches the seam near the C cable limit");
    for (q in candidates) {
      check(PoseMath.distance(solver.forward(q), target) <= tolerance.position,
        "CA candidate reaches the authored wire tip");
      near(ToolFreedom.orientationError(solver.forward(q), target, OrientationPolicy.FreeAboutTool),
        0,
        "CA candidate preserves the wire direction",
        tolerance.orientation);
    }
    final distances:Array<Float> = [];
    final poses:Array<Transform3> = [];
    final policies:Array<OrientationPolicy> = [];
    for (i in 0...11) {
      final q = goal.copy();
      q[1] += i * 0.002;
      q[3] += i * 0.01;
      distances.push(i * 0.005);
      poses.push(solver.forward(q));
      policies.push(OrientationPolicy.FreeAboutTool);
    }
    final route = solver.solvePathWithRates(PathRequest(distances,
      poses,
      goal,
      tolerance,
      [for (_ in goal) 0.2],
      [for (_ in goal) 1.0],
      {maxCandidates: 12, freedoms: policies}));
    check(route.redundancyRates == null, "A fully constrained CA path has no external-axis redundancy curve");
    for (i in 0...poses.length) {
      final q = route.configurations[i];
      check(q != null, "The fully constrained CA path stays on its entry branch");
      if (q == null) throw 'missing CA configuration at $i';
      check(PoseMath.distance(solver.forward(q), poses[i]) <= tolerance.position,
        "CA path follows the authored tip positions");
      near(ToolFreedom.orientationError(solver.forward(q), poses[i], policies[i]),
        0,
        "CA path follows the authored wire axes",
        tolerance.orientation);
      near(q[3], goal[3] + i * 0.01, "CA path has no C branch flip", 1e-3);
    }
  }

  function compilerFor(solver:ManipulatorKinematics):ProgramCompiler {
    final count = solver.jointCount();
    final limits = ValidationLimits(count, Int64.ofInt(1), Int64.ofInt(0));
    for (i in 0...count) {
      limits.position(i, -1, 1);
      limits.velocity(i, 1);
      limits.acceleration(i, 2);
      limits.jerk(i, 20);
    }
    return ProgramCompiler(solver,
      limits,
      "work",
      {
        maxVelocity: [for (_ in 0...count) 1.0],
        maxAcceleration: [for (_ in 0...count) 2.0],
        maxJerk: [for (_ in 0...count) 20.0],
        jerkProvenance: [for (_ in 0...count) "ToolFreedomTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(count, 0.001, 0.001, 0.001)
      },
      {
        cartesianResolution: 0.01,
        maxJointJump: 0.5,
        positionTolerance: 1e-4,
        orientationTolerance: 1e-4,
        ikTolerance: IkTolerance(1e-5, 1e-5, 200, 0.01)
      });
  }

  function cartesian(rotary:Bool, track:Bool = false):ManipulatorKinematics {
    final model = RobotModel("tool-freedom-xyz");
    final base = model.addLink(Link("base"));
    var parent = base;
    final count = (rotary ? 4 : 3) + (track ? 1 : 0);
    for (i in 0...count) {
      final child = model.addLink(Link('link-$i'));
      final coordinate = i - (track ? 1 : 0);
      final rotation = coordinate == 3;
      final joint = model.addJoint(Joint('joint-$i',
        rotation ? JointType.Revolute : JointType.Prismatic,
        parent,
        child));
      joint.axis = if (rotation) [0.0, 0.0,
        1.0] else [for (k in 0...3)(if (k == (if (coordinate < 0) 0 else coordinate)) 1.0 else 0.0)];
      joint.limits.lower = rotation ? -0.2 : -1.0;
      joint.limits.upper = rotation ? 0.2 : 1.0;
      parent = child;
    }
    final flange = model.addFrame(Frame("flange", parent));
    return ManipulatorKinematics(KinematicGroup(model, base.id, flange.id, null, null,
      {externalAxes: track ? ["joint-0"] : null}));
  }
}

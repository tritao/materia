import MotionKitNative;
import RobotKitRuntime;
import TrajectoryCore;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.Feed;
import materia.motion.MotionOptions;
import materia.motion.Pose;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.TimedEvent;
import materia.motion.path.ArcSegment;
import materia.motion.path.CircularPlane;
import materia.motion.path.CircularSegment;
import materia.motion.path.CornerBlender;
import materia.motion.path.DistanceDrive.DriveInterval;
import materia.motion.path.GeometricPath;
import materia.motion.path.LineSegment;
import materia.motion.path.NativeJointPath;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PathPoint;
import materia.motion.path.PathTimeLaw;
import materia.motion.path.PathTimeLaw.PathTimeStage;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.BindingConstraint.BindingConstraintKind;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathPlanningOptions;
import materia.motion.planner.PathTimingBackend;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.SimplePathTiming;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.MotionSystem;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.MotionLimits;
import materia.motion.trajectory.PlanLimitError;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotStatus;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.trajectory.validation.ValidationGuarantee;
import materia.spatial.Transform3;
import std.Int64;

class PlannerTests extends MotionKitTestSupport {
  public function testPolynomialRestrictions():Void {
    final controls = [[-0.1, 0.03, 0.14, 0.24, -0.4, 1.2], [10000.0, 10000.2, 9999.6, 10000.1, 9999.8, 10000.4]];
    final original = [for (row in controls) row.copy()];
    final intervals = [[0.0, 1.0], [0.0, 0.5], [0.5, 1.0], [0.13, 0.87], [0.4, 0.40000001], [0.999, 1.0]];
    final weights = [1.0, 5.0, 10.0, 10.0, 5.0, 1.0];
    function value(row:Array<Float>, u:Float):Float {
      var result = 0.0;
      for (i in 0...6) result += weights[i] * Math.pow(u, i) * Math.pow(1 - u, 5 - i) * row[i];
      return result;
    }
    for (interval in intervals) {
      final from = interval[0];
      final to = interval[1];
      final restricted = materia.motion.math.QuinticPolynomial.slice(controls, from, to);
      for (axis in 0...2) {
        for (sample in 0...101) {
          final u = sample / 100.0;
          final expected = value(original[axis], from + (to - from) * u);
          check(Math.abs(value(restricted[axis], u) - expected) <= 256 * 2.220446049250313e-16 * Math.max(1.0,
            Math.abs(expected)),
            "Subcurve Bernstein evaluation preserves the original polynomial, including translated/tiny intervals");
        }
      }
    }
    for (axis in 0...2) {
      for (i in 0...6) {
        check(controls[axis][i] == original[axis][i],
          "Polynomial restriction does not mutate its source controls");
      }
    }
    final line = LineSegment(PathPoint(1e6, -0.4, 0.2),
      PathPoint(1e6 + 10, 2.4, 1.7));
    final lineControls = [for (axis in 0...3) [for (k in 0...6) {
      final p = line.pointAt(line.length() * (k / 5.0));
      if (axis == 0) p.x + 1e-5 else if (axis == 1) p.y - 2e-5 else p.z + 1e-5;
    }]];
    final lineBound = line.positionErrorBound(lineControls, 0, line.length());
    check(lineBound >= Math.sqrt(6e-10) && lineBound < Math.sqrt(6e-10) + 1e-6,
      "Translated line proof bounds a known Cartesian offset with only its arithmetic reserve");
    for (sample in 0...101) {
      final u = sample / 100.0;
      final p = line.pointAt(line.length() * u);
      final dx = value(lineControls[0],
        u) - p.x;
      final dy = value(lineControls[1], u) - p.y;
      final dz = value(lineControls[2], u) - p.z;
      check(Math.sqrt(dx * dx + dy * dy + dz * dz) <= lineBound,
        "Line Bernstein hull bounds every intermediate position");
    }
    // Cross-language migration must preserve the existing geometric allowance.
    final reference = controls.concat([[0.0, 0.1, -0.2, 0.3, -0.1, 0.0]]);
    final knots = [for (i in 0...129) Math.pow(i / 128.0, 1.4) * 3.2];
    for (interval in [[0.0, 3.2], [0.0, 0.5], [0.5, 1.0], [0.13, 2.87], [0.4, 0.40000001], [2.999, 3.2]]) {
      final from = interval[0];
      final to = interval[1];
      var expected = 0.0;
      for (cell in 0...128) {
        final low = Math.max(from, knots[cell]);
        final high = Math.min(to, knots[cell + 1]);
        if (high <= low) continue;
        final width = knots[cell + 1] - knots[cell];
        final a = (cell + (low - knots[cell]) / width) / 128;
        final b = (cell + (high - knots[cell]) / width) / 128;
        final left = materia.motion.math.QuinticPolynomial.slice(reference,
          Math.max(0, Math.min(1, (low - from) / (to - from))),
          Math.max(0, Math.min(1, (high - from) / (to - from))));
        final right = materia.motion.math.QuinticPolynomial.slice(reference,
          Math.max(0, Math.min(1, a)),
          Math.max(0, Math.min(1, b)));
        expected = Math.max(expected, materia.motion.math.QuinticPolynomial.differenceBound(left, right));
      }
      final flat = [for (row in reference) for (entry in row) entry];
      final native = MotionKitNative.mk_quintic_path_deviation(flat, flat, knots, from, to);
      check(native.status == 0, "Native geometric proof accepts the existing path representation");
      check(native.out_bound == expected, "Native geometric proof preserves the Bernstein bound exactly");
    }
  }
  public function new() {
    super();
  }

  public function testNativePathLowering():Void {
    final samples = JointPathSamples([0.0, 1.0, 2.0],
      [[0.0], [1.0], [4.0]],
      [[0.0], [2.0], [4.0]],
      [[2.0], [2.0], [2.0]]);
    final path = NativeJointPath(samples);
    final law = PathTimeLaw([
      PathTimeStage(Trajectory.nanoseconds(0.0), Trajectory.nanoseconds(1.0), 0.0,
        {speed: 1.0, acceleration: 0.0, jerk: 0.0}),
      PathTimeStage(Trajectory.nanoseconds(1.0), Trajectory.nanoseconds(1.0), 1.0,
        {speed: 1.0, acceleration: 0.0, jerk: 0.0})
    ]);
    near(law.distanceToTime(1.0), 1.0, "native path time law preserves knots");
    // Unit speed over two one-second stages, so distance equals time; times outside the law clamp to its ends.
    final distances = law.timesToDistances([0.0, 0.5, 1.0, 1.5, 2.0, 3.0, -1.0]);
    final expected = [0.0, 0.5, 1.0, 1.5, 2.0, 2.0, 0.0];
    check(distances.length == expected.length, "time-to-distance returns one distance per time");
    for (index in 0...expected.length) {
      near(distances[index],
        expected[index],
        "time-to-distance follows the stages",
        1e-12);
    }
    check(law.timesToDistances([]).length == 0, "time-to-distance accepts an empty batch");
    throws(() -> law.timesToDistances([0.5, Math.NaN]), "time-to-distance rejects non-finite times");
    final trajectory = path.lower(law, 1e-6);
    near(trajectory.evaluate(1.5).positions[0], 2.25, "native path lowering follows quadratic path");
    trajectory.dispose();
    law.dispose();
    final quartic = PathTimeLaw([PathTimeStage(Trajectory.nanoseconds(0.0),
      Trajectory.nanoseconds(1.0),
      0.0,
      {
        speed: 0.0,
        acceleration: 0.0,
        jerk: 0.0,
        snap: 48.0,
        crackle: 0.0
      })]);
    near(quartic.distanceToTime(0.125), 0.5, "quartic time law inverts its actual polynomial", 1e-12);
    near(quartic.timesToDistances([0.5])[0], 0.125, "quartic time law crosses the native binding intact", 1e-12);
    final curved = path.lower(quartic, 1e-7);
    near(curved.evaluate(0.5).positions[0],
      0.015625,
      "polynomial time law lowers through the existing geometry pipeline",
      1.001e-7);
    curved.dispose();
    quartic.dispose();
    path.dispose();
  }

  public function testRetainedTimingSnapshot():Void {
    final stream = materia.motion.planner.AffinePathTiming(1e-8).prepareStream(JointPathSamples([0.0, 1.0], [
      [0.0],
      [1.0]
    ], [
      [1.0],
      [1.0]
    ], [
      [0.0],
      [0.0]
    ]),
      PathTimingLimits([1.0], [2.0], [],
      {maxJerk: [10.0], jerkProvenance: ["Retained source fixture explicit jerk"]}),
      2);
    final geometry = stream.retainGeometry();
    stream.dispose();
    final source = PathTimeLaw([PathTimeStage(Int64.ofInt(0), Trajectory.nanoseconds(1), 0,
      {speed: 1, acceleration: 0, jerk: 0})]);
    final lowered = geometry.lower(source, 1e-10);
    near(lowered.evaluate(0.5).positions[0],
      0.5,
      "retained execution geometry survives source stream retirement",
      1e-12);
    lowered.dispose();
    source.dispose();
    geometry.dispose();
    final series = materia.motion.planner.TimedPathSeries();
    for (i in 0...2) {
      final law = PathTimeLaw([PathTimeStage(Int64.ofInt(0), Trajectory.nanoseconds(1), i,
        {speed: 1, acceleration: 0, jerk: 0})]);
      final trajectory = Trajectory.fromSegments([{
        timeFromStartNs: Int64.ofInt(0),
        durationNs: Trajectory.nanoseconds(1),
        coefficients: [[i * 1.0, 1.0]]
      }]);
      series.append(materia.motion.planner.TimedPath.ownLaw(law, trajectory), i, i + 1, i);
    }
    final snapshot = series.snapshot(Trajectory.nanoseconds(0.5), Trajectory.nanoseconds(1.5), 2);
    throws(() -> series.snapshot(Trajectory.nanoseconds(0.5), Trajectory.nanoseconds(1.5), 1),
      "timing snapshots refuse an exhausted source-window budget");
    final boundary = series.snapshot(Trajectory.nanoseconds(1), Trajectory.nanoseconds(1), 1);
    series.releaseBefore(Trajectory.nanoseconds(1.5));
    series.dispose();
    final copy = snapshot.retain();
    snapshot.dispose();
    for (time in [0.75, 1.0, 1.25, 2.0]) {
      final at = copy.retainAt(Trajectory.nanoseconds(time));
      near(at.law.timesToDistances([Int64.toFloat(at.localNs) * 1e-9])[0],
        time,
        "captured timing survives series retirement and independent snapshot disposal",
        1e-12);
      if (time == 1) {
        check(at.localNs == Int64.ofInt(0),
          "snapshot clock ownership is right-continuous at window boundaries");
      }
      at.law.dispose();
    }
    final at = boundary.retainAt(Trajectory.nanoseconds(1));
    check(at.localNs == Int64.ofInt(0), "a point snapshot retains only the boundary's right-hand law");
    at.law.dispose();
    boundary.dispose();
    throws(() -> copy.retainAt(Int64.ofInt(-1)), "snapshot refuses times before retained context");
    throws(() -> copy.retainAt(Trajectory.nanoseconds(2.1)), "snapshot refuses times beyond retained context");
    final changed = PathTimeLaw([PathTimeStage(Int64.ofInt(0),
      Trajectory.nanoseconds(1), 1.25, {speed: 0.5, acceleration: 0, jerk: 0})]);
    throws(() -> copy.replaceTail(Trajectory.nanoseconds(1.25), changed, Trajectory.nanoseconds(1), 2),
      "timing replacement reserves a bounded window for the new law before retaining owners");
    throws(() -> copy.replaceTail(Int64.ofInt(-1), changed, Trajectory.nanoseconds(1), 3),
      "timing replacement refuses an anchor outside retained history");
    throws(() -> copy.replaceTail(Trajectory.nanoseconds(1.25), changed, Int64.make(0x7fffffff, -1), 3),
      "timing replacement refuses integer clock overflow");
    final spliced = copy.replaceTail(Trajectory.nanoseconds(1.25), changed, Trajectory.nanoseconds(1), 3);
    changed.dispose();
    final suffixSeries = materia.motion.planner.TimedPathSeries();
    for (i in 0...2) {
      final distance = 1.25 + i * 0.5;
      final law = PathTimeLaw([PathTimeStage(Int64.ofInt(0),
        Trajectory.nanoseconds(1), distance, {speed: 0.5, acceleration: 0, jerk: 0})]);
      final trajectory = Trajectory.fromSegments([{
        timeFromStartNs: Int64.ofInt(0),
        durationNs: Trajectory.nanoseconds(1),
        coefficients: [[distance, 0.5]]
      }]);
      suffixSeries.append(materia.motion.planner.TimedPath.ownLaw(law, trajectory), distance, distance + 0.5, i);
    }
    final relativeSuffix = suffixSeries.snapshot(Int64.ofInt(0), Trajectory.nanoseconds(2), 2);
    final suffix = relativeSuffix.withEpochOffset(Trajectory.nanoseconds(1.25));
    relativeSuffix.dispose();
    suffixSeries.dispose();
    throws(() -> suffix.withEpochOffset(Int64.make(0x7fffffff,
      -1)), "multi-window suffix refuses clock epoch overflow");
    throws(() -> copy.replaceTailWith(Trajectory.nanoseconds(1.25), suffix, 3),
      "multi-window splice accounts for every retained owner before allocation");
    final revised = copy.replaceTailWith(Trajectory.nanoseconds(1.25), suffix, 4);
    suffix.dispose();
    for (time in [0.75, 1.249, 1.25, 2.0, 2.25, 3.25]) {
      final value = revised.distancesAt([Trajectory.nanoseconds(time)])[0];
      near(value,
        time < 1.25 ? time : 1.25 + 0.5 * (time - 1.25),
        "moving revision keeps old clocks and consecutive suffix epochs",
        1e-12);
    }
    final revisionBoundary = revised.retainAt(Trajectory.nanoseconds(2.25));
    check(revisionBoundary.localNs == Int64.ofInt(0), "second suffix window owns its exact admission clock");
    final distanceCopy = revised.copyTrajectory(Trajectory.nanoseconds(0.75), Trajectory.nanoseconds(3));
    throws(() -> revised.copyTrajectory(Trajectory.nanoseconds(1), Trajectory.nanoseconds(1)),
      "distance coefficient snapshot refuses an empty interval");
    throws(() -> revised.copyTrajectory(Int64.ofInt(-1), Trajectory.nanoseconds(1)),
      "distance coefficient snapshot refuses uncovered history");
    revisionBoundary.law.dispose();
    revised.dispose();
    for (time in [0.0, 0.499, 0.5, 1.0, 1.5, 2.25]) {
      final shifted = time + 0.75;
      near(distanceCopy.evaluate(time).positions[0],
        shifted < 1.25 ? shifted : 1.25 + 0.5 * (shifted - 1.25),
        "flat distance coefficients survive all source-law owners and preserve clipped epochs",
        1e-12);
    }
    distanceCopy.dispose();
    copy.dispose();
    throws(() -> copy.retainAt(Int64.ofInt(0)), "disposed timing snapshots cannot supply replacement context");
    for (time in [0.75, 1.0, 1.249, 1.25, 1.5, 2.25]) {
      final retained = spliced.retainAt(Trajectory.nanoseconds(time));
      final expected = time < 1.25 ? time : 1.25 + 0.5 * (time - 1.25);
      near(retained.law.timesToDistances([Int64.toFloat(retained.localNs) * 1e-9])[0],
        expected,
        "replacement preserves prefix clocks and the new law after source owners retire",
        1e-12);
      if (time == 1.25) check(retained.localNs == Int64.ofInt(0), "replacement owns the exact splice clock");
      retained.law.dispose();
    }
    throws(() -> spliced.retainAt(Trajectory.nanoseconds(2.3)), "replacement timing ends at its new domain");
    final bulk = spliced.distancesAt([for (time in [2.25, 0.75, 1.25, 1.0, 1.5, 1.25]) Trajectory.nanoseconds(time)]);
    final expectedBulk = [1.75, 0.75, 1.25, 1.0, 1.375, 1.25];
    for (i in 0...bulk.length) {
      near(bulk[i],
        expectedBulk[i],
        "bulk retained inverse preserves order and splice epochs",
        1e-12);
    }
    check(spliced.distancesAt([]).length == 0, "bulk retained inverse accepts an empty request");
    throws(() -> spliced.distancesAt([Trajectory.nanoseconds(2.3)]),
      "bulk retained inverse refuses an uncovered clock");
    spliced.dispose();
  }

  public function testRetainedAffineSource():Void {
    final stream = materia.motion.planner.AffinePathTiming(1e-9).prepareStream(JointPathSamples([0.0, 25.0], [
      [0.0],
      [25.0]
    ], [
      [1.0],
      [1.0]
    ], [
      [0.0],
      [0.0]
    ]),
      PathTimingLimits([1.0], [2.0], [],
      {maxJerk: [10.0], jerkProvenance: ["Retained affine preparation fixture"]}),
      2);
    stream.shapeDistance(materia.motion.trajectory.ShaperImpulses([0.0, 0.02, 0.04], [1.0, 2.0, 1.0]), 8192);
    final captured:Array<materia.motion.planner.PathTimingSource> = [];
    var done = false;
    while (!done) {
      switch stream.step() {
        case Waiting:
        case Done:
          done = true;
        case Ready(preview):
          final timed = preview.commitTiming();
          final law = timed.retainLaw();
          final source = law.retainSource();
          if (source == null) throw "Affine timing did not retain its source preparation";
          captured.push(source);
          law.dispose();
          timed.releaseDistanceMap();
          timed.trajectory.dispose();
      }
    }
    stream.dispose();
    check(captured.length > 2, "source fixture crosses production ten-second windows");
    for (i in 0...captured.length) {
      final original = captured[i];
      final source = original.retain();
      original.dispose();
      check(source.rawStageCount > 0 && source.blockCount > 0,
        "retained source survives stream and original owner disposal");
      check(Int64.compare(source.rawBeginNs, source.outputEpochNs) <= 0, "source retains the delayed raw halo");
      if (i > 0) {
        check(Int64.compare(source.rawBeginNs, source.outputEpochNs) < 0,
          "moving shaped windows preserve pre-boundary source history");
      }
      final raw = source.rawStages(8192);
      check(raw.length == source.rawStageCount && raw[0].startNs == source.rawBeginNs,
        "raw stages preserve the original global source clock");
      check(Int64.add(raw[raw.length - 1].startNs, raw[raw.length - 1].durationNs) == source.rawEndNs,
        "raw source clock covers its retained endpoint");
      if (source.rawStageCount > 1) {
        throws(() -> source.rawStages(source.rawStageCount - 1),
          "retained history refuses a resource budget below its actual size");
      }
      final block = source.blockAt(12.5);
      check(block.beginDistance <= 12.5 && block.endDistance >= 12.5 && block.maxJerk > 0 && block.generatingJerk > 0,
        "preparation retains safe jerk bounds and distinct generating controls");
      final impulses = source.impulses();
      if (impulses == null) throw "Retained shaped source lost its impulse kernel";
      near(impulses.tail(), 0.04, "retained kernel preserves the true tail", 1e-12);
      near(impulses.amplitudes[1], 0.5, "retained kernel preserves normalized weights", 1e-12);
      throws(() -> source.blockAt(-0.1), "source lookup rejects distances before geometry");
      throws(() -> source.blockAt(25.1), "source lookup rejects distances after geometry");
      source.dispose();
      throws(() -> source.block(0), "disposed source owners cannot expose preparation");
    }
    final manual = PathTimeLaw([PathTimeStage(Int64.ofInt(0), Trajectory.nanoseconds(1), 0,
      {speed: 1, acceleration: 0, jerk: 0})]);
    check(manual.retainSource() == null, "manual laws do not invent affine control provenance");
    manual.dispose();
  }

  public function testRetainedCurvedPathLowering():Void {
    var path = NativeJointPath(JointPathSamples([0.2, 0.5, 0.9],
      [[0.2, 0.002], [0.5, 0.0125], [0.9, 0.0405]],
      [[1.0, 0.02], [1.0, 0.05], [1.0, 0.09]],
      [[0.0, 0.1], [0.0, 0.1], [0.0, 0.1]]));
    var law = PathTimeLaw([PathTimeStage(Int64.ofInt(0), Trajectory.nanoseconds(1), 0.2,
      {speed: 0.6, acceleration: 0.2, jerk: 0})]);
    final sourcePath = path;
    path = sourcePath.retain();
    sourcePath.dispose();
    final sourceLaw = law;
    law = sourceLaw.retain();
    sourceLaw.dispose();
    final motion = path.lower(law, 1e-10);
    path.dispose();
    law.dispose();
    for (i in 0...101) {
      final state = motion.evaluate(i / 100.0);
      near(state.positions[1],
        0.05 * state.positions[0] * state.positions[0],
        "retained curved geometry survives source owner retirement",
        1.1e-10);
    }
    final limits = ValidationLimits(2, Int64.ofInt(1), Int64.ofInt(0));
    limits.velocity(0, 1);
    limits.acceleration(0, 2);
    limits.jerk(0, 10);
    limits.velocity(1, 2);
    limits.acceleration(1, 5);
    limits.jerk(1, 20);
    limits.continuity(0, 1e-9);
    limits.continuity(1, 1e-8);
    limits.continuity(2, 1e-6);
    check(!motion.validate(limits).hasFailure(), "retained curve uses continuous axis certification");
    motion.dispose();
  }

  public function testToppraPathTiming():Void {
    final path = JointPathSamples([0.0, 1.0], [[0.0], [1.0]], [[1.0], [1.0]], [[0.0], [0.0]]);
    final timed = ToppraPathTiming(1e-8).time(path, PathTimingLimits([0.4], [1.0]));
    check(timed.trajectory.durationSeconds() > 2.8 && timed.trajectory.durationSeconds() < 3.1,
      'TOPP-RA respects velocity limit (${timed.trajectory.durationSeconds()})');
    near(timed.distanceToTime(1.0), timed.trajectory.durationSeconds(), "TOPP-RA end distance maps to end time", 1e-6);
    check(timed.bindingConstraints.length > 0, "TOPP-RA reports binding constraints");
    // The direct inverse must agree with the forward map at every sample: time -> distance -> time.
    check(timed.hasDirectInverse(), "TOPP-RA timing offers the closed-form time-to-distance map");
    final duration = timed.trajectory.durationSeconds();
    final times = [for (sample in 0...401) duration * sample / 400];
    final mapped = timed.timesToDistances(times);
    var previousDistance = -1.0;
    for (index in 0...times.length) {
      check(mapped[index] >= previousDistance, "time-to-distance is monotonic");
      previousDistance = mapped[index];
      near(timed.distanceToTime(mapped[index]), times[index], "time-to-distance inverts distance-to-time", 1e-6);
    }
    near(mapped[0], 0.0, "time-to-distance starts at the path start", 1e-12);
    near(mapped[400], 1.0, "time-to-distance ends at the path end", 1e-6);
    timed.releaseDistanceMap();
    timed.trajectory.dispose();
  }

  public function testSimplePathTimingContract():Void {
    final path = JointPathSamples([0.0, 0.4, 1.0],
      [[0.0], [0.4], [1.0]],
      [[1.0], [1.0], [1.0]],
      [[0.0], [0.0], [0.0]]);
    final limits = PathTimingLimits([0.4], [0.8], [0.3, 0.25]);
    final backend:PathTimingBackend = SimplePathTiming(0.01);
    final timed = backend.time(path, limits);
    near(timed.trajectory.evaluate(0.0).positions[0],
      0.0,
      "simple path timing starts at the authored joint position",
      1e-12);
    near(timed.trajectory.evaluate(timed.trajectory.durationSeconds()).positions[0],
      1.0,
      "simple path timing reaches the authored joint endpoint",
      1e-12);
    check(!timed.hasDirectInverse(), "simple path timing has no closed-form inverse, so callers search");
    near(timed.distanceToTime(0.0), 0.0, "distance-to-time map hits the path start exactly", 1e-12);
    near(timed.distanceToTime(1.0),
      timed.trajectory.durationSeconds(),
      "distance-to-time map hits the path end exactly",
      1e-9);
    var previousTime = -1.0;
    for (sample in 0...21) {
      final time = timed.distanceToTime(sample / 20.0);
      check(time >= previousTime, "distance-to-time map is monotonic");
      previousTime = time;
    }
    var previousVelocity:Null<Float> = null;
    var previousDuration = 0.0;
    for (segment in timed.trajectory.segments()) {
      final velocity = segment.coefficients[0][1];
      check(Math.abs(velocity) <= 0.3000001, "simple path timing respects the tightest span speed cap");
      final duration = Int64.toFloat(segment.durationNs) * 1e-9;
      if (previousVelocity != null) {
        final averageDuration = 0.5 * (previousDuration + duration);
        check(Math.abs(velocity - previousVelocity) <= 0.8 * averageDuration + 0.001,
          "simple path timing respects joint-derived acceleration between chords");
      }
      previousVelocity = velocity;
      previousDuration = duration;
    }
    check(timed.bindingConstraints.length > 0, "simple path timing reports a binding constraint");
    timed.trajectory.dispose();

    throws(() -> JointPathSamples([0.0, 0.0], [[0.0], [1.0]], [[1.0], [1.0]], [[0.0], [0.0]]),
      "joint path samples require strictly increasing path positions");
    throws(() -> PathTimingLimits([0.0], [1.0]), "path timing requires positive joint velocity limits");
  }

  /**
    Queries along a long path cost what a short one does: distance to a path through its grid, the primitive at a
    distance by bisection, and a smooth path longer than a section is cut (and rests) at a primitive boundary.
   **/
  public function testLongPathQueries():Void {
    var seed = 20241009;
    function random():Float {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return seed / 2147483648.0;
    }
    final primitives:Array<materia.motion.path.PathPrimitive> = [];
    var previous = PathPoint(0.0, 0.0, 0.0);
    for (_ in 0...300) {
      final next = PathPoint(random() * 0.05, random() * 0.05, random() * 0.002);
      primitives.push(LineSegment(previous, next));
      previous = next;
    }
    final arc = ArcSegment(PathPoint(0.06, 0.025, 0.001), 0.01, 0.0, Math.PI);
    primitives.push(arc);
    final path = GeometricPath(primitives);
    function brute(point:PathPoint):Float {
      var best = Math.POSITIVE_INFINITY;
      for (primitive in primitives) {
        if ((primitive is LineSegment)) {
          final line = cast(primitive, LineSegment);
          final dx = line.end.x - line.start.x;
          final dy = line.end.y - line.start.y;
          final dz = line.end.z - line.start.z;
          final length2 = dx * dx + dy * dy + dz * dz;
          final t = length2 <= 0.0 ? 0.0 : Math.max(0.0,
            Math.min(1.0,
            ((point.x - line.start.x) * dx + (point.y - line.start.y) * dy + (point.z - line.start.z) * dz) / length2));
          best = Math.min(best,
            point.distanceTo(PathPoint(line.start.x + t * dx, line.start.y + t * dy, line.start.z + t * dz)));
        } else {
          for (step in 0...4001) {
            best = Math.min(best,
              point.distanceTo(primitive.pointAt(primitive.length() * step / 4000)));
          }
        }
      }
      return best;
    }
    var worst = 0.0;
    for (_ in 0...300) {
      final point = PathPoint(random() * 0.09 - 0.01, random() * 0.07 - 0.01, random() * 0.006 - 0.002);
      worst = Math.max(worst, Math.abs(path.distanceTo(point) - brute(point)));
    }
    final far = PathPoint(1.0, 1.0, 1.0);
    worst = Math.max(worst, Math.abs(path.distanceTo(far) - brute(far)));
    check(worst < 2e-6, 'the grid finds the nearest point of a long path like a scan of every primitive does: $worst');

    // A machine's full-travel rapid on all three axes (the bench mill leaving its load pose) and a large arc: the grid
    // files them by the cells along them, not by the millions of cells of their bounding boxes.
    final rapid = LineSegment(PathPoint(0.0, 0.0, -0.25), PathPoint(0.25, 0.15, 0.0));
    final wide = ArcSegment(PathPoint(0.125, 0.075, -0.1), 0.2, 0.0, 1.5 * Math.PI);
    final long:Array<materia.motion.path.PathPrimitive> = [rapid, wide];
    final longPath = GeometricPath(long);
    var longWorst = 0.0;
    for (_ in 0...200) {
      final point = PathPoint(random() * 0.6 - 0.2, random() * 0.6 - 0.2, random() * 0.3 - 0.3);
      final dx = rapid.end.x - rapid.start.x;
      final dy = rapid.end.y - rapid.start.y;
      final dz = rapid.end.z - rapid.start.z;
      final t = Math.max(0.0,
        Math.min(1.0,
        ((point.x - rapid.start.x)
        * dx + (point.y - rapid.start.y) * dy + (point.z - rapid.start.z) * dz) / (dx * dx + dy * dy + dz * dz)));
      var scan = point.distanceTo(PathPoint(rapid.start.x + t * dx,
        rapid.start.y + t * dy, rapid.start.z + t * dz));
      // Samples 9.4 um apart along the arc: the scan is at most 4.7 um long of the exact distance.
      for (step in 0...100001) scan = Math.min(scan, point.distanceTo(wide.pointAt(wide.length() * step / 100000)));
      longWorst = Math.max(longWorst, Math.abs(longPath.distanceTo(point) - scan));
    }
    check(longWorst < 5e-6,
      'a full-travel three-axis rapid and a 200 mm arc are indexed and measured like a scan: $longWorst');

    final feed = 0.05;
    function waypoint(x:Float):PoseWaypoint return PoseWaypoint(Transform3(x, 0.0, 0.0), 1e-6, 1e-3);
    final lines:Array<materia.motion.path.PosePrimitive> = [for (i in 0...8010) PoseLine(waypoint(i * 0.001),
      waypoint((i + 1) * 0.001),
      OrientationPolicy.Fixed,
      0.1,
      feed)];
    final pose = PosePath("work", lines);
    check(pose.indexAt(0.0) == 0 && pose.indexAt(0.001) == 0 && pose.indexAfter(0.001) == 1
      && pose.indexAt(0.0015) == 1,
      "a distance on a boundary belongs to the primitive that ends there, or the one that starts there");
    check(pose.indexAt(pose.length()) == lines.length - 1 && pose.indexAfter(pose.length()) == lines.length - 1,
      "the end of the path is in its last primitive");
    near(pose.startOf(2500), 2.5, "primitives start where the ones before them end", 1e-9);
    near(pose.waypointAt(2.5004).pose.x, 2.5004, "a pose along a long path", 1e-9);
    final sections = ProgramCompiler.timingSections(pose);
    check(sections.length == 1 && sections[0].path.primitives.length == lines.length && sections[0].offset == 0.0,
      'a straight path of ${lines.length} primitives is one section: a path rests where it turns, not where it is long');
    final turning:Array<materia.motion.path.PosePrimitive> = lines.slice(0, 5000);
    turning.push(PoseLine(waypoint(5.0),
      PoseWaypoint(Transform3(5.0, 0.001, 0.0), 1e-6, 1e-3),
      OrientationPolicy.Fixed,
      0.1,
      feed));
    final corner = ProgramCompiler.timingSections(PosePath("work", turning));
    check(corner.length == 2 && corner[0].path.primitives.length == 5000, "a turn still ends a section");
    near(corner[1].offset, 5.0, "each section knows where it starts", 1e-9);
    final resting = PosePath("work", lines.slice(0, 3)).withRestBoundaries([1, 2]);
    check(ProgramCompiler.timingSections(resting).length == 3,
      "required rest boundaries split a tangent-continuous path");
    final restingSlice = resting.sub(1, 3);
    check(restingSlice.requiresRestBefore(1) && ProgramCompiler.timingSections(restingSlice).length == 2,
      "path slices retain required interior rest boundaries");
  }

  /**
    A distance-driven joint (an extruder): continuous rate with ramps, the nominal feed conserved exactly over every
    run, joint position the integral of the rate, slices that start and end at rest.
   **/
  public function testDistanceDrive():Void {
    final drive = materia.motion.path.DistanceDrive(7,
      [
        DriveInterval(start: 0.01, end: 0.05, rate: 2.0),
        DriveInterval(start: 0.05, end: 0.08, rate: 3.0),
        DriveInterval(start: 0.09, end: 0.095, rate: 1.0)
      ],
      0.1,
      0.002);
    near(drive.total(),
      2.0 * 0.04 + 3.0 * 0.03 + 1.0 * 0.005,
      "the position change is the nominal feed, whatever the ramps",
      1e-12);
    near(drive.offsetAt(0.1), drive.total(), "the offset at the end is the total", 1e-12);
    near(drive.offsetAt(0.01), 0.0, "nothing is fed before the first run", 1e-15);
    near(drive.rateAt(0.0), 0.0, "the plan starts at rest", 1e-15);
    near(drive.rateAt(0.1), 0.0, "and ends at rest", 1e-15);
    near(drive.rateAt(0.01), 0.0, "a run begins at rest", 1e-15);
    near(drive.rateAt(0.01 + 0.002), 3.0, "its start-up overshoots by half the rate over one ramp", 1e-12);
    near(drive.rateAt(0.01 + 0.004), 2.0, "and settles to the rate over two", 1e-12);
    // The rate is continuous: no step anywhere, so the joint's velocity needs no jump.
    var previous = drive.rateAt(0.0);
    var worstStep = 0.0;
    var integral = 0.0;
    final spacing = 1e-6;
    for (i in 1...100001) {
      final at = i * spacing;
      final rate = drive.rateAt(at);
      worstStep = Math.max(worstStep, Math.abs(rate - previous));
      integral += 0.5 * (rate + previous) * spacing;
      previous = rate;
    }
    check(worstStep < 3.0 * spacing / 0.001 * 1.01, 'the rate changes smoothly: $worstStep');
    near(integral, drive.total(), "the rate integrates to the position change", 1e-6);
    // A joint's second derivative is the rate's slope, with the corners' two sides apart.
    check(Math.abs(drive.curvatureAt(0.01 + 0.002, true) - drive.curvatureAt(0.01 + 0.002, false)) > 100.0,
      "the rate's slope jumps at a ramp's corner, and the two sides say so");
    final stations = drive.stations();
    check(stations.length > 10 && stations[0] == 0.0 && stations[stations.length - 1] == 0.1,
      "the path is sampled at the ramp corners");
    final sliced = drive.slice(0.0, 0.03);
    if (sliced == null) throw "expected non-empty distance-drive slice";
    near(sliced.total(), 0.04, "a slice keeps its share of the drive", 1e-12);
    // A cut path: each piece starts and ends at rest and keeps its own share of the feed.
    final left = drive.slice(0.0, 0.03);
    final right = drive.slice(0.03, 0.1);
    if (left == null || right == null) throw "a cut of the drive lost a piece";
    near(left.total() + right.total(), drive.total(), "the pieces of a cut path feed what the whole did", 1e-12);
    near(left.rateAt(left.pathLength), 0.0, "the first piece ends at rest", 1e-15);
    near(right.rateAt(0.0), 0.0, "the second begins at rest", 1e-15);
    check(drive.slice(0.095, 0.1) == null, "a stretch that feeds nothing has no drive");
    // A run too short for its ramps gets shorter ramps and feeds the same.
    final short = materia.motion.path.DistanceDrive(0, [DriveInterval(start: 0.0, end: 0.001, rate: 5.0)], 0.001,
      0.002);
    near(short.total(), 0.005, "a short run feeds its nominal amount", 1e-12);
  }

  public function testGeometricPathPrimitives():Void {
    final path = GeometricPath.lines([
      PathPoint(0.0, 0.0, 0.0),
      PathPoint(0.1, 0.0, 0.0),
      PathPoint(0.1, 0.1, 0.0)
    ]);
    near(path.totalLength, 0.2, "line path accumulates primitive lengths");
    near(path.pointAt(0.05).x, 0.05, "line path samples its first primitive");
    near(path.pointAt(0.15).y, 0.05, "line path samples its second primitive");

    final arc = ArcSegment(PathPoint(0.1, 0.1, 0.0), 0.1, -Math.PI * 0.5, Math.PI * 0.5);
    near(arc.start.x, 0.1, "arc starts at its authored angle");
    near(arc.start.y, 0.0, "arc starts on its authored circle");
    near(arc.end.x, 0.2, "arc ends at its swept angle");
    near(arc.end.y, 0.1, "arc ends on its authored circle");
    near(arc.tangentAt(0.0)[0], 1.0, "arc tangent follows increasing distance");
    near(arc.tangentAt(arc.length())[1], 1.0, "arc tangent rotates with the circle");
  }

  public function testNativeTrajectoryRoundTrip():Void {
    final native = Trajectory.fromPositionSamples([0.0, 1.0, 2.0], [[0.0], [2.0], [5.0]]);
    near(native.durationSeconds(), 2.0, "native trajectory duration");
    check(native.jointCount() == 1, "native trajectory joint count");
    for (tick in 0...2001) {
      final time = tick * 0.001;
      final expected = time <= 1.0 ? 2.0 * time : 2.0 + 3.0 * (time - 1.0);
      near(native.evaluate(time).positions[0], expected, "native degree-1 positions match authored chords", 1e-12);
    }
    near(native.evaluate(0.5).velocities[0], 2.0, "native velocity is the chord slope, not authored sample velocity");
    near(native.evaluate(1.0).velocities[0], 3.0, "native velocity is right-continuous at a knot");
    near(native.evaluate(0.5).accelerations[0], 0.0, "native degree-1 acceleration is zero");
    final estimate = native.estimatePathDerivatives(0.5, 1.0);
    near(estimate.velocities[0], 2.0, "degree-1 stop estimate uses chord velocity");
    near(estimate.accelerations[0], 1.0, "degree-1 stop estimate sees a later chord velocity");
    native.dispose();

    final deduplicated = Trajectory.fromPositionSamples([0.0, 0.0, 1.0], [[0.0], [0.0], [1.0]]);
    check(deduplicated.segments().length == 1, "identical coincident samples do not create zero-duration segments");
    deduplicated.dispose();
    throws(() -> {
      Trajectory.fromPositionSamples([0.0, 0.0, 1.0], [[0.0], [0.1], [1.0]]);
    }, "conflicting positions at one timestamp remain invalid");

    final longTrajectory = Trajectory.fromPositionSamples([0.0, 3.0], [[0.0], [3.0]]);
    check(Int64.compare(Trajectory.nanoseconds(2.21), Int64.parseString("2210000000")) == 0,
      'times past the signed 32-bit nanosecond boundary retain their value: '
      + '${Int64.toStr(Trajectory.nanoseconds(2.21))}');
    near(longTrajectory.evaluate(2.5).positions[0], 2.5, "long native trajectory evaluates beyond 2.147 seconds");
    final longLimits = ValidationLimits(1, Int64.ofInt(12), Int64.ofInt(3));
    longLimits.position(0, 0.0, 3.0);
    longLimits.velocity(0, 1.1);
    final longPlan = ExecutionPlan.create(longTrajectory,
      longLimits,
      Int64.ofInt(45),
      {positions: [0.0], velocities: [0.0], accelerations: [0.0]},
      {position: [0.01], velocity: [0.01], acceleration: [0.01]});
    near(longPlan.evaluate(2.5).positions[0], 2.5, "long execution plan evaluates beyond 2.147 seconds");
    longPlan.dispose();
    longTrajectory.dispose();
  }

  public function testClockStepCoordinateAdmission():Void {
    final x = materia.trajectory.validation.ClockStepCoordinate("x",
      "m",
      1e-5,
      2e-7,
      "synthetic Cartesian modal allocation");
    final motor = materia.trajectory.validation.ClockStepCoordinate("shaft",
      "rad",
      2e-3,
      1e-4,
      "synthetic shaft modal allocation; mapped in radians");
    final rows:Array<Null<materia.trajectory.validation.ClockStepCoordinate>> = [x, motor, null];
    final policy = materia.trajectory.validation.ClockStepAdmission(Int64.ofInt(4), Int64.ofInt(1), rows);
    rows[0] = null;
    check(policy.coordinate(0) == x && policy.coordinate(1) == motor && policy.coordinate(2) == null,
      "clock claims snapshot independent metre/radian rows and preserve unallocated rows");
    final exported = policy.coordinates();
    check(exported.length == 3 && exported[0] == x && exported[1] == motor && exported[2] == null,
      "the exported clock claims are the snapshot's own rows");
    check(policy.source.contains("m/s2") && policy.source.contains("rad/s2"),
      "clock provenance retains coordinate units");
    final limits = ValidationLimits(3, Int64.ofInt(12), Int64.ofInt(3));
    limits.continuity(2, 1e-8);
    for (joint in 0...3) {
      limits.velocity(joint, 1);
      limits.acceleration(joint, 3);
      limits.jerk(joint, 79);
    }
    limits.admitClockSteps(policy);
    check(limits.nativeValue().get_acceleration_step_allocation(0) == 1e-5
      && limits.nativeValue().get_acceleration_step_allocation(1) == 2e-3
      && limits.nativeValue().get_acceleration_step_allocation(2) == 0,
      "native physical clock allocations retain independent rows");
    check(limits.nativeValue().get_max_continuity_jump(2) == 1e-8,
      "physical clock claims do not overwrite the numerical C2 claim");
    final copied = limits.withStartTolerance([0, 0, 0]).clockAdmission();
    check(copied != null && copied.coordinate(1) == motor && copied.coordinate(2) == null,
      "limit copies retain sourced coordinate claims");
    check(limits.withoutJerk().clockAdmission() == null, "unclaimed-jerk copy does not retain a short-cell exception");
    final unchecked = limits.withoutJerk().withStartTolerance([0.0, 0.0, 0.0]);
    check((unchecked.nativeValue().get_derivative_claimed(0) & 12)
      == TrajectoryCoreConstants.MK_DERIVATIVE_JERK_SUMMARY_ONLY,
      "unchecked path keeps only a cheap jerk summary after copying");
    unchecked.jerk(0, 1.0);
    check((unchecked.nativeValue().get_derivative_claimed(0) & 12) == 4,
      "a new jerk claim clears the unchecked summary scope");
    PathTimingLimits([1, 1, 1],
      [3, 3, 3],
      null,
      {
        maxJerk: [79, 79, 79],
        jerkProvenance: ["test", "test", "test"],
        clockAdmission: policy
      });
    function refuses(action:() -> Void, label:String):Void {
      var rejected = false;
      try action() catch (_:Exception) rejected = true;
      check(rejected, label);
    }
    refuses(() -> {
      materia.trajectory.validation.ClockStepCoordinate("x", "m", 1e-5, 1e-4, "test");
    }, "executed coefficient quantum cannot exceed the physical allocation");
    refuses(() -> {
      materia.trajectory.validation.ClockStepCoordinate("x", "", 1e-5, 0, "test");
    }, "coordinate units are explicit");
    refuses(() -> {
      materia.trajectory.validation.ClockStepCoordinate("x", "m", 1e-5, 0, "");
    }, "coordinate allocation provenance is required");
    refuses(() -> {
      materia.trajectory.validation.ClockStepAdmission(Int64.ofInt(4), Int64.ofInt(1), [null, null]);
    }, "clock policy cannot claim no coordinates");
    refuses(() -> {
      materia.trajectory.validation.ClockStepAdmission(Int64.ofInt(4), Int64.ofInt(1), [x, x]);
    }, "clock coordinate identities must be unique");
    refuses(() -> {
      materia.trajectory.validation.ClockStepAdmission(Int64.ofInt(5), Int64.ofInt(1), [x]);
    }, "short clock groups still fit at most four executor ticks");
    refuses(() -> {
      PathTimingLimits([1], [3], null, {clockAdmission: policy});
    }, "path timing cannot borrow a differently indexed clock allocation");
    refuses(() -> {
      ValidationLimits(1, Int64.ofInt(1), Int64.ofInt(1)).admitClockSteps(policy);
    }, "trajectory validation cannot borrow a differently indexed clock allocation");
    policy.validateCoordinates(["x", "shaft", "unallocated"]);
    refuses(() -> {
      policy.validateCoordinates(["shaft", "x", "unallocated"]);
    }, "machine binding cannot swap coordinate claims");
    refuses(() -> {
      policy.validateCoordinates(null);
    }, "named clock allocations require the consuming joint identities");
    final model = RobotModel("clock-admission-identity");
    final base = model.addLink(Link("base"));
    final tip = model.addLink(Link("tip"));
    final axis = model.addJoint(Joint("x", JointType.Prismatic, base, tip));
    axis.limits.lower = -1;
    axis.limits.upper = 1;
    axis.limits.velocity = 1;
    axis.limits.maxAcceleration = 3;
    axis.limits.setJerk(79, "synthetic clock-admission unit test; not a drive rating");
    final runtime = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    runtime.clockAdmission = materia.trajectory.validation.ClockStepAdmission(Int64.ofInt(4), Int64.ofInt(1), [x]);
    final nativeBlueprint = @:privateAccess runtime.nativeValue();
    final machinePolicy = nativeBlueprint.get_clock_step_admission();
    check(machinePolicy.get_acceleration_step(0) == x.accelerationStep
      && machinePolicy.get_coefficient_acceleration_resolution(0) == x.coefficientAccelerationResolution,
      "compiled machine carries the same physical allocation and representation floor");
    check(RobotKitRuntime.rk_robot_runtime_blueprint_validate(nativeBlueprint) == RobotKitRuntimeConstants.RK_OK,
      "compiled machine admission reaches native model validation");
    runtime.clockAdmission = materia.trajectory.validation.ClockStepAdmission(Int64.ofInt(4),
      Int64.ofInt(1),
      [materia.trajectory.validation.ClockStepCoordinate("x", "rad", 1e-5, 2e-7, "wrong unit fixture")]);
    refuses(() -> {
      @:privateAccess runtime.nativeValue();
    }, "machine rejects shaft units on a prismatic row");
    limits.nativeValue().set_acceleration_step_allocation(0, 0.1);
    refuses(() -> {
      limits.clockAdmission();
    }, "raw native changes cannot silently enlarge sourced clock claims");
  }

  public function testNativeValidationAndPlan():Void {
    final trajectory = Trajectory.fromPositionSamples([0.0, 1.0], [[0.0], [1.0]]);
    final limits = ValidationLimits(1, Int64.ofInt(12), Int64.ofInt(3));
    limits.position(0, 0.0, 1.0);
    limits.velocity(0, 0.8);
    var report = trajectory.validate(limits);
    check(report.hasFailure(), "chord speed above claimed limit fails validation");
    final initialGuarantees = report.guarantees();
    check(initialGuarantees.jointPosition == Proven && initialGuarantees.jointVelocity == Failed
      && initialGuarantees.jerk == Unchecked && initialGuarantees.taskSpace == Unchecked,
      "guarantee summary separates exact, failed, and unchecked checks");
    near(report.checks[TrajectoryCoreConstants.MK_CHECK_VELOCITY].value, 1.0, "validation records chord speed");
    near(report.checks[TrajectoryCoreConstants.MK_CHECK_VELOCITY].margin,
      -0.2,
      "validation reports signed limit margin");
    near(report.checks[TrajectoryCoreConstants.MK_CHECK_VELOCITY].tolerance,
      0.8e-9,
      "validation reports comparison tolerance",
      1e-12);
    check(report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status == TrajectoryCoreConstants.MK_CHECK_UNCHECKED,
      "unclaimed jerk is unchecked");
    check(report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_UNCHECKED,
      "task-space slot is reserved");
    check(Int64.compare(report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].resolutionNs, Int64.ofInt(0)) == 0,
      "unset task-space check has no sampling resolution");
    report.setTaskSpace(TrajectoryCoreConstants.MK_CHECK_FAILED, 0.006, 0.75, 0.005, Int64.ofInt(1000000));
    final taskSpace = report.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE];
    check(taskSpace.status == TrajectoryCoreConstants.MK_CHECK_FAILED, "Haxe wrapper records task-space status");
    check(taskSpace.method == TrajectoryCoreConstants.MK_CHECK_METHOD_SAMPLED,
      "task-space report identifies sampled validation");
    near(taskSpace.value, 0.006, "Haxe wrapper records worst task-space deviation");
    near(taskSpace.timeSeconds, 0.75, "Haxe wrapper records worst task-space time");
    near(taskSpace.limit, 0.005, "Haxe wrapper records task-space tolerance");
    check(Int64.compare(taskSpace.resolutionNs, Int64.ofInt(1000000)) == 0,
      "Haxe wrapper records task-space sampling resolution");
    check(report.guarantees().taskSpace == Failed, "failed sampled task-space check remains a failure in the summary");
    check(Int64.compare(report.executorTimeResolutionNs, Int64.ofInt(1)) == 0, "host validation defaults to 1 ns");
    limits.timeResolutionNs(Int64.ofInt(2));
    report = trajectory.validate(limits);
    check(Int64.compare(report.executorTimeResolutionNs, Int64.ofInt(2)) == 0,
      "validation reports requested executor resolution");
    check(report.unresolvedAssumptions.length > 0 && report.unresolvedAssumptions[0] != "",
      "unresolved assumptions are available to Haxe callers");
    try {
      ExecutionPlan.create(trajectory,
        limits,
        Int64.ofInt(44),
        {positions: [0.0], velocities: [0.0], accelerations: [0.0]},
        {position: [0.01], velocity: [0.01], acceleration: [0.01]});
      throw "expected plan limit rejection";
    } catch (error:PlanLimitError) {
      check(error.report.hasFailure(), "plan rejection carries validation report");
    }
    limits.velocity(0, 1.1);
    final timed = TimedEvent(Int64.ofInt(500000000),
      "sprayer.flow",
      EventValue.Analog(1.25),
      HoldPolicy.RestoreOnResume);
    final plan = ExecutionPlan.create(trajectory,
      limits,
      Int64.ofInt(44),
      {positions: [0.0], velocities: [0.0], accelerations: [0.0]},
      {position: [0.01], velocity: [0.01], acceleration: [0.01]},
      [timed]);
    check(!plan.report.hasFailure(), "valid plan has no failed check");
    check(plan.events.length == 1 && plan.events[0].channel == "sprayer.flow",
      "native execution plan retains timed events");
    near(plan.evaluate(0.5).positions[0], 0.5, "plan owns evaluable trajectory");
    final reusedPositions = [for (_ in 0...plan.jointCount + 3) 999.0];
    plan.evaluatePositionsInto(0.0, reusedPositions);
    check(reusedPositions.length == plan.jointCount, "caller-owned position output removes stale tail entries");
    for (time in [0.0, plan.durationSeconds * 0.5, plan.durationSeconds]) {
      plan.evaluatePositionsInto(time, reusedPositions);
      final complete = plan.evaluate(time);
      for (joint in 0...reusedPositions.length) {
        near(reusedPositions[joint],
          complete.positions[joint],
          "reused position output agrees with complete native evaluation");
      }
    }
    reusedPositions[0] = 999;
    check(plan.evaluatePositions(0.0)[0] != 999, "caller-owned output does not alias the native evaluation buffer");
    trajectory.dispose();
    near(plan.evaluate(0.75).positions[0], 0.75, "plan deep copies trajectory");
    final retained = plan.retain();
    check(retained.planId == plan.planId && retained.trajectoryRevision == plan.trajectoryRevision,
      "retained execution plan preserves certification identity");
    plan.dispose();
    near(retained.evaluate(0.75).positions[0], 0.75, "retained plan survives retirement of its original owner");
    check(retained.events.length == 1 && retained.events[0].channel == "sprayer.flow",
      "retained plan preserves process events");
    retained.dispose();
  }

  public function testPlannerIsDeterministicAndBounded():Void {
    final limits = MotionLimits(1.0, 2.0, 10.0);
    function generate():Trajectory return Trajectory.generateStateToState({
      position: [0.0, 0.0],
      velocity: [0.0, 0.0],
      acceleration: [0.0, 0.0]
    },
      [1.0, -0.25],
      {
        velocity: [limits.maxVelocity, limits.maxVelocity],
        acceleration: [limits.maxAcceleration, limits.maxAcceleration],
        jerk: [limits.maxJerk, limits.maxJerk]
      });
    final first = generate();
    final second = generate();
    check(first.durationSeconds() > 0.0, "planner produces a timed trajectory");
    near(first.durationSeconds(), second.durationSeconds(), "planner duration is deterministic");
    for (i in 0...101) {
      final time = first.durationSeconds() * i / 100.0;
      final a = first.evaluate(time);
      final b = second.evaluate(time);
      for (joint in 0...2) {
        near(a.positions[joint], b.positions[joint], "planner position is deterministic");
        check(Math.abs(a.velocities[joint]) <= limits.maxVelocity + 1e-6, "planner respects velocity limit");
        check(Math.abs(a.accelerations[joint]) <= limits.maxAcceleration + 1e-6, "planner respects acceleration limit");
      }
    }
    near(first.evaluate(0.0).positions[0], 0.0, "trajectory starts at the requested position");
    near(first.evaluate(first.durationSeconds()).positions[0], 1.0, "trajectory ends at the requested position");
    first.dispose();
    second.dispose();
  }

  /**
    A path lowered to hundreds of short segments a second is merged into longer ones where a quintic follows them: a
    ramp of constant-acceleration pieces becomes a few segments that keep every position, speed and acceleration of
    the original; a zigzag that no quintic follows is left as it was; chords are never merged.
   **/
  public function testMergedSegmentsFollowTheOriginals():Void {
    final pieces = 400;
    final dt = 0.0001;
    final segments = [];
    var position = 0.0;
    var speed = 0.0;
    for (i in 0...pieces) {
      final acceleration = i < pieces / 2 ? 10.0 : -10.0;
      segments.push({
        timeFromStartNs: Int64.ofInt(i * 100000),
        durationNs: Int64.ofInt(100000),
        coefficients: [[position, speed, 0.5 * acceleration], [2.0 * position, 2.0 * speed, acceleration]]
      });
      position += speed * dt + 0.5 * acceleration * dt * dt;
      speed += acceleration * dt;
    }
    final ramp = Trajectory.fromSegments(segments);
    final merged = ramp.mergeSegments({position: [1e-6, 2e-6], velocity: [0.01, 0.02], acceleration: [1.0, 2.0]},
      {velocity: [100.0, 200.0], acceleration: [1000.0, 2000.0], positionLower: [-1e9, -1e9],
      positionUpper: [1e9, 1e9]},
      0.01);
    check(merged.segments().length <= 8,
      'the ramp merges to a few segments, got ${merged.segments().length} of $pieces');
    check(merged.durationSeconds() == ramp.durationSeconds(), "and keeps its duration");
    var worst = 0.0;
    var worstSpeed = 0.0;
    var worstAcceleration = 0.0;
    for (step in 0...2000) {
      final t = ramp.durationSeconds() * (step + 0.5) / 2000;
      final a = ramp.evaluate(t);
      final b = merged.evaluate(t);
      for (joint in 0...2) {
        worst = Math.max(worst, Math.abs(a.positions[joint] - b.positions[joint]));
        worstSpeed = Math.max(worstSpeed, Math.abs(a.velocities[joint] - b.velocities[joint]));
        worstAcceleration = Math.max(worstAcceleration, Math.abs(a.accelerations[joint] - b.accelerations[joint]));
      }
    }
    check(worst <= 2e-6 && worstSpeed <= 0.02 && worstAcceleration <= 2.0,
      'the merged ramp follows the original: $worst m, $worstSpeed m/s, $worstAcceleration m/s^2');
    // A limit the original keeps to is kept: the ramp accelerates at exactly its acceleration limits (10 and 20), and no
    // merged quintic may overshoot them where it turns from speeding up to slowing down.
    final limited = ramp.mergeSegments({position: [1e-6, 2e-6], velocity: [0.01, 0.02], acceleration: [1.0, 2.0]},
      {velocity: [100.0, 200.0], acceleration: [10.0, 20.0], positionLower: [-1e9, -1e9], positionUpper: [1e9, 1e9]},
      0.01);
    final peak = [0.0, 0.0];
    for (step in 0...4000) {
      final state = limited.evaluate(limited.durationSeconds() * (step + 0.5) / 4000);
      for (joint in 0...2) peak[joint] = Math.max(peak[joint], Math.abs(state.accelerations[joint]));
    }
    check(peak[0] <= 10.0 * (1 + 1e-9) && peak[1] <= 20.0 * (1 + 1e-9) && limited.segments().length < pieces,
      'a merge keeps to the limits the pieces keep to: peaks ${peak[0]} and ${peak[1]} in ${limited.segments().length} segments');
    // A zigzag of 0.1 ms pieces turns more often than a quintic can follow.
    final zigzag = [for (i in 0...100) {
      timeFromStartNs: Int64.ofInt(i * 100000), durationNs: Int64.ofInt(100000), coefficients: [
        [i % 2 == 0 ? 0.0 : 0.0005, i % 2 == 0 ? 5.0 : -5.0, 0.0],
        [0.0, 0.0, 0.0]
      ]
    }];
    final saw = Trajectory.fromSegments(zigzag);
    final kept = saw.mergeSegments({position: [1e-6, 1e-6], velocity: [0.01, 0.01], acceleration: [1.0, 1.0]},
      {velocity: [100.0, 100.0], acceleration: [1000.0, 1000.0], positionLower: [-1e9, -1e9],
      positionUpper: [1e9, 1e9]},
      0.01);
    check(kept.segments().length > 40, 'a zigzag stays mostly as it was, ${kept.segments().length} of 100 segments');
    ramp.dispose();
    merged.dispose();
    limited.dispose();
    saw.dispose();
    kept.dispose();
  }

  /**
    Input shaping: the shaped motion is the weighted sum of the original delayed by each impulse, held at rest beyond its
    ends, so it ends the longest delay later at the same place, never goes faster or harder than the original, and a joint
    given only a delay is the original that much later. The shapers' impulses add up to one and cancel their own mode.
   **/
  public function testShapingUsesOnlyMovingAxes():Void {
    final geometry = JointPathSamples([0.0, 1.0],
      [[0.0, 4.0, 0.0], [0.1, 4.0, 0.01]],
      [[0.1, 0.0, 0.01], [0.1, 0.0, 0.01]],
      [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]);
    final constant = geometry.constantJoints();
    check(!constant[0] && constant[1] && !constant[2], "only the unchanged Hermite row is constant");
    final loop = JointPathSamples([0.0, 1.0], [[1e6], [1e6]], [[1e-20], [-1e-20]], [[0.0], [0.0]]);
    check(!loop.constantJoints()[0], "tiny nonzero jets cannot be discarded at a large position offset");
    final unused = JointPathSamples([0.0, 1.0], [[4.0], [4.0]], [[0.0], [0.0]], [[0.0], [7.0]], [[9.0], [0.0]]);
    check(unused.constantJoints()[0], "jets outside the path interval do not change its constant polynomial");
    final x = materia.motion.trajectory.InputShaper(materia.motion.trajectory.InputShaper.InputShaperKind.EI, 50.0,
      0.0);
    final y = materia.motion.trajectory.InputShaper(materia.motion.trajectory.InputShaper.InputShaperKind.EI, 25.0,
      0.0);
    final sources:Array<Null<materia.motion.trajectory.ShaperImpulses>> = [x.impulses, y.impulses, null];
    final global = materia.motion.trajectory.ShaperImpulses.coordinated(sources);
    final active = materia.motion.trajectory.ShaperImpulses.coordinated(sources, constant);
    near(active.meanDelay, x.impulses.meanDelay(), "a stationary slow axis adds no common delay", 1e-15);
    near(active.tail, x.impulses.tail(), "only active shapers contribute a tail", 1e-15);
    near(active.impulses[2].meanDelay(), active.meanDelay, "unshaped moving joints keep their coordination", 1e-15);
    final source = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Int64.ofInt(1000000000),
      coefficients: [[0.0, 0.0, 0.0, 1.0, -1.5, 0.6], [4.0, 0.0, 0.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 0.1, -0.15, 0.06]]
    }]);
    final old = source.shape([for (joint in global.impulses) joint.delays],
      [for (joint in global.impulses) joint.amplitudes]);
    final made = source.shape([for (joint in active.impulses) joint.delays],
      [for (joint in active.impulses) joint.amplitudes]);
    near(made.durationSeconds(), 1.0 + active.tail, "the native filter uses the active support", 2e-9);
    final shift = global.meanDelay - active.meanDelay;
    for (step in 0...103) {
      final time = Math.min(step * 0.01, made.durationSeconds());
      final a = made.evaluate(time);
      final b = old.evaluate(time + shift);
      for (joint in 0...3) {
        near(a.positions[joint],
          b.positions[joint],
          "activity changes only the common timing, not the shaped path",
          1e-11);
        near(a.velocities[joint], b.velocities[joint], "active filter velocity agrees after its common shift", 1e-10);
        near(a.accelerations[joint],
          b.accelerations[joint],
          "active filter acceleration agrees after its common shift",
          1e-9);
      }
    }
    final limits = ValidationLimits(3, Int64.ofInt(1), Int64.ofInt(0));
    for (joint in 0...3) {
      limits.velocity(joint, 1.0);
      limits.acceleration(joint, 3.0);
      limits.jerk(joint, 10.0);
    }
    check(!made.validate(limits).hasFailure(), "active shaping retains the continuous derivative certificate");
    source.dispose();
    old.dispose();
    made.dispose();
  }

  /** Shaping reads its tables while it runs, so they must hold while another thread collects and reuses what it frees. */
  public function testShapingDuringCollections():Void {
    final joints = 16;
    final pieces = 1000;
    final original = Trajectory.fromSegments([for (piece in 0...pieces) {
      timeFromStartNs: Int64.ofInt(piece * 1000000),
      durationNs: Int64.ofInt(1000000),
      coefficients: [for (joint in 0...joints) [piece * 0.001 * (joint + 1), joint + 1.0]]
    }]);
    defer original.dispose();
    // Equal impulses 1 ms apart delay a constant velocity by their mean.
    final impulses = Trajectory.MAX_SHAPER_IMPULSES;
    final delays = [for (_ in 0...joints) [for (i in 0...impulses) i * 0.001]];
    final amplitudes = [for (_ in 0...joints) [for (_ in 0...impulses) 1.0 / impulses]];
    final stop = std.thread.Semaphore();
    final stopped = std.thread.Semaphore();
    std.thread.Thread.spawn("Collections", () -> {
      while (!stop.tryAcquire()) {
        std.memory.Collector.collectFully();
        // Takes the place of whatever the collection freed.
        for (_ in 0...200) _ = [for (_ in 0...joints * impulses) 1e6];
      }
      stopped.release();
    });
    var worst = 0.0;
    var runs = 0;
    final end = std.time.Clock.unixTime() + 3.0;
    while (std.time.Clock.unixTime() < end) {
      final shaped = original.shape(delays, amplitudes);
      for (step in 1...10) {
        final time = 0.1 * step;
        final positions = shaped.evaluatePositions(time);
        for (joint in 0...joints) {
          worst = Math.max(worst,
            Math.abs(positions[joint] - (joint + 1) * (time - 0.0005 * (impulses - 1))));
        }
      }
      shaped.dispose();
      runs++;
    }
    stop.release();
    stopped.acquire();
    check(worst < 1e-9, 'shaping during collections keeps its tables (off by $worst in $runs runs)');
  }

  public function testShapedTrajectoryIsTheWeightedSumOfDelays():Void {
    // A rest-to-rest move of 50 ms accelerating, 100 ms cruising, 50 ms decelerating at 8 m/s^2 (joint 0) and its twin (joint 1).
    final a = 8.0;
    final t1 = 0.05;
    final t2 = 0.1;
    final v = a * t1;
    final d1 = 0.5 * a * t1 * t1;
    final d2 = v * t2;
    final segments = [
      {
        timeFromStartNs: Int64.ofInt(0),
        durationNs: Int64.ofInt(50000000),
        coefficients: [[0.0, 0.0, 0.5 * a], [0.0, 0.0, a]]
      },
      {
        timeFromStartNs: Int64.ofInt(50000000),
        durationNs: Int64.ofInt(100000000),
        coefficients: [[d1, v, 0.0], [2.0 * d1, 2.0 * v, 0.0]]
      },
      {
        timeFromStartNs: Int64.ofInt(150000000),
        durationNs: Int64.ofInt(50000000),
        coefficients: [[d1 + d2, v, -0.5 * a], [2.0 * (d1 + d2), 2.0 * v, -a]]
      }
    ];
    final original = Trajectory.fromSegments(segments);
    final shaper = materia.motion.trajectory.InputShaper(materia.motion.trajectory.InputShaper.InputShaperKind.MZV,
      50.0, 0.1);
    final impulses = shaper.impulses;
    final delayOnly = materia.motion.trajectory.ShaperImpulses.delay(impulses.meanDelay());
    final shaped = original.shape([impulses.delays, delayOnly.delays], [impulses.amplitudes, delayOnly.amplitudes]);
    near(shaped.durationSeconds(),
      original.durationSeconds() + impulses.tail(),
      "shaping ends the shaper's tail later",
      2e-9);
    function held(trajectory:Trajectory,
        joint:Int, time:Float):Float return trajectory.evaluate(Math.min(Math.max(time, 0.0),
      trajectory.durationSeconds())).positions[joint];
    var worst = 0.0;
    var fastest = 0.0;
    var hardest = 0.0;
    var original_fastest = 0.0;
    var original_hardest = 0.0;
    for (step in 0...2000) {
      final t = shaped.durationSeconds() * (step + 0.5) / 2000;
      var sum = 0.0;
      for (i in 0...impulses.delays.length) sum += impulses.amplitudes[i] * held(original, 0, t - impulses.delays[i]);
      final state = shaped.evaluate(t);
      worst = Math.max(worst, Math.abs(state.positions[0] - sum));
      worst = Math.max(worst, Math.abs(state.positions[1] - held(original, 1, t - delayOnly.delays[0])));
      fastest = Math.max(fastest, Math.abs(state.velocities[0]));
      hardest = Math.max(hardest, Math.abs(state.accelerations[0]));
      final before = original.evaluate(Math.min(t, original.durationSeconds()));
      original_fastest = Math.max(original_fastest, Math.abs(before.velocities[0]));
      original_hardest = Math.max(original_hardest, Math.abs(before.accelerations[0]));
    }
    check(worst < 1e-9, 'the shaped joints are the weighted sums of the delayed originals, off by $worst m');
    check(fastest <= original_fastest * (1.0 + 1e-9) && hardest <= original_hardest * (1.0 + 1e-9),
      'shaping raises no velocity or acceleration: $fastest of $original_fastest m/s, $hardest of $original_hardest m/s^2');
    final end = shaped.evaluate(shaped.durationSeconds());
    near(end.positions[0], d1 * 2.0 + d2, "the shaped move ends where the original does", 1e-9);
    near(end.velocities[0], 0.0, "at rest", 1e-9);
    near(shaped.evaluate(0.0).positions[0], 0.0, "and starts there", 1e-12);
    // Rejected: amplitudes that do not add up to one, a negative delay, no impulse, too many impulses.
    function rejects(delays:Array<Float>, amplitudes:Array<Float>):Bool {
      try {
        materia.motion.trajectory.ShaperImpulses(delays, amplitudes);
        return false;
      } catch (_:Exception) return true;
    }
    check(rejects([0.0, 0.01], [0.5, -0.5]) && rejects([-0.01], [1.0]) && rejects([], [])
      && rejects([for (i in 0...9) i * 0.001],
      [for (_ in 0...9) 1.0]),
      "impulses with a non-positive amplitude, a negative delay, none or nine are refused");
    check(rejects([0.01, 0.0], [1.0, 1.0]) && rejects([0.0], [Math.POSITIVE_INFINITY]),
      "unordered delays and infinite amplitudes cannot invalidate the continuous residual bound");
    var refused = false;
    try original.shape([impulses.delays], [impulses.amplitudes]) catch (_:Exception) refused = true;
    check(refused, "shaping needs impulses for every joint");
    // The shapers' impulses add up to one and cancel their mode (ZV exactly, MZV to 3 % at a damping of 0.1, EI to 5 %), and MZV stays low in a band around it.
    for (kind in [
      materia.motion.trajectory.InputShaper.InputShaperKind.ZV,
      materia.motion.trajectory.InputShaper.InputShaperKind.MZV,
      materia.motion.trajectory.InputShaper.InputShaperKind.EI
    ]) {
      final each = materia.motion.trajectory.InputShaper(kind, 50.0, 0.1);
      var total = 0.0;
      for (amplitude in each.impulses.amplitudes) total += amplitude;
      near(total, 1.0, 'the $kind amplitudes add up to one', 1e-12);
      final residual = each.impulses.residual(50.0, 0.1);
      check(residual <= (if (kind == materia.motion.trajectory.InputShaper.InputShaperKind.EI) 0.0501
        else if (kind == materia.motion.trajectory.InputShaper.InputShaperKind.MZV) 0.03 else 1e-9),
        'the $kind shaper leaves $residual of its own mode');
      if (kind == materia.motion.trajectory.InputShaper.InputShaperKind.MZV) {
        check(each.impulses.residual(45.0, 0.1) < 0.1
          && each.impulses.residual(55.0, 0.1) < 0.1,
          "MZV keeps under 10 % for a frequency 10 % off");
      }
    }
    final band =
      materia.motion.trajectory.InputShaper.forFrequencyBand(materia.motion.trajectory.InputShaper.InputShaperKind.EI,
      50.0,
      60.0,
      0.1);
    final bound = band.impulses.residualBound(45.0, 66.0, 0.1);
    check(bound <= 0.2, "a fixed EI shaper covers the physical band and frequency uncertainty");
    for (index in 0...1001) {
      check(band.impulses.residual(45.0 + 21.0 * index / 1000, 0.1) <= bound,
        "continuous residual bound encloses a dense independent scan");
    }
    var bandRefused = false;
    try materia.motion.trajectory.InputShaper.forFrequencyBand(materia.motion.trajectory.InputShaper.InputShaperKind.ZV,
      10.0,
      200.0,
      0.1) catch (_:Exception) bandRefused = true;
    check(bandRefused, "an impulse family that cannot suppress the requested band must be refused");
    original.dispose();
    shaped.dispose();
  }

  public function testToppraExactStopsAndBindings():Void {
    final path = JointPathSamples([0.0, 0.05, 0.1],
      [[0.0], [0.05], [0.1]],
      [[1.0], [1.0], [1.0]],
      [[0.0], [0.0], [0.0]]);
    final timed = ToppraPathTiming(1e-8).time(path, PathTimingLimits([0.2], [1.0]));
    near(timed.trajectory.evaluate(0.0).velocities[0], 0.0, "TOPP-RA exact stop begins at rest", 1e-8);
    near(timed.trajectory.evaluate(timed.trajectory.durationSeconds()).velocities[0],
      0.0,
      "TOPP-RA exact stop ends at rest",
      1e-8);
    check(timed.bindingConstraints.length > 0, "TOPP-RA records a binding joint constraint");
    check(timed.bindingConstraints.any(binding -> binding.jointIndex == 0
      && binding.kind == BindingConstraintKind.JointVelocity),
      "TOPP-RA names the saturated joint and velocity limit");
    timed.releaseDistanceMap();
    timed.trajectory.dispose();
    final sprint = ToppraPathTiming(1e-8).time(path, PathTimingLimits([10.0], [2.0]));
    final analyticTwoLegs = 4.0 * Math.sqrt(0.1 / 2.0);
    final sprintDuration = sprint.trajectory.durationSeconds();
    check(2.0 * sprintDuration <= analyticTwoLegs * 1.01,
      "TOPP-RA straight exact stops stay within 1% of analytic minimum");
    sprint.releaseDistanceMap();
    sprint.trajectory.dispose();
    final capped = ToppraPathTiming(1e-8).time(path, PathTimingLimits([10.0], [2.0], [0.2, 0.2]));
    check(capped.trajectory.durationSeconds() > sprintDuration, "TOPP-RA feed cap lengthens a straight move");
    check(capped.bindingConstraints.any(binding -> binding.kind == BindingConstraintKind.SpeedCap
      && binding.jointIndex == -1),
      "TOPP-RA identifies an authored feed cap");
    capped.releaseDistanceMap();
    capped.trajectory.dispose();
  }

  public function testToppraCircleAcceleration():Void {
    final radius = 0.1;
    final total = 2.0 * Math.PI * radius;
    final distances:Array<Float> = [];
    final positions:Array<Array<Float>> = [];
    final first:Array<Array<Float>> = [];
    final second:Array<Array<Float>> = [];
    for (index in 0...17) {
      final angle = 2.0 * Math.PI * index / 16.0;
      distances.push(total * index / 16.0);
      positions.push([radius * Math.cos(angle), radius * Math.sin(angle)]);
      first.push([-Math.sin(angle), Math.cos(angle)]);
      second.push([-Math.cos(angle) / radius, -Math.sin(angle) / radius]);
    }
    final timed = ToppraPathTiming().time(JointPathSamples(distances, positions, first, second),
      PathTimingLimits([2.0, 2.0], [1.0, 1.0]));
    var peak = 0.0;
    var peakAngle = 0.0;
    for (index in 0...201) {
      final state = timed.trajectory.evaluate(timed.trajectory.durationSeconds() * index / 200.0);
      final speed = Math.sqrt(state.velocities[0] * state.velocities[0] + state.velocities[1] * state.velocities[1]);
      if (speed > peak) {
        peak = speed;
        peakAngle = Math.atan2(state.positions[1], state.positions[0]);
      }
      check(Math.abs(state.accelerations[0]) <= 1.001 && Math.abs(state.accelerations[1]) <= 1.001,
        "TOPP-RA circle respects both joint acceleration budgets");
    }
    final peakBound = Math.sqrt(radius / Math.max(Math.abs(Math.cos(peakAngle)), Math.abs(Math.sin(peakAngle))));
    check(peak <= peakBound * 1.01, 'TOPP-RA circle peak speed $peak respects per-joint bound $peakBound');
    timed.releaseDistanceMap();
    timed.trajectory.dispose();
  }

  public function testMoveLinearUsesPlannerLimits():Void {
    final blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(80, 80,
      80)),
      0.2,
      2.0);
    final simulationHarness = SimulationHarness(0.01);
    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint.runtime);
    final robot = SimulatedRobot("linear-planner-limits",
      runtime,
      blueprint.model.name,
      [for (link in blueprint.model.links) link.name],
      [for (joint in blueprint.model.joints) joint.name]);
    final machine = MotionSystem.fromBlueprint(robot, blueprint);
    homeGantryFixture(blueprint, runtime, simulationHarness, robot, machine);
    final homeY = blueprint.axes[1].homePosition;
    final homeZ = blueprint.axes[2].homePosition;
    final options = MotionOptions(0.2, 2.0);
    // Keep Y/Z at their switch-referenced home inset rather than the hard 0.0 limit,
    // which lies inside the gantry's repeatability + microstep uncertainty margin.
    final gentle = planned(machine.moveLinear(Pose.xyz(0.02, homeY, homeZ),
      Feed.metresPerSecond(0.2),
      MotionOptions(0.2, 0.4)));
    final gentleAcceleration = peakChordAcceleration(gentle, 0);
    check(gentleAcceleration <= 0.4 + 1e-6, "moveLinear obeys the lower authored acceleration");
    runMotion(machine, simulationHarness);
    machine.home();
    runMotion(machine, simulationHarness);
    final xOnly = planned(machine.moveLinear(Pose.xyz(0.02, homeY, homeZ), Feed.metresPerSecond(0.2), options));
    final peakAcceleration = peakChordAcceleration(xOnly, 0);
    // At the motor's 43.7 mm/s cap, the retiming grid need not reach 2 m/s².
    // Raising the authored cap must still raise acceleration, within that cap.
    check(peakAcceleration > 2.0 * gentleAcceleration && peakAcceleration <= 2.0 + 1e-6,
      'moveLinear uses its authored acceleration cap ($gentleAcceleration -> $peakAcceleration)');

    runMotion(machine, simulationHarness);

    final diagonal = planned(machine.moveLinear(Pose.xyz(0.03, 0.03, 0.03), Feed.metresPerSecond(0.2), options));
    for (joint in 0...3) {
      check(peakChordAcceleration(diagonal, joint) <= 2.0 + 1e-6,
        "diagonal moveLinear chords stay within per-axis acceleration caps");
    }
    throws(() -> {
      machine.moveLinear(Pose.xyz(0.080000001, homeY, homeZ), Feed.metresPerSecond(0.2), options);
    }, "path limits reject a 1 nm excursion while accepting homing roundoff");
    simulationHarness.dispose();
  }

  public function testToleranceBlend():Void {
    final tolerance = 0.0005;
    final blueprint = gantryBlueprint();
    function home(id:String):Float {
      for (axis in blueprint.axes) {
        if (axis.id == id) return axis.homePosition;
      }
      throw 'Gantry blueprint has no "$id" axis';
    }
    final origin = PathPoint(home("x"), home("y"), home("z"));
    for (degrees in [10, 45, 90, 135, 150]) {
      final angle = degrees * Math.PI / 180.0;
      final corner = PathPoint(0.1, 0.0);
      final end = PathPoint(0.1 + 0.1 * Math.cos(angle), 0.1 * Math.sin(angle));
      final authored = GeometricPath.lines([PathPoint(), corner, end]);
      final result = CornerBlender.blend(authored, tolerance, Math.PI * 0.9);
      final tangent = CornerBlender.blend(authored, tolerance, Math.PI * 0.9, 0.0, Tangent);
      check(tangent.path.primitives.length == 3
        && tangent.path.primitives[1].kind() == materia.motion.path.PathPrimitiveKind.Arc,
        '$degrees degree acceleration-limited corner keeps the tangent circular fillet');
      for (join in 0...2) {
        final left = tangent.path.primitives[join];
        final right = tangent.path.primitives[join + 1];
        final a = left.tangentAt(left.length());
        final b = right.tangentAt(0.0);
        for (axis in 0...3) near(a[axis], b[axis], "TOPP-RA fillet preserves tangent continuity");
      }

      check(result.path.primitives.length == 3, '$degrees degree corner receives a G2 blend');
      final fillet = result.path.primitives[1];
      check(fillet.kind() == materia.motion.path.PathPrimitiveKind.Blend,
        '$degrees degree corner uses a quintic rather than a curvature-stepping arc');
      for (join in 0...2) {
        final left = result.path.primitives[join];
        final right = result.path.primitives[join + 1];
        check(Math.abs(left.curvatureAt(left.length()) - right.curvatureAt(0.0)) < 1e-6,
          '$degrees degree corner has continuous curvature at join $join');
      }
      final middle = fillet.pointAt(fillet.length() * 0.5);
      final setback = middle.distanceTo(corner);
      check(setback <= tolerance * 1.01, '$degrees degree corner setback stays within tolerance');
      if (degrees <= 45) check(setback >= tolerance * 0.9, '$degrees degree corner uses its available tolerance');
      var worst = 0.0;
      for (sample in 0...1001) {
        final point = fillet.pointAt(fillet.length() * sample / 1000.0);
        worst = Math.max(worst,
          Math.min(segmentDistance(point.x, point.y, 0.0, 0.0, corner.x, corner.y),
          segmentDistance(point.x, point.y, corner.x, corner.y, end.x, end.y)));
      }
      check(worst <= tolerance * 1.01, '$degrees degree fillet stays within the authored corner polyline');
    }
    // The tightest worthwhile arc comes from the machine: (half the speed)^2 over the acceleration it gives.
    near(CornerBlender.minimumRadius(0.1, 12.5),
      0.0025 / 12.5,
      "a corner is worth rounding if the machine keeps half the speed");
    near(CornerBlender.minimumRadius(0.1, 0.0), 0.0, "an unknown acceleration sets no minimum");
    // Lines of 0.1 mm meeting at a right angle can only be rounded by an arc of 45 um, under half of the 121 um that a
    // 50 um tolerance wanted, and tighter than the machine takes at 0.1 m/s (200 um).
    final shortCorner = GeometricPath.lines([PathPoint(), PathPoint(0.0001, 0.0), PathPoint(0.0001, 0.0001)]);
    final untried = CornerBlender.blend(shortCorner, 0.00005, Math.PI * 0.9);
    final judged = CornerBlender.blend(shortCorner, 0.00005, Math.PI * 0.9, CornerBlender.minimumRadius(0.1, 12.5));
    check(untried.path.primitives.length == 3 && untried.diagnostics.length == 0,
      "without a minimum a short corner is rounded");
    check(judged.path.primitives.length == 2 && judged.diagnostics.length == 1,
      "a corner the machine cannot take at a good speed is stopped at: " + judged.diagnostics);
    final mixedCorner = GeometricPath([
      LineSegment(PathPoint(0.0, 0.0), PathPoint(0.05, 0.0)),
      ArcSegment(PathPoint(0.07, 0.0), 0.02, Math.PI, -Math.PI * 0.5)
    ]);
    final mixedGeometry = CornerBlender.blend(mixedCorner, 0.0004, Math.PI * 5.0 / 6.0);
    check(mixedGeometry.path.primitives.length == 3 && mixedGeometry.diagnostics.length == 0,
      "line-to-arc corner receives a tolerance blend");
    for (index in 0...2) {
      final a = mixedGeometry.path.primitives[index];
      final b = mixedGeometry.path.primitives[index + 1];
      check(a.pointAt(a.length()).distanceTo(b.pointAt(0.0)) < 1e-8, "mixed blend joins at the same point");
      final ta = a.tangentAt(a.length());
      final tb = b.tangentAt(0.0);
      check(ta[0] * tb[0] + ta[1] * tb[1] > 0.999999, "mixed blend has a continuous tangent");
    }
    final mixedBlend = mixedGeometry.path.primitives[1];
    for (index in 0...501) {
      final point = mixedBlend.pointAt(mixedBlend.length() * index / 500.0);
      final lineDistance = segmentDistance(point.x, point.y, 0.0, 0.0, 0.05, 0.0);
      final angle = Math.max(Math.PI * 0.5, Math.min(Math.PI, Math.atan2(point.y, point.x - 0.07)));
      final arcDistance = point.distanceTo(PathPoint(0.07 + 0.02 * Math.cos(angle), 0.02 * Math.sin(angle)));
      check(Math.min(lineDistance, arcDistance) <= 0.0004, "mixed blend stays within authored geometry tolerance");
    }
    final arcToLine = GeometricPath([
      mixedCorner.primitives[1],
      LineSegment(PathPoint(0.07, 0.02), PathPoint(0.07, 0.07))
    ]);
    final arcToArc = GeometricPath([
      mixedCorner.primitives[1],
      ArcSegment(PathPoint(0.09, 0.02), 0.02, Math.PI, -Math.PI * 0.5)
    ]);
    check(CornerBlender.blend(arcToLine, 0.0004, Math.PI * 5.0 / 6.0).path.primitives.length == 3,
      "arc-to-line corner receives a blend");
    check(CornerBlender.blend(arcToArc, 0.0004, Math.PI * 5.0 / 6.0).path.primitives.length == 3,
      "arc-to-arc corner receives a blend");
    final tangentArc = ArcSegment(PathPoint(0.05, 0.02), 0.02, -Math.PI * 0.5, Math.PI * 0.5);
    check(!GeometricPath.joinsC2(LineSegment(PathPoint(), PathPoint(0.05, 0.0)), tangentArc),
      "a tangent line-to-arc join still requires a rest boundary without a transition");
    final tangentJoin = CornerBlender.blend(GeometricPath([
      LineSegment(PathPoint(), PathPoint(0.05, 0.0)),
      tangentArc
    ]),
      0.0004,
      Math.PI * 5.0 / 6.0);
    check(tangentJoin.path.primitives.length == 3, "tangent line-to-arc curvature step receives a transition");
    for (join in 0...2) {
      final left = tangentJoin.path.primitives[join];
      final right = tangentJoin.path.primitives[join + 1];
      check(Math.abs(left.curvatureAt(left.length()) - right.curvatureAt(0.0)) < 1e-6,
        "tangent line-to-arc transition has continuous curvature");
      check(GeometricPath.joinsC2(left, right), "a G2 transition retains a moving junction");
    }
    final mixedAtHome = GeometricPath([
      LineSegment(origin, PathPoint(origin.x + 0.05, origin.y, origin.z)),
      ArcSegment(PathPoint(origin.x + 0.07, origin.y, origin.z), 0.02, Math.PI, -Math.PI * 0.5)
    ]);
    final mixedRig = gantryRig(true);
    final mixedTimed = mixedRig.machine.movePath(mixedAtHome,
      PathPlanningOptions.blend(0.0005),
      MotionOptions(0.08, 0.4));
    final mixedReport = mixedRig.machine.lastPathValidationReport;
    if (mixedReport == null) throw "Mixed blend did not record validation";
    check(mixedTimed.durationSeconds() > 0.0 && mixedReport.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE].status
      == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "mixed blend times and validates through the runtime plan");
    runMotion(mixedRig.machine, mixedRig.harness);
    near(mixedRig.robot.snapshot().positions.get(0), origin.x + 0.07, "mixed blend executes to its X endpoint", 1e-5);
    near(mixedRig.robot.snapshot().positions.get(1), origin.y + 0.02, "mixed blend executes to its Y endpoint", 1e-5);
    mixedRig.harness.dispose();
    final east = PathPoint(origin.x + 0.05, origin.y, origin.z);
    final northeast = PathPoint(origin.x + 0.05, origin.y + 0.05, origin.z);
    final path = GeometricPath.lines([origin, east, northeast]);
    final exactRig = gantryRig(true);
    final exact = exactRig.machine.movePath(path, PathPlanningOptions.exactStopMode(), MotionOptions(0.08, 0.4));
    final blendedRig = gantryRig(true);
    final blended = blendedRig.machine.movePath(path, PathPlanningOptions.blend(0.0005), MotionOptions(0.08, 0.4));
    // A tiny fillet can cost time under conservative junction limits. A
    // larger permitted deviation demonstrates the speed/tolerance tradeoff.
    final widerRig = gantryRig(true);
    final wider = widerRig.machine.movePath(path, PathPlanningOptions.blend(0.002), MotionOptions(0.08, 0.4));
    check(wider.durationSeconds() < exact.durationSeconds(),
      '2 mm fillet ${wider.durationSeconds()} is faster than exact stop ${exact.durationSeconds()}');
    println('cartesian blends: exact ${exact.durationSeconds()} s, 0.5 mm ${blended.durationSeconds()} s, 2 mm ${wider.durationSeconds()} s');
    widerRig.harness.dispose();
    var closestCorner = 1.0;
    var cornerSpeed = 0.0;
    for (index in 0...501) {
      final state = blended.evaluate(blended.durationSeconds() * index / 500.0);
      final x = state.positions[0];
      final y = state.positions[1];
      final deviation = Math.min(segmentDistance(x, y, origin.x, origin.y, east.x, east.y),
        segmentDistance(x, y, east.x, east.y, northeast.x, northeast.y));
      check(deviation <= 0.0005 + 1e-5, "0.5 mm fillet stays within its authored path tolerance");
      final cornerDistance = Math.sqrt((x - east.x) * (x - east.x) + (y - east.y) * (y - east.y));
      if (cornerDistance < closestCorner) {
        closestCorner = cornerDistance;
        cornerSpeed = Math.sqrt(state.velocities[0] * state.velocities[0] + state.velocities[1] * state.velocities[1]);
      }
    }
    check(cornerSpeed > 1e-3, "0.5 mm fillet carries speed through the corner");
    final blendReport = blendedRig.machine.lastPathValidationReport;
    if (blendReport == null) throw "Blend path did not record validation";
    final taskCheck = blendReport.checks[TrajectoryCoreConstants.MK_CHECK_TASK_SPACE];
    check(taskCheck.status == TrajectoryCoreConstants.MK_CHECK_PASSED && Math.abs(taskCheck.limit - 0.0005) < 1e-12,
      "blend validation checks the authored 0.5 mm tolerance");
    runMotion(blendedRig.machine, blendedRig.harness);
    near(blendedRig.robot.snapshot().positions.get(0), northeast.x, "blended path executes to its X endpoint", 1e-5);
    near(blendedRig.robot.snapshot().positions.get(1), northeast.y, "blended path executes to its Y endpoint", 1e-5);
    exactRig.harness.dispose();
    blendedRig.harness.dispose();

    final reverseCorner = PathPoint(origin.x + 0.05, origin.y, origin.z);
    final reverse = GeometricPath.lines([
      origin,
      reverseCorner,
      PathPoint(origin.x + 0.05 + 0.05 * Math.cos(Math.PI * 170.0 / 180.0),
        origin.y + 0.05 * Math.sin(Math.PI * 170.0 / 180.0),
        origin.z)
    ]);
    final reverseRig = gantryRig(true);
    final fallback = reverseRig.machine.movePath(reverse,
      PathPlanningOptions.blend(0.0005), MotionOptions(0.08, 0.4));
    check(reverseRig.machine.lastPathPlanningDiagnostics.length > 0
      && reverseRig.machine.lastPathPlanningDiagnostics[0].contains("turn angle"),
      "near reversal reports an exact-stop fallback");
    var stoppedAtCorner = false;
    for (segment in fallback.segments()) {
      final state = fallback.evaluate(Int64.toFloat(segment.timeFromStartNs) * 1e-9);
      if (Math.abs(state.positions[0] - reverseCorner.x) < 1e-8 && Math.abs(state.positions[1] - reverseCorner.y) < 1e-8
        && Math.abs(state.velocities[0]) < 1e-7 && Math.abs(state.velocities[1]) < 1e-7) {
        stoppedAtCorner = true;
      }
    }
    check(stoppedAtCorner, "near reversal stops at the authored corner");
    reverseRig.harness.dispose();
  }

  public function testPathStartAdmission():Void {
    final rig = gantryRig(true);
    final start = rig.robot.snapshot().positions.toArray();
    final axes = @:privateAccess rig.machine.axes;
    final x = rig.machine.axis("x");
    final y = rig.machine.axis("y");
    final z = rig.machine.axis("z");
    if (x == null || y == null || z == null) throw "Start-admission fixture needs XYZ";
    final origin = PathPoint(x.logicalPosition(start), y.logicalPosition(start), z.logicalPosition(start));
    final budget = 1e-5;
    final allowances = ["x" => budget];
    final planner = materia.motion.robot.PathPlanner(axes, 0.01, Int64.ofInt(1), Int64.ofInt(0), allowances);
    allowances.set("x", 0.001); // The planner must own its immutable configuration snapshot.
    function path(shift:Float):GeometricPath return GeometricPath.lines([
      PathPoint(origin.x + shift, origin.y, origin.z),
      PathPoint(origin.x + 0.001, origin.y, origin.z)
    ]);
    for (sign in [-1, 1]) {
      final result = planner.plan(start,
        {
          path: path(sign * budget * 0.5),
          pathOptions: PathPlanningOptions.exactStopMode(),
          motionOptions: MotionOptions(0.04, 0.4)
        });
      near(x.logicalPosition(result.trajectory.evaluate(0).positions),
        origin.x + sign * budget * 0.5,
        "admitted quantized start preserves authored geometry",
        1e-10);
      result.trajectory.dispose();
      throws(() -> planner.plan(start, {path: path(sign * budget * 2), pathOptions: null, motionOptions: null}),
        "path start beyond the snapshotted drive budget is rejected");
    }
    final strict = materia.motion.robot.PathPlanner(axes, 0.01, Int64.ofInt(1), Int64.ofInt(0));
    throws(() -> strict.plan(start, {path: path(budget * 0.5), pathOptions: null, motionOptions: null}),
      "unconfigured path admission retains its original 10 nm bound");
    for (invalid in [-1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      throws(() -> materia.motion.robot.PathPlanner(axes, 0.01,
        Int64.ofInt(1), Int64.ofInt(0), ["x" => invalid]),
        "invalid path-start budgets are rejected");
    }
    throws(() -> materia.motion.robot.PathPlanner(axes, 0.01, Int64.ofInt(1), Int64.ofInt(0), ["absent" => budget]),
      "unknown-axis path-start budgets are rejected");
    rig.harness.dispose();
  }

  public function testCircularSegments():Void {
    final cases = [CircularPlane.XY, CircularPlane.XZ, CircularPlane.YZ];
    for (plane in cases) {
      final rig = gantryRig(true);
      final measured = rig.robot.snapshot().positions.toArray();
      final xAxis = rig.machine.axis("x");
      final yAxis = rig.machine.axis("y");
      final zAxis = rig.machine.axis("z");
      if (xAxis == null) throw "Homed gantry has no X axis";
      if (yAxis == null) throw "Homed gantry has no Y axis";
      if (zAxis == null) throw "Homed gantry has no Z axis";
      final origin = PathPoint(xAxis.logicalPosition(measured),
        yAxis.logicalPosition(measured),
        zAxis.logicalPosition(measured));
      final center = switch plane {
        case XY:
          PathPoint(origin.x + 0.02, origin.y, origin.z);
        case XZ:
          PathPoint(origin.x + 0.02, origin.y, origin.z);
        case YZ:
          PathPoint(origin.x, origin.y + 0.02, origin.z);
      };
      final circular = CircularSegment(center, 0.02, Math.PI, -Math.PI * 0.5, plane, 0.01);
      near(circular.length(), Math.sqrt(Math.pow(Math.PI * 0.01, 2) + 0.0001), 'helical $plane length');
      final tangent = circular.tangentAt(circular.length() * 0.5);
      near(Math.sqrt(tangent[0] * tangent[0] + tangent[1] * tangent[1] + tangent[2] * tangent[2]),
        1.0,
        'helical $plane tangent is unit');
      final midpoint = circular.pointAt(circular.length() * 0.5);
      near(circular.distanceTo(midpoint), 0.0, 'helical $plane distance', 1e-9);
      final authored = GeometricPath([circular]);
      final timed = rig.machine.movePath(authored, PathPlanningOptions.exactStopMode(), MotionOptions(0.04, 0.4));
      check(timed.durationSeconds() > 0.0, 'helical $plane is timed as joint motion');
      // Quantized startup position admission must not change derivatives or later chunk seams.
      final stream = materia.motion.robot.TrajectoryStream(rig.robot);
      final pieces = timed.segments();
      stream.begin(pieces, timed.durationSeconds());
      final ordinary = [for (_ in measured) 1e-6];
      final quantized = [for (_ in measured) 1e-5];
      for (first in 0...2) {
        final plain = stream.motionSubmission(timed,
          {first: first, last: first + 1, tag: Int64.ofInt(1), startNs: pieces[first].timeFromStartNs},
          {
            modelRevision: Int64.ofInt(1),
            calibrationRevision: Int64.ofInt(0),
            jerkUnchecked: true,
            jointTolerances: ordinary
          });
        final bounded = stream.motionSubmission(timed,
          {first: first, last: first + 1, tag: Int64.ofInt(1), startNs: pieces[first].timeFromStartNs},
          {
            modelRevision: Int64.ofInt(1),
            calibrationRevision: Int64.ofInt(0),
            jerkUnchecked: true,
            jointTolerances: ordinary,
            purpose: materia.robot.execution.ExecutionPlanPurpose.Program,
            positionTolerances: quantized
          });
        for (joint in 0...measured.length) {
          near(bounded.positionTolerances.get(joint),
            first == 0 ? quantized[joint] : ordinary[joint],
            "only the startup chunk receives drive-position admission",
            0);
          near(bounded.velocityTolerances.get(joint),
            plain.velocityTolerances.get(joint),
            "drive-position admission preserves velocity tolerance",
            0);
          near(bounded.accelerationTolerances.get(joint),
            plain.accelerationTolerances.get(joint),
            "drive-position admission preserves acceleration tolerance",
            0);
        }
      }
      final timedEnd = timed.evaluate(timed.durationSeconds()).positions;
      final rigXAxis = rig.machine.axis("x");
      final rigYAxis = rig.machine.axis("y");
      final rigZAxis = rig.machine.axis("z");
      if (rigXAxis == null || rigYAxis == null || rigZAxis == null) throw "helical rig lost XYZ axes";
      near(rigXAxis.logicalPosition(timedEnd), circular.end.x, 'helical $plane reaches X', 1e-5);
      near(rigYAxis.logicalPosition(timedEnd), circular.end.y, 'helical $plane reaches Y', 1e-5);
      near(rigZAxis.logicalPosition(timedEnd), circular.end.z, 'helical $plane reaches Z', 1e-5);
      rig.harness.dispose();
      final blended = CornerBlender.blend(GeometricPath([
        circular,
        LineSegment(circular.end, PathPoint(circular.end.x + 0.01, circular.end.y, circular.end.z))
      ]),
        0.001,
        Math.PI * 0.9);
      check(blended.diagnostics.length == 1 && blended.diagnosticCorners.length == 1
        && blended.diagnosticCorners[0] == 1 && blended.path.primitives.length == 2,
        'helical $plane corner is an exact stop');
      final blendedRig = gantryRig(true);
      final blendedRun = blendedRig.machine.movePath(GeometricPath([
        circular,
        LineSegment(circular.end, PathPoint(circular.end.x + 0.01, circular.end.y, circular.end.z))
      ]),
        PathPlanningOptions.blend(0.001),
        MotionOptions(0.04, 0.4));
      check(blendedRun.durationSeconds() > 0.0 && blendedRig.machine.lastPathPlanningDiagnostics.length == 1,
        'helical $plane stays executable with an exact-stop blend fallback');
      blendedRig.harness.dispose();
      final blueprint =
        MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(200, 200,
        200)),
        0.1,
        0.4);
      final solver = AxisKinematics(blueprint, "x", "y", "z");
      final count = solver.jointCount();
      final limits = ValidationLimits(count,
        Int64.ofInt(blueprint.runtime.revision),
        Int64.ofInt(blueprint.runtime.calibrationRevision));
      final ids = [for (joint in blueprint.model.joints) joint.id];
      final scales = [for (_ in ids) 0.0];
      for (axis in blueprint.axes) {
        for (slot in 0...axis.jointIds.length) {
          scales[ids.indexOf(axis.jointIds[slot])] =
            Math.abs(axis.jointScales[slot]);
        }
      }
      final velocity = [for (joint in blueprint.model.joints) joint.limits.requireVelocity()];
      final acceleration = [for (joint in blueprint.model.joints) joint.limits.requireAcceleration()];
      final jerk = [for (scale in scales) 10.0 * scale];
      for (joint in 0...count) {
        final bounds = blueprint.model.joints[joint].limits;
        if (bounds.lower < bounds.upper) limits.position(joint, bounds.lower, bounds.upper);
        limits.velocity(joint, velocity[joint]);
        limits.acceleration(joint, acceleration[joint]);
        limits.jerk(joint, jerk[joint]);
      }
      final compiler = ProgramCompiler(solver,
        limits,
        "work",
        {
          maxVelocity: velocity,
          maxAcceleration: acceleration,
          maxJerk: jerk,
          jerkProvenance: [for (_ in jerk) "PlannerTests explicit scenario jerk input"],
          startTolerances: StartTolerances([for (scale in scales) 0.0005 * scale],
            [for (scale in scales) 0.004 * scale],
            [for (scale in scales) 0.01 * scale])
        },
        {
          cartesianResolution: 0.01,
          maxJointJump: 0.5,
          positionTolerance: 0.005,
          orientationTolerance: 0.02,
          perJointMaxJump: [for (scale in scales) 0.5 * scale],
          jointIds: ids,
          couplings: blueprint.model.couplings
        });
      final primitive = TestCircularPosePrimitive(circular, 0.05);
      final path = PosePath("work", [primitive]).withAuthoredGeometry(authored, 0.001);
      final compiled = compiler.compile(MotionProgram([MotionOp.FollowPath(path, "work", 0.05, [])]),
        [for (_ in blueprint.model.joints) 0.0],
        Int64.ofInt(901));
      check(compiled.blocks.length == 1, 'helical $plane compiles through TOPP-RA');
      compiled.dispose();
    }
  }

}

import RobotKitRuntime;
import motionkit.event.ChannelKind;
import motionkit.event.EventValue;
import motionkit.event.PathEvent;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.PathRequest;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseLine;
import motionkit.path.PosePath;
import motionkit.path.PoseWaypoint;
import motionkit.planner.PathTimingLimits;
import motionkit.planner.ToppraPathTiming;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.testing.MotionKitTestSupport;
import motionkit.trajectory.ValidationLimits;
import robotkit.execution.ProcessEventValue;
import robotkit.model.JointType;
import robotkit.testing.CollisionFixture;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/** Candidate selection along a path, with its redundancy spline and orientation lattice. */
class CandidateProblemTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testCandidateProblem():Void {
    var fixture = buildContractArmFixture();
    var solver = new ManipulatorKinematics(fixture.arm);
    var start = [0.2, -0.8, 0.6, -0.4, 0.5, 0.3], end = start.copy();
    end[0] += 0.03;
    var request = new PathRequest([0.0, 0.04],
      [solver.forward(start), solver.forward(end)],
      start,
      new IkTolerance(1e-6, 1e-6),
      [for (_ in start) 0.5],
      [for (_ in start) 1.0],
      1);
    var before = fixture.arm.numericSolveCount();
    var problem = new motionkit.robot.CandidateProblem(fixture.arm, request);
    check(problem.family == "EAIK" && problem.diagnostic == null, "path request selects the native UR family");
    check(problem.samples.length == 2 && problem.samples[0].candidates.length == 1,
      "path problem pins the first complete configuration");
    check(problem.samples[1].candidates.length > request.maxCandidates,
      "native candidate problem retains all branches beyond the legacy cap");
    for (joint in 0...6) {
      near(problem.samples[0].candidates[0].q[joint],
        start[joint],
        "pinned start stays exact",
        1e-12);
    }
    var repeated = new motionkit.robot.CandidateProblem(fixture.arm, request);
    for (sample in 0...2) {
      check(problem.samples[sample].candidates.length == repeated.samples[sample].candidates.length,
        "candidate problem counts are deterministic");
      for (i in 0...problem.samples[sample].candidates.length) {
        var candidate = problem.samples[sample].candidates[i], again = repeated.samples[sample].candidates[i];
        check(candidate.branch == again.branch, "candidate problem branch order is deterministic");
        for (joint in 0...6) {
          near(candidate.q[joint],
            again.q[joint],
            "candidate problem joints are deterministic",
            1e-12);
        }
      }
    }
    for (layer in problem.samples) {
      for (candidate in layer.candidates) {
        var expectedLabel = motionkit.kinematics.SixAxisConfiguration.of("EAIK", candidate.branch, candidate.q);
        check(expectedLabel.accepts(candidate.configuration),
          "deferred labels preserve native branches and physical turns");
      }
    }
    check(fixture.arm.numericSolveCount() == before,
      "native PathRequest candidate construction makes no numeric IK calls");
    var selected = motionkit.robot.StructuredLadder.search(problem);
    check(selected.diagnostic == null && selected.candidates.length == 2,
      "Haxe structured ladder selects a complete native route");
    var selectedAgain = motionkit.robot.StructuredLadder.search(problem);
    var shiftedSpinTargets = [for (p in request.poses) {
      var rotation = new Quat(p.qx, p.qy, p.qz, p.qw).multiply(Quat.fromAxisAngle(new Vec3(0, 0, 1), Math.PI));
      new Transform3(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w);
    }];
    var shiftedSpinProblem = new motionkit.robot.CandidateProblem(fixture.arm,
      new PathRequest(request.distances,
      shiftedSpinTargets,
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      32,
      [OrientationPolicy.FreeAboutTool, OrientationPolicy.FreeAboutTool]),
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 2, 4),
      true);
    check(shiftedSpinProblem.samples[0].candidates[0].roll == 2,
      "pinned free-spin metadata describes its actual orientation in the authored lattice");
    solver.preferredPosture = start.copy();
    solver.preferTargetOrientation = true;
    var cellPreferences = new motionkit.robot.JointPathPreferences(solver);
    var cachedCost = cellPreferences.forProblem(fixture.arm, shiftedSpinProblem);
    for (sample in 0
      ...shiftedSpinProblem.samples.length) {
      for (candidate in shiftedSpinProblem.samples[sample].candidates) {
        near(cachedCost(sample, candidate),
          motionkit.robot.JointPathPreferences.sampleWeight(shiftedSpinProblem.request.distances, sample)
          * cellPreferences.cost(fixture.arm, shiftedSpinProblem.request.poses[sample], candidate.q),
          "analytic cell preference matches per-state FK across branches and turns",
          1e-8);
      }
    }
    var referenceCost = motionkit.robot.StructuredLadder.search(shiftedSpinProblem,
      null,
      0,
      (sample, candidate) -> motionkit.robot.JointPathPreferences.sampleWeight(shiftedSpinProblem.request.distances,
      sample) * cellPreferences.cost(fixture.arm, shiftedSpinProblem.request.poses[sample], candidate.q));
    var cachedSelection = motionkit.robot.StructuredLadder.search(shiftedSpinProblem, null, 0, cachedCost);
    check(referenceCost.diagnostic == cachedSelection.diagnostic, "orientation cell cache preserves reachability");
    near(referenceCost.cost, cachedSelection.cost, "orientation cell cache preserves route cost", 1e-8);
    solver.preferredPosture = null;
    solver.preferTargetOrientation = false;
    check(motionkit.robot.StructuredLadder.search(shiftedSpinProblem).diagnostic == null,
      "a shifted authored spin cannot disconnect a reachable pinned continuation");
    var freeOrientationPath = new PosePath("task",
      [new PoseLine(new PoseWaypoint(request.poses[0], 1e-6, 1e-6),
      new PoseWaypoint(request.poses[1], 1e-6, 1e-6),
      OrientationPolicy.Free,
      0.1,
      0.1)]);
    var freeOrientationDistances = [for (i in 0...3) freeOrientationPath.length() * i / 2];
    var freeOrientationRequest = new PathRequest(freeOrientationDistances,
      [for (s in freeOrientationDistances) freeOrientationPath.poseAt(s)],
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      32,
      [for (_ in freeOrientationDistances) OrientationPolicy.Free]);
    var freeBefore = fixture.arm.numericSolveCount();
    var freeOrientationCurve = new motionkit.robot.StructuredJointPathPlanner(fixture.arm,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 2, 4)).plan(freeOrientationPath,
      freeOrientationRequest);
    check(fixture.arm.numericSolveCount() == freeBefore, "UR full-free structured refinement needs no numeric pose IK");
    for (i in 0...freeOrientationCurve.q.length) {
      near(motionkit.path.PoseMath.distance(solver.forward(freeOrientationCurve.q[i]), freeOrientationRequest.poses[i]),
        0,
        "full-free serial refinement retains its hard position task",
        1e-6);
    }
    var freeCompiler = new ProgramCompiler(solver,
      new ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      [for (_ in start) 1.0],
      [for (_ in start) 2.0],
      [for (_ in start) 20.0],
      [for (_ in start) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(6, 0.01, 0.01, 0.01),
      null,
      0.01,
      0.5,
      1e-4,
      1e-4,
      request.tolerance,
      new motionkit.robot.StructuredJointPathPlanner(fixture.arm,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 2, 4)));
    var freeCompiled =
      freeCompiler.compile(new MotionProgram([MotionOp.FollowPath(freeOrientationPath, "task", 0.1, [])]),
      start,
      Int64.ofInt(810));
    {
      defer freeCompiled.dispose();
      check(freeCompiled.blocks[0].plans.length > 0, "full-free serial path reaches native validated timing");
      var nativePath = freeCompiled.blocks[0].plans[0];
      for (j in 0...start.length) {
        near(nativePath.evaluate(0).positions[j],
          start[j],
          "compiled full-free path preserves the pinned configuration",
          1e-12);
      }
    }
    var flippedFreeWaypoints = [for (p in request.poses) {
      var rotation = new Quat(p.qx, p.qy, p.qz, p.qw).multiply(Quat.fromAxisAngle(new Vec3(1, 0, 0), Math.PI));
      new PoseWaypoint(new Transform3(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w), 1e-6,
        1e-6);
    }];
    var flippedFreePath = new PosePath("task",
      [new PoseLine(flippedFreeWaypoints[0], flippedFreeWaypoints[1], OrientationPolicy.Free, 0.1, 0.1)]);
    var flippedFreeRequest = new PathRequest(freeOrientationDistances,
      [for (s in freeOrientationDistances) flippedFreePath.poseAt(s)],
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      32,
      [for (_ in freeOrientationDistances) OrientationPolicy.Free]);
    var flippedFreeProblem = new motionkit.robot.CandidateProblem(fixture.arm,
      flippedFreeRequest,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 2, 4),
      true);
    var flippedRefiner = new motionkit.robot.AnalyticPathRefiner(fixture.arm,
      flippedFreeProblem,
      motionkit.robot.StructuredLadder.search(flippedFreeProblem));
    var flippedTask = new motionkit.robot.PosePathRefinement(flippedFreePath).at;
    // The planner de-quantizes its selection before refining; do the same.
    flippedRefiner.constrain([for (s in freeOrientationDistances) flippedTask(s)],
      [{first: 0, last: freeOrientationDistances.length - 1}]);
    var flippedCurve = flippedRefiner.refinePath(freeOrientationDistances, flippedTask);
    for (i in 0...flippedCurve.q.length) {
      near(motionkit.path.PoseMath.distance(solver.forward(flippedCurve.q[i]),
        flippedFreeRequest.poses[i]),
        0,
        "antipodal authored free orientation does not invalidate the selected path",
        1e-6);
    }
    for (i in 0...flippedCurve.q.length) {
      for (j in 0...start.length) {
        near(flippedCurve.q[i][j],
          freeOrientationCurve.q[i][j],
          "unconstrained authored rotations do not shift the free candidate lattice",
          1e-10);
      }
    }
    var freeMotion = flippedRefiner.orientationMotion(freeOrientationDistances[1],
      flippedFreeRequest.poses[1],
      OrientationPolicy.Free,
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0]);
    var authoredMotion = flippedRefiner.orientationMotion(freeOrientationDistances[1],
      flippedFreeRequest.poses[1],
      OrientationPolicy.Free,
      [1.0, 2.0, 3.0],
      [4.0, 5.0, 6.0]);
    for (axis in 0...3) {
      near(authoredMotion.velocity[axis],
        freeMotion.velocity[axis],
        "free angular velocity comes from the selected lift",
        1e-12);
      near(authoredMotion.acceleration[axis],
        freeMotion.acceleration[axis],
        "free angular acceleration comes from the selected lift",
        1e-12);
    }
    var flippedCompiled =
      freeCompiler.compile(new MotionProgram([MotionOp.FollowPath(flippedFreePath, "task", 0.1, [])]),
      start,
      Int64.ofInt(820));
    {
      defer flippedCompiled.dispose();
      check(flippedCompiled.blocks[0].plans.length > 0,
        "antipodal authored free orientation passes final native and task-space checks");
    }
    var bounded = new motionkit.robot.CandidateProblem(fixture.arm, request);
    var unboundedCount = bounded.samples[1].candidates.length;
    bounded.pruneUnreachableBounds();
    check(bounded.samples[1].candidates.length < unboundedCount,
      "forward jump bounds remove unreachable periodic lifts");
    var boundedRoute = motionkit.robot.StructuredLadder.search(bounded);
    var constructedBounded = new motionkit.robot.CandidateProblem(fixture.arm, request, null, true);
    for (i in 0...bounded.samples.length) {
      check(constructedBounded.samples[i].candidates.length == bounded.samples[i].candidates.length,
        "bounded native construction matches exhaustive forward pruning");
      for (candidate in bounded.samples[i].candidates) {
        var found = false;
        for (actual in constructedBounded.samples[i].candidates) {
          var same = candidate.branch == actual.branch;
          for (j in 0...start.length) {
            if (Math.abs(candidate.q[j] - actual.q[j]) > 1e-10) same = false;
          }
          if (same) found = true;
        }
        check(found, "bounded construction retains every feasible branch and periodic lift");
      }
    }
    check(boundedRoute.diagnostic == null, "bounded candidate problem retains a complete route");
    near(boundedRoute.cost, selected.cost, "forward bounds preserve the exact optimal route cost", 1e-12);
    for (i in 0...selected.candidates.length) {
      for (j in 0...start.length) {
        near(boundedRoute.candidates[i].q[j],
          selected.candidates[i].q[j],
          "forward bounds preserve selected physical joints",
          1e-12);
      }
    }
    var serialSampler = new motionkit.robot.SerialCandidateSampler(fixture.arm);
    var boundedSamples = serialSampler.sample(solver.forward(end),
      start,
      motionkit.path.OrientationPolicy.Fixed,
      [],
      1,
      1,
      1,
      request.maxJump);
    var allSamples = serialSampler.sample(solver.forward(end),
      start,
      motionkit.path.OrientationPolicy.Fixed,
      [],
      1,
      1,
      1);
    var feasible = [for (candidate in allSamples) {
      var legal = true;
      for (j in 0...start.length) {
        if (Math.abs(candidate.q[j] - start[j]) > request.maxJump[j] + 1e-12) legal = false;
      }
      if (legal) candidate;
    }];
    check(boundedSamples.length == feasible.length && boundedSamples.length > 0,
      "native bounded sampling retains every feasible periodic lift");
    for (candidate in feasible) {
      var found = false;
      for (actual in boundedSamples) {
        var same = candidate.branch == actual.branch;
        for (j in 0...start.length) {
          if (Math.abs(candidate.q[j] - actual.q[j]) > 1e-10) same = false;
        }
        if (same) found = true;
      }
      check(found, "native bounded sampling preserves feasible branches and joints");
    }
    var coarseSelected = motionkit.robot.StructuredLadder.search(problem,
      null,
      0,
      null,
      new motionkit.robot.StructuredLadder.CoarseSearchOptions(1, 1, 24, 0));
    check(coarseSelected.diagnostic == null && coarseSelected.candidates.length == selected.candidates.length,
      "Haxe coarse ladder selects a complete path");
    near(coarseSelected.cost, selected.cost, "full-corridor coarse route agrees with exact native search", 1e-12);
    near(selected.cost, selectedAgain.cost, "structured native route cost is deterministic", 1e-12);
    for (sample in 0...2) {
      var actual = solver.forward(selected.candidates[sample].q);
      near(motionkit.path.PoseMath.distance(actual, request.poses[sample]),
        0,
        "selected native route retains task position",
        1e-6);
      near(motionkit.path.PoseMath.angle(actual, request.poses[sample]),
        0,
        "selected native route retains task orientation",
        1e-6);
      for (j in 0...6) {
        near(selected.candidates[sample].q[j],
          selectedAgain.candidates[sample].q[j],
          "structured route is deterministic",
          1e-12);
      }
    }
    var collisionChecks = 0;
    var collisionRoute = motionkit.robot.LazyCollisionLadder.selectWithChecks(problem, q -> {
      collisionChecks++;
      return null;
    });
    near(collisionRoute.cost, selected.cost, "clear route retains native ladder cost", 1e-12);
    check(collisionChecks == problem.samples.length, "lazy collision checks only selected samples");
    var unreachableExitProblem = new motionkit.robot.CandidateProblem(fixture.arm, request);
    unreachableExitProblem.samples[1].candidates.truncate(0);
    var unreachableChecks = 0;
    var unreachableExit = motionkit.robot.LazyCollisionLadder.selectWithChecks(unreachableExitProblem,
      q -> {
        unreachableChecks++;
        return null;
      }, 8, null, null, null, null, null, q -> {
      unreachableChecks++;
      return null;
    });
    check(unreachableExit.diagnostic != null
      && unreachableExit.failedSample == 1 && unreachableExit.candidates.length == 0 && unreachableChecks == 0,
      "an unreachable route retains its ladder diagnostic when an exit check is configured");
    throws(() -> motionkit.robot.LazyCollisionLadder.selectWithChecks(problem,
      q -> ({a: "arm", b: "fixture", distance: 0.0, required: 0.01})),
      "impossible pinned start reports collision blockage");
    throws(() -> motionkit.robot.LazyCollisionLadder.selectWithChecks(problem,
      q -> null,
      8,
      (from, to) -> ({a: "tool", b: "post", distance: 0.0, required: 0.01})),
      "sweep blockage cannot return a clear route");
    var rerouteRequest = new PathRequest(request.distances,
      request.poses,
      start,
      request.tolerance,
      [for (_ in start) 10.0],
      request.velocity);
    var rerouteProblem = new motionkit.robot.CandidateProblem(fixture.arm, rerouteRequest);
    var initialRoute = motionkit.robot.StructuredLadder.search(rerouteProblem);
    var freeStarts = new motionkit.robot.CandidateProblem(fixture.arm,
      rerouteRequest,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(12, 3, 8, false));
    var entries = motionkit.robot.StructuredLadder.kBestStarts(freeStarts, 3);
    check(entries.length == 3, "free start retains three complete alternative entries");
    near(entries[0].cost,
      motionkit.robot.StructuredLadder.search(freeStarts).cost,
      "first alternative is the cheapest complete route including entry cost",
      1e-12);
    for (i in 1...entries.length) {
      check(entries[i].cost >= entries[i - 1].cost - 1e-12, "alternative entries retain cost order");
      var distinct = false;
      for (joint in 0...start.length) {
        if (Math.abs(entries[i].candidates[0].q[joint]
          - entries[0].candidates[0].q[joint]) > 1e-7) {
          distinct = true;
        }
      }
      check(distinct, "alternative entry changes physical joints");
    }
    var entryChecks = 0;
    var secondEntry = motionkit.robot.LazyCollisionLadder.selectWithChecks(freeStarts,
      q -> null, 2, null, null, null, null, (from,
      to) -> {
        entryChecks++;
        return to == entries[0].candidates[0].q ? {
          a: "tool", b: "entry-post", distance: 0.0, required: 0.01
        }
          : null;
      });
    check(secondEntry.candidates[0] == entries[1].candidates[0] && entryChecks == 2,
      "blocked first entry falls back to the second complete route");
    var impossibleEntry = "";
    try motionkit.robot.LazyCollisionLadder.selectWithChecks(freeStarts,
      q -> null,
      2,
      null,
      null,
      null,
      null,
      (from, to) -> ({a: "tool", b: "entry-post", distance: 0.0, required: 0.01})) catch (error:Exception)
      impossibleEntry = '$error';
    check(impossibleEntry.contains("entry-post") && impossibleEntry.contains("sample 0"),
      "blocked entries report the physical pair and start sample within the retry budget");
    check(motionkit.robot.StructuredLadder.kBestStarts(problem, 3).length == 1,
      "a pinned start produces one entry alternative");

    var preference = (sample:Int, candidate:motionkit.robot.CartesianCandidateSampler.LatticeCandidate) -> (sample == 1
      && candidate == initialRoute.candidates[1]) ? 1000.0 : 0.0;
    var preferredRoute = motionkit.robot.StructuredLadder.search(rerouteProblem, null, 0, preference);
    var preferredClearRoute = motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null,
      2,
      null,
      null,
      null,
      preference);
    check(preferredClearRoute.candidates[1] == preferredRoute.candidates[1]
      && preferredClearRoute.candidates[1] != initialRoute.candidates[1],
      "lazy clearance retains process state preferences");
    near(preferredClearRoute.cost, preferredRoute.cost, "lazy clearance retains preference cost", 1e-12);
    var preferredRetry = motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> q == preferredRoute.candidates[1].q ? {
        a: "tool", b: "post", distance: 0.0, required: 0.01
      }
      : null, 2, null, null, null, preference);
    check(preferredRetry.candidates[1] != preferredRoute.candidates[1]
      && preferredRetry.candidates[1] != initialRoute.candidates[1],
      "collision retries retain process preferences while excluding blocked states");
    var motionWeights = [0.1, 0.2, 0.3, 2.0, 3.0, 4.0];
    var weightedRoute = motionkit.robot.StructuredLadder.search(rerouteProblem, motionWeights, 0.5, preference);
    var weightedClear = motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null,
      2,
      null,
      null,
      null,
      preference,
      null,
      null,
      motionWeights,
      0.5);
    near(weightedClear.cost, weightedRoute.cost, "lazy clearance retains weighted motion and preference costs", 1e-12);
    check(weightedClear.candidates[1] == weightedRoute.candidates[1],
      "lazy clearance retains the weighted winning route");
    var weightedChecks = 0;
    var weightedRetry = motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem, q -> {
      weightedChecks++;
      return q == weightedRoute.candidates[1].q ? {
        a: "tool", b: "weighted-post", distance: 0.0, required: 0.01
      }
        : null;
    }, 2, null, null, null, preference, null, null, motionWeights, 0.5);
    check(weightedRetry.candidates[1] != weightedRoute.candidates[1] && weightedChecks == 4,
      "weighted collision search retries within the same round bound");
    throws(() -> new motionkit.robot.StructuredJointPathPlanner(fixture.arm,
      null,
      null,
      null,
      8,
      false,
      null,
      null,
      [1.0],
      0.0),
      "planner rejects a mismatched motion weight vector");
    throws(() -> new motionkit.robot.StructuredJointPathPlanner(fixture.arm,
      null,
      null,
      null,
      8,
      false,
      null,
      null,
      null,
      -1.0),
      "planner rejects a negative roll-change cost");
    var exitChecks = 0;
    var clearExit = motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null, 2, null, null, null, null, null, q -> {
        exitChecks++;
        return q == initialRoute.candidates[1].q ? {
          a: "tool", b: "retreat-post", distance: 0.0, required: 0.01
        }
          : null;
      });
    check(exitChecks == 2 && clearExit.candidates[1] != initialRoute.candidates[1],
      "blocked retreat retries an alternative complete route");
    var impossibleExit = "";
    try motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null,
      2,
      null,
      null,
      null,
      null,
      null,
      q -> ({a: "tool", b: "retreat-post", distance: 0.0, required: 0.01})) catch (error:Exception) impossibleExit =
      '$error';
    check(impossibleExit.contains("retreat-post") && impossibleExit.contains("sample 1"),
      "impossible retreat identifies the blocking pair and final sample within the shared budget");
    var blockedEndpoint = initialRoute.candidates[1].q, rerouteChecks = 0;
    var rerouted = motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem, q -> {
      rerouteChecks++;
      return q == blockedEndpoint ? {
        a: "wrist", b: "obstacle", distance: 0.0, required: 0.01
      }
        : null;
    }, 2);
    check(rerouted.diagnostic == null && rerouted.candidates[1].q != blockedEndpoint,
      "lazy collision retries select a different legal candidate");
    check(rerouteChecks == 4, "one rejected sample causes exactly two bounded search rounds");
    near(motionkit.path.PoseMath.distance(solver.forward(rerouted.candidates[1].q), request.poses[1]),
      0,
      "collision rerouting retains the geometric task",
      1e-6);
    throws(() -> motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem, q -> q == blockedEndpoint ? {
      a: "wrist", b: "obstacle", distance: 0.0, required: 0.01
    }
      : null, 1), "collision retry budget is enforced before accepting an unchecked alternate");
    var sweepChecks = 0;
    var sweepRoute = motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null, 2, (from, to) -> {
        sweepChecks++;
        return to == blockedEndpoint ? {
          a: "tool", b: "post", distance: 0.0, required: 0.01
        }
          : null;
      });
    check(sweepRoute.candidates[1].q != blockedEndpoint && sweepChecks == 2,
      "lazy sweep exclusions reroute the blocked transition in two rounds");
    var blockedEdge = new motionkit.robot.StructuredLadder.BlockedLadderEdge(1,
      rerouteProblem.samples[0].candidates.indexOf(initialRoute.candidates[0]),
      rerouteProblem.samples[1].candidates.indexOf(initialRoute.candidates[1]));
    var filteredRoute = motionkit.robot.StructuredLadder.search(rerouteProblem, null, 0, null, null, [blockedEdge]);
    check(filteredRoute.diagnostic == null && filteredRoute.candidates[1].q != blockedEndpoint,
      "Haxe edge records reach filtered native search");
    throws(() -> motionkit.robot.StructuredLadder.search(rerouteProblem,
      null,
      0,
      null,
      null,
      [new motionkit.robot.StructuredLadder.BlockedLadderEdge(0, 0, 0)]),
      "Haxe rejects a nonadjacent blocked edge");
    var refinementChecks = 0;
    var refinedReroute = motionkit.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null, 2, null, null, route -> {
        refinementChecks++;
        return route.candidates[1].q == blockedEndpoint ? new motionkit.robot.LazyCollisionLadder.RefinedCollision(1,
          true,
          {a: "refined-tool", b: "post", distance: 0.0, required: 0.01}) : null;
      });
    check(refinementChecks == 2 && refinedReroute.candidates[1].q != blockedEndpoint,
      "refined sweep failure reroutes within the shared collision budget");
    var originalRoute = motionkit.robot.StructuredLadder.search(rerouteProblem);
    check(originalRoute.candidates[1].q == blockedEndpoint,
      "lazy collision filtering leaves the source candidate problem unchanged");
    var refiner = new motionkit.robot.AnalyticPathRefiner(fixture.arm, problem, selected);
    var previous = start.copy();
    for (i in 0...11) {
      var q = start.copy();
      q[0] += 0.003 * i;
      var target = solver.forward(q);
      var refined = refiner.sample(0.004 * i, target, motionkit.path.OrientationPolicy.Fixed, previous);
      check(refined.branch == selected.candidates[0].branch, "refinement retains the selected geometric branch");
      near(motionkit.path.PoseMath.distance(solver.forward(refined.q), target),
        0,
        "refined analytic TCP preserves the task",
        1e-6);
      for (j in 0...q.length) {
        near(refined.q[j],
          q[j],
          "fixed-orientation refinement retains the continuous joint lift",
          1e-6);
      }
      previous = refined.q;
    }
    var h = 1e-4, at = start.copy(), minus = start.copy(), plus = start.copy();
    at[0] += 0.015;
    minus[0] += 0.015 - 0.75 * h;
    plus[0] += 0.015 + 0.75 * h;
    var pa = solver.forward(at), pm = solver.forward(minus), pp = solver.forward(plus);
    var relative = new Quat(pp.qx, pp.qy, pp.qz, pp.qw).multiply(new Quat(pm.qx, pm.qy, pm.qz, pm.qw).conjugate());
    var length = Math.sqrt(relative.x * relative.x + relative.y * relative.y + relative.z * relative.z);
    var angularScale = 2 * Math.atan2(length, relative.w) / (2 * h * length);
    var taskFirst = [
      (pp.x - pm.x) / (2 * h),
      (pp.y - pm.y) / (2 * h),
      (pp.z - pm.z) / (2 * h),
      relative.x * angularScale,
      relative.y * angularScale,
      relative.z * angularScale
    ];
    var taskSecond = [
      (pp.x - 2 * pa.x + pm.x) / (h * h),
      (pp.y - 2 * pa.y + pm.y) / (h * h),
      (pp.z - 2 * pa.z + pm.z) / (h * h),
      0.0,
      0.0,
      0.0
    ];
    var derivatives = refiner.refinedDerivatives(0.02,
      at,
      pa,
      motionkit.path.OrientationPolicy.Fixed,
      taskFirst,
      taskSecond);
    for (j in 0...at.length) {
      near(derivatives.first[j], j == 0 ? 0.75 : 0, "differential rates match the independently sampled FK path", 1e-5);
      near(derivatives.second[j], 0, "differential acceleration cancels Jacobian variation", 1e-4);
    }
    var refinedPath = refiner.refinePath([for (i in 0...21) 0.002 * i], (distance) -> {
      var q = start.copy();
      q[0] += 0.75 * distance;
      var p = solver.forward(q);
      return new motionkit.robot.AnalyticPathRefiner.RefinementTarget(p,
        motionkit.path.OrientationPolicy.Fixed,
        [-0.75 * p.y, 0.75 * p.x, 0.0, 0.0, 0.0, 0.75],
        [-0.5625 * p.x, -0.5625 * p.y, 0.0, 0.0, 0.0, 0.0]);
    });
    for (i in 0...refinedPath.s.length) {
      for (j in 0...start.length) {
        near(refinedPath.q[i][j],
          start[j] + (j == 0 ? 0.75 * refinedPath.s[i] : 0),
          "refined joint path retains the exact analytic curve",
          1e-6);
        near(refinedPath.qPrime[i][j], j == 0 ? 0.75 : 0, "refined joint path carries differential velocity", 1e-6);
        near(refinedPath.qDoublePrime[i][j], 0, "refined joint path carries differential curvature", 1e-5);
      }
    }
    var globalTask = (distance:Float) -> {
      var q = start.copy();
      q[0] += 0.75 * distance;
      var p = solver.forward(q);
      return new motionkit.robot.AnalyticPathRefiner.RefinementTarget(p,
        OrientationPolicy.Fixed,
        [-0.75 * p.y, 0.75 * p.x, 0.0, 0.0, 0.0, 0.75],
        [-0.5625 * p.x, -0.5625 * p.y, 0.0, 0.0, 0.0, 0.0]);
    };
    var sectionProblem = new motionkit.robot.CandidateProblem(fixture.arm,
      new PathRequest([0.0, 0.02, 0.04],
      [for (s in [0.0, 0.02, 0.04]) globalTask(s).pose],
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      32,
      [OrientationPolicy.Fixed, OrientationPolicy.Fixed, OrientationPolicy.Fixed]),
      null,
      true);
    var sectionSelection = motionkit.robot.StructuredLadder.search(sectionProblem);
    var sectionRefiner = new motionkit.robot.AnalyticPathRefiner(fixture.arm, sectionProblem, sectionSelection);
    var firstSection = sectionRefiner.refineSection(refinedPath.s.slice(0, 11), globalTask);
    var secondSection = sectionRefiner.refineSection(refinedPath.s.slice(10), globalTask);
    for (section in [firstSection, secondSection]) {
      for (i in 0...section.s.length) {
        var globalIndex = Math.round(section.s[i] / 0.002);
        for (j in 0...start.length) {
          near(section.q[i][j],
            refinedPath.q[globalIndex][j],
            "section refinement retains global selected geometry",
            1e-9);
          near(section.qPrime[i][j],
            refinedPath.qPrime[globalIndex][j],
            "section refinement retains global redundancy rates",
            1e-9);
        }
      }
    }
    for (j in 0...start.length) {
      near(firstSection.q[firstSection.q.length - 1][j],
        secondSection.q[0][j],
        "independently timed sections share the same physical knot",
        1e-9);
    }
    var reversalProblem = new motionkit.robot.CandidateProblem(fixture.arm,
      new PathRequest([0.0, 0.02, 0.04],
      [globalTask(0).pose, globalTask(0.02).pose, globalTask(0).pose],
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      32,
      [OrientationPolicy.Fixed, OrientationPolicy.Fixed, OrientationPolicy.Fixed]),
      null,
      true);
    var reversalRefiner = new motionkit.robot.AnalyticPathRefiner(fixture.arm,
      reversalProblem,
      motionkit.robot.StructuredLadder.search(reversalProblem));
    var arrivingSection = reversalRefiner.refineSection([0.0, 0.01, 0.02], globalTask);
    var departingSection = reversalRefiner.refineSection([0.02,
      0.03, 0.04], distance -> {
        var task = globalTask(0.04 - distance);
        return new motionkit.robot.AnalyticPathRefiner.RefinementTarget(task.pose,
          task.freedom,
          [for (value in task.velocity) -value],
          task.acceleration);
      });
    for (j in 0...start.length) {
      near(arrivingSection.q[2][j],
        departingSection.q[0][j],
        "stop-and-reverse sections share their selected physical corner",
        1e-9);
    }
    near(arrivingSection.qPrime[2][0], 0.75, "corner arrival retains its own derivative", 1e-6);
    near(departingSection.qPrime[0][0], -0.75, "corner departure retains its own derivative", 1e-6);
    throws(() -> refiner.refineSection([0.001, 0.04], globalTask),
      "section refinement rejects endpoints missing from the selected route");
    var timed = new ToppraPathTiming().time(refinedPath,
      new PathTimingLimits([for (_ in start) 1.0], [for (_ in start) 2.0]));
    try {
      var duration = timed.trajectory.durationSeconds();
      check(duration > 0 && Math.isFinite(duration), "refined path succeeds in one TOPP-RA timing pass");
      near(timed.distanceToTime(0.04), duration, "refined path end maps to timing end", 1e-6);
      for (i in 0...101) {
        var state = timed.trajectory.evaluate(duration * i / 100);
        for (j in 0...start.length) {
          check(Math.abs(state.velocities[j]) <= 1.00001, "timed refinement respects joint speed");
          check(Math.abs(state.accelerations[j]) <= 2.00001, "timed refinement respects joint acceleration");
        }
      }
      var exactLimits = new ValidationLimits(start.length, Int64.ofInt(0), Int64.ofInt(0));
      for (j in 0...start.length) {
        var bound = fixture.arm.group.limitsOf(j);
        exactLimits.position(j, bound.lower, bound.upper);
        exactLimits.velocity(j, 1.00001);
        exactLimits.acceleration(j, 2.00001);
      }
      check(!timed.trajectory.validate(exactLimits).hasFailure(),
        "native extrema validation proves refined trajectory bounds");
      var finalState = timed.trajectory.evaluate(duration);
      for (j in 0...start.length) {
        near(finalState.positions[j],
          end[j],
          "timed refinement reaches the complete path endpoint",
          1e-6);
      }
    } catch (error:Exception) {
      timed.releaseDistanceMap();
      timed.trajectory.dispose();
      throw error;
    }
    timed.releaseDistanceMap();
    timed.trajectory.dispose();
    var nativeCompileBefore = fixture.arm.numericSolveCount();
    var serialLimits = new ValidationLimits(start.length, Int64.ofInt(1), Int64.ofInt(0));
    var serialCompiler = new ProgramCompiler(solver,
      serialLimits,
      "task",
      [for (_ in start) 1.0],
      [for (_ in start) 2.0],
      [for (_ in start) 20.0],
      [for (_ in start) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(start.length, 0.02, 0.02, 0.02),
      null,
      0.005,
      0.5,
      0.005,
      0.02,
      null);
    check((serialCompiler.jointPathPlanner is motionkit.robot.StructuredJointPathPlanner),
      "standalone UR adapter defaults to structured planning");
    var savedPosture = start.copy();
    solver.preferredPosture = savedPosture;
    var snapshot = new motionkit.robot.JointPathPreferences(solver);
    near(snapshot.cost(fixture.arm, request.poses[0], start), 0, "preferred posture has zero state cost", 1e-12);
    savedPosture[0] += 1;
    near(snapshot.cost(fixture.arm, request.poses[0], start), 0, "request preferences copy mutable posture", 1e-12);
    var updatedSnapshot = new motionkit.robot.JointPathPreferences(solver);
    near(updatedSnapshot.cost(fixture.arm, request.poses[0], start), 1, "new request sees updated preferences", 1e-12);
    var preferenceWorker = cast(solver.fork(), ManipulatorKinematics);
    savedPosture[0] += 1;
    near(new motionkit.robot.JointPathPreferences(preferenceWorker).cost(fixture.arm, request.poses[0], start),
      1,
      "worker preferences remain independent of caller mutation",
      1e-12);
    solver.preferredPosture = [0.0];
    throws(() -> new motionkit.robot.JointPathPreferences(solver),
      "structured posture preferences reject incomplete joint vectors");
    solver.preferredPosture = start.copy();
    solver.preferredPosture[0] = Math.NaN;
    throws(() -> new motionkit.robot.JointPathPreferences(solver),
      "structured posture preferences reject nonfinite joints");
    solver.preferredPosture = null;
    // Limit clearance: only a shortfall costs, at the clearance weight per unit squared.
    var lower = fixture.arm.group.limitsOf(0).lower, clearance = [for (_ in start) 0.0];
    clearance[0] = 0.5;
    solver.limitClearance = clearance;
    var cleared = new motionkit.robot.JointPathPreferences(solver), inside = start.copy(), outside = start.copy();
    inside[0] = lower + 0.2;
    outside[0] = lower + 0.6;
    var base = new motionkit.robot.JointPathPreferences(new ManipulatorKinematics(fixture.arm, 1e-8));
    near(cleared.cost(fixture.arm, request.poses[0], outside),
      base.cost(fixture.arm, request.poses[0], outside),
      "a met limit clearance costs nothing",
      1e-12);
    near(cleared.cost(fixture.arm, request.poses[0], inside) - base.cost(fixture.arm, request.poses[0], inside),
      motionkit.robot.JointPathPreferences.CLEARANCE * 0.3 * 0.3,
      "a clearance shortfall costs its square at the clearance weight",
      1e-12);
    var starts = cleared.armClearance(0);
    check(starts != null && Math.abs(starts.lower - (lower + 0.5)) < 1e-12,
      "the refinement sees where the clearance starts");
    check(cleared.armClearance(1) == null, "a joint without clearance has none");
    clearance[1] = -1;
    throws(() -> new motionkit.robot.JointPathPreferences(solver), "limit clearance rejects negative values");
    solver.limitClearance = null;
    solver.preferredOrientation = solver.forward(start);
    var orientationSnapshot = new motionkit.robot.JointPathPreferences(solver);
    solver.preferredOrientation = null;
    near(orientationSnapshot.cost(fixture.arm, request.poses[1], start),
      0,
      "explicit orientation preference overrides authored rotation",
      1e-12);
    solver.preferTargetOrientation = true;
    var targetSnapshot = new motionkit.robot.JointPathPreferences(solver);
    check(targetSnapshot.cost(fixture.arm, request.poses[1], start) > 0,
      "authored target orientation supplies a soft state cost");
    solver.preferTargetOrientation = false;
    var serialProgram = new MotionProgram([MotionOp.MoveL(solver.forward(end), "task", 0.1, Blend.ExactStop)]);
    var serialCompiled = serialCompiler.compile(serialProgram, start, Int64.ofInt(920));
    check(serialCompiled.blocks[0].plans.length == 1,
      "UR MoveL compiles through structured selection and differential refinement");
    serialCompiled.dispose();
    check(fixture.arm.numericSolveCount() == nativeCompileBefore, "structured UR compilation uses no numeric pose IK");
    var serialWorker = serialCompiler.forWorker();
    var serialWorkerPlan = serialWorker.compile(serialProgram, start, Int64.ofInt(921));
    check(serialWorkerPlan.blocks[0].plans.length == 1, "UR worker compiles through independent structured planning");
    serialWorkerPlan.dispose();
    var entryPlanner = new motionkit.robot.StructuredJointPathPlanner(fixture.arm,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(12, 3, 8, false),
      null,
      new CollisionFixture(fixture.arm, start).clearance());
    var entryCompiler = new ProgramCompiler(solver,
      serialLimits,
      "task",
      [for (_ in start) 1.0],
      [for (_ in start) 2.0],
      [for (_ in start) 20.0],
      [for (_ in start) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(start.length, 0.02, 0.02, 0.02),
      null,
      0.005,
      0.5,
      0.005,
      0.02,
      null,
      entryPlanner);
    var entryPath = new PosePath("task",
      [new PoseLine(new PoseWaypoint(solver.forward(start), 0.005, 0.02),
      new PoseWaypoint(solver.forward(end), 0.005, 0.02),
      OrientationPolicy.Interpolated,
      0.1,
      0.1)]);
    var current = start.copy();
    current[0] -= 0.02;
    var entryProgram = new MotionProgram([
      MotionOp.SetOutput("process-ready", motionkit.event.EventValue.Digital(true)),
      MotionOp.FollowPath(entryPath,
        "task",
        0.1,
        [new PathEvent(0.0, "process-on", motionkit.event.EventValue.Digital(true))])
    ]);
    var entryCompiled = entryCompiler.compile(entryProgram, current, Int64.ofInt(924));
    var entryBlock = entryCompiled.blocks[0];
    check(entryBlock.plans.length == 2, "free-start FollowPath emits an entry motion then a path motion");
    check(entryBlock.pathLengths[0] == 0.0 && entryBlock.pathLengths[1] == entryPath.length(),
      "joint entry has no process path progress");
    check(entryBlock.plans[0].events.length == 1
      && entryBlock.plans[1].events.length == 1 && entryBlock.plans[0].events[0].channel == "process-ready"
      && entryBlock.plans[1].events[0].channel == "process-on",
      "explicit outputs retain program order and distance events begin after entry");
    for (joint in 0...start.length) {
      near(entryBlock.plans[0].evaluate(0.0).positions[joint], current[joint], "entry begins at current state", 1e-7);
      near(entryBlock.plans[0].evaluate(entryBlock.plans[0].durationSeconds).positions[joint],
        entryBlock.plans[1].evaluate(0.0).positions[joint],
        "entry joins selected path without a joint jump",
        1e-7);
    }
    entryCompiled.dispose();
    var entered = entryCompiler.compile(entryProgram, start, Int64.ofInt(926));
    check(entered.blocks[0].plans.length == 1, "an already selected start omits zero-length entry motion");
    entered.dispose();
    var retreatPlanner = new motionkit.robot.StructuredJointPathPlanner(fixture.arm,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(12, 3, 8, false),
      null,
      new CollisionFixture(fixture.arm, start).clearance(),
      8,
      false,
      null,
      current);
    var retreatCompiler = new ProgramCompiler(solver,
      serialLimits,
      "task",
      [for (_ in start) 1.0],
      [for (_ in start) 2.0],
      [for (_ in start) 20.0],
      [for (_ in start) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(start.length, 0.02, 0.02, 0.02),
      null,
      0.005,
      0.5,
      0.005,
      0.02,
      null,
      retreatPlanner);
    var retreated = retreatCompiler.compile(entryProgram, current, Int64.ofInt(930));
    check(retreated.blocks[0].plans.length == 3, "free path emits entry, process and safe retreat motions");
    var retreatPlan = retreated.blocks[0].plans[2];
    check(retreated.blocks[0].pathLengths[2] == 0.0 && retreatPlan.events.length == 0,
      "retreat has no process progress or inherited events");
    for (joint in 0...current.length) {
      near(retreatPlan.evaluate(0.0).positions[joint],
        retreated.blocks[0].plans[1].evaluate(retreated.blocks[0].plans[1].durationSeconds).positions[joint],
        "retreat joins the process endpoint",
        1e-7);
      near(retreatPlan.evaluate(retreatPlan.durationSeconds).positions[joint],
        current[joint],
        "retreat reaches the requested safe joints",
        1e-7);
    }
    retreated.dispose();
    var copiedRetreat = retreatPlanner.retreatTarget();
    if (copiedRetreat == null) throw "retreat target was lost";
    copiedRetreat[0] += 0.1;
    var retainedRetreat = retreatPlanner.retreatTarget();
    if (retainedRetreat == null) throw "retreat target was lost";
    near(retainedRetreat[0], current[0], "retreat target is protected from caller mutation");
    var coneStartPose = solver.forward(start), coneEndPose = solver.forward(end);
    var coneAxis = fixture.arm.tcpPose(start).transformVectorVec(new Vec3(0, 0, 1)).toArray();
    var authoredCone = new PosePath("task",
      [new PoseLine(new PoseWaypoint(coneStartPose, 1e-6, 1e-6),
      new PoseWaypoint(coneEndPose, 1e-6, 1e-6),
      motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(coneAxis), 0.1),
      0.1,
      0.1)]);
    var coneCompiler = new ProgramCompiler(solver,
      serialLimits,
      "task",
      [for (_ in start) 1.0],
      [for (_ in start) 2.0],
      [for (_ in start) 20.0],
      [for (_ in start) "KinematicsTests explicit scenario jerk input"],
      StartTolerances.uniform(start.length, 0.02, 0.02, 0.02),
      null,
      0.005,
      0.5,
      0.005,
      0.02,
      null,
      new motionkit.robot.StructuredJointPathPlanner(fixture.arm,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 4)));
    var coneCompiled = coneCompiler.compile(new MotionProgram([MotionOp.FollowPath(authoredCone, "task", 0.1, [])]),
      start,
      Int64.ofInt(922));
    check(coneCompiled.blocks[0].plans.length == 1,
      "UR cone path compiles through projected-centre refinement and timing");
    coneCompiled.dispose();
    check(fixture.arm.numericSolveCount() == nativeCompileBefore,
      "structured cone compilation uses no numeric pose IK");
    function cornerQ(distance:Float):Array<Float> {
      var q = start.copy();
      q[0] += 0.75 * distance - 0.1 * 0.02 * 0.02 + (distance < 0.02 ? 0.1 * (distance - 0.02) * (distance - 0.02) : 0);
      return q;
    }
    var cornerRequest = new PathRequest([0.0, 0.02, 0.04],
      [for (s in [0.0, 0.02, 0.04]) solver.forward(cornerQ(s))],
      start,
      new IkTolerance(1e-6, 1e-6),
      request.maxJump,
      request.velocity);
    var cornerProblem = new motionkit.robot.CandidateProblem(fixture.arm, cornerRequest);
    var cornerRefiner = new motionkit.robot.AnalyticPathRefiner(fixture.arm,
      cornerProblem,
      motionkit.robot.StructuredLadder.search(cornerProblem));
    var cornerPath = cornerRefiner.refinePath([for (i in 0...21) 0.002 * i],
      (distance) -> {
        var p = solver.forward(cornerQ(distance)),
          rate = 0.75 + (distance < 0.02 ? 0.2 * (distance - 0.02) : 0);
        var outgoing = distance < 0.02 ? 0.2 : 0.0, incoming = distance <= 0.02 ? 0.2 : 0.0;
        function acceleration(a:Float):Array<Float> return [
          -rate * rate * p.x - a * p.y,
          -rate * rate * p.y + a * p.x,
          0.0,
          0.0,
          0.0,
          a
        ];
        return new motionkit.robot.AnalyticPathRefiner.RefinementTarget(p,
          motionkit.path.OrientationPolicy.Fixed,
          [-rate * p.y, rate * p.x, 0.0, 0.0, 0.0, rate],
          acceleration(outgoing),
          acceleration(incoming));
      });
    near(cornerPath.qDoublePrime[10][0], 0, "refined path preserves outgoing curvature", 1e-5);
    near(cornerPath.qDoublePrimeBefore[10][0], 0.2, "refined path preserves incoming curvature at a C1 knot", 1e-5);
    near(cornerPath.qPrime[10][0], 0.75, "curvature break retains its continuous tangent", 1e-6);
    var spinTargets = [for (p in request.poses) {
      var rotation = new Quat(p.qx, p.qy, p.qz, p.qw).multiply(Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.17));
      new Transform3(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w);
    }];
    var spinRequest = new PathRequest(request.distances,
      spinTargets,
      start,
      new IkTolerance(1e-6, 1e-6),
      request.maxJump,
      request.velocity,
      1,
      [for (_ in spinTargets) motionkit.path.OrientationPolicy.FreeAboutTool]);
    var spinProblem = new motionkit.robot.CandidateProblem(fixture.arm, spinRequest);
    var spinSelected = motionkit.robot.StructuredLadder.search(spinProblem);
    check(spinSelected.diagnostic == null, "free-spin refinement fixture has a selected path");
    var spinRefiner = new motionkit.robot.AnalyticPathRefiner(fixture.arm, spinProblem, spinSelected);
    previous = start.copy();
    for (i in 0...11) {
      var q = start.copy();
      q[0] += 0.003 * i;
      var p = solver.forward(q);
      var rotation = new Quat(p.qx, p.qy, p.qz, p.qw).multiply(Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.17));
      var target = new Transform3(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w);
      var refined = spinRefiner.sample(0.004 * i, target, motionkit.path.OrientationPolicy.FreeAboutTool, previous);
      near(motionkit.robot.ToolFreedom.orientationError(solver.forward(refined.q),
        target,
        motionkit.path.OrientationPolicy.FreeAboutTool),
        0,
        "smoothed free roll remains within task freedom",
        1e-6);
      if (i == 0) {
        for (j in 0...q.length) {
          near(refined.q[j],
            start[j],
            "refinement recovers pinned spin from actual FK",
            1e-6);
        }
      }
      for (j in 0...q.length) {
        check(Math.abs(refined.q[j] - previous[j]) < request.maxJump[j],
          "free-roll refinement stays continuous");
      }
      previous = refined.q;
    }
    var excluded = motionkit.robot.StructuredLadder.search(problem,
      null,
      0,
      (sample, candidate) -> sample == 1 ? Math.POSITIVE_INFINITY : 0.0);
    check(excluded.failedSample == 1 && excluded.failedDistance == request.distances[1] && excluded.diagnostic != null,
      "Haxe native ladder reports disabled-state disconnection at its sample distance");
    check(fixture.arm.numericSolveCount() == before, "native structured selection makes no numeric IK calls");
    var free = new motionkit.robot.CandidateProblem(fixture.arm,
      request,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 4, false));
    check(free.samples[0].candidates.length > 1, "free-start candidate problem retains the full first layer");
    var toolAxis = fixture.arm.tcpPose(start).transformVectorVec(new Vec3(0, 0, 1)).toArray();
    var coneRequest = new PathRequest([0.0],
      [solver.forward(start)],
      start,
      new IkTolerance(1e-6, 1e-6),
      [for (_ in start) 0.5],
      [for (_ in start) 1.0],
      1,
      [motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(toolAxis), 0.1)]);
    var coneProblem = new motionkit.robot.CandidateProblem(fixture.arm,
      coneRequest,
      new motionkit.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1));
    check(coneProblem.samples[0].candidates.length == 1,
      "pinned cone start preserves its exact spin beyond the orientation grid");
    for (joint in 0...6) {
      near(coneProblem.samples[0].candidates[0].q[joint],
        start[joint],
        "pinned cone start remains exact",
        1e-12);
    }
    problem.samples[1].candidates.truncate(0);
    var empty = motionkit.robot.StructuredLadder.search(problem);
    check(empty.failedSample == 1 && empty.diagnostic == "no candidates (unreachable or joint limits)",
      "Haxe native ladder distinguishes an empty candidate layer");

  }

  public function testRedundancySpline():Void {
    var knots = [0.0, 0.2, 0.7, 1.0],
      affine = new motionkit.robot.RedundancySpline(knots,
        [for (x in knots) 0.3 + 0.7 * x]);
    var periodic = new motionkit.robot.RedundancySpline(knots, [for (x in knots) {
      var angle = 3.0 + 0.4 * x;
      angle > Math.PI ? angle - 2 * Math.PI : angle;
    }], 2 * Math.PI);
    for (i in 0...101) {
      var x = i / 100.0, a = affine.evaluate(x), r = periodic.evaluate(x);
      near(a.value, 0.3 + 0.7 * x, "redundancy spline reproduces affine external motion", 1e-10);
      near(a.first, 0.7, "affine external derivative", 1e-10);
      near(a.second, 0, "affine external curvature", 1e-10);
      near(r.value, 3.0 + 0.4 * x, "period-aware roll stays continuous across its seam", 1e-10);
      near(r.first, 0.4, "period-aware roll derivative", 1e-10);
      near(r.second, 0, "period-aware roll curvature", 1e-10);
    }
    var nonlinear = new motionkit.robot.RedundancySpline(knots, [0.0, 0.4, -0.1, 0.2]);
    for (i in 0...knots.length) {
      near(nonlinear.evaluate(knots[i]).value,
        [0.0, 0.4, -0.1, 0.2][i],
        "spline interpolates each selected knot",
        1e-10);
    }
    for (i in 1...100) {
      var x = i / 100.0,
        step = 1e-5,
        at = nonlinear.evaluate(x),
        before = nonlinear.evaluate(x - step),
        after = nonlinear.evaluate(x + step);
      near(at.first,
        (after.value - before.value) / (2 * step),
        "spline first derivative matches finite differences",
        1e-6);
      near(at.second,
        (after.first - before.first) / (2 * step),
        "spline second derivative matches finite differences",
        0.002);
    }
    for (knot in [0.2, 0.7]) {
      var before = nonlinear.evaluate(knot - 1e-9), after = nonlinear.evaluate(knot + 1e-9);
      near(before.first, after.first, "redundancy spline is C1 at knots", 1e-6);
      near(before.second, after.second, "redundancy spline is C2 at knots", 1e-6);
    }
    var rejected = false;
    try new motionkit.robot.RedundancySpline([0.0, 0.0], [0.0, 1.0]) catch (_:Exception) rejected = true;
    check(rejected, "spline rejects coincident distances");
    rejected = false;
    try nonlinear.evaluate(-0.1) catch (_:Exception) rejected = true;
    check(rejected, "spline rejects extrapolation");
    rejected = false;
    try new motionkit.robot.RedundancySpline([-1e308, 1e308], [0.0, 0.0]) catch (_:Exception) rejected = true;
    check(rejected, "spline rejects an overflowing interval");
    var two = new motionkit.robot.RedundancySpline([0.0, 1.0], [0.2, 0.6]);
    near(two.evaluate(0.3).value, 0.32, "two-knot spline remains linear", 1e-12);
    near(two.evaluate(0.3).first, 0.4, "two-knot spline has the exact derivative", 1e-12);
    var drives = new motionkit.kinematics.PathDriveLimits([0.0004], [for (_ in knots) 0.01]);
    var pins = [
      motionkit.robot.ConstrainedRefinement.bound(0, [1.0], 0, 0),
      motionkit.robot.ConstrainedRefinement.bound(knots.length - 1, [1.0], 1, 1)
    ];
    // A weak pull to a kinked route and a strong one to the straight line.
    var kinked = [0.0, 0.4, 0.5, 1.0];
    var pulls = [
      for (i in 0...knots.length) motionkit.robot.ConstrainedRefinement.cost(i, [1.0],
        (kinked[i] + 10 * knots[i]) / 11, 11)
    ];
    var constrained = motionkit.robot.ConstrainedRefinement.fit(knots,
      [-0.1],
      [1.1],
      [0.03],
      [0.0004],
      drives,
      pins,
      pulls)[0];
    near(constrained.evaluate(0).value, 0, "QP keeps the start pin", 1e-7);
    near(constrained.evaluate(1).value, 1, "QP keeps the end pin", 1e-7);
    for (i in 1...100) {
      var x = i / 100.0, h = 1e-5, at = constrained.evaluate(x);
      var before = constrained.evaluate(x - h), after = constrained.evaluate(x + h);
      near(at.first, (after.value - before.value) / (2 * h), "QP first derivative matches finite differences", 1e-6);
      near(at.second, (after.first - before.first) / (2 * h), "QP second derivative matches finite differences", 0.002);
      check(Math.abs(at.first) * 0.01 <= 0.03 + 1e-8, "QP respects drive speed between knots");
      check(Math.abs(at.second) * 0.0001 <= 0.0004 + 1e-8, "QP respects drive acceleration between knots");
    }
    var corrected = new motionkit.robot.CubicRedundancyCurve([0.0, 1.0],
      [-1e-10, 1 + 1e-10],
      [1 + 2e-10, 1 + 2e-10],
      0,
      1);
    near(corrected.evaluate(0).value, 0, "QP tolerance normalization keeps the exact lower physical bound", 1e-15);
    near(corrected.evaluate(1).value, 1, "QP tolerance normalization keeps the exact upper physical bound", 1e-15);
    near(corrected.evaluate(0.4).first, 1, "affine QP normalization preserves consistent derivatives", 1e-12);
    var diagnosis = "";
    try motionkit.robot.ConstrainedRefinement.fit(knots,
      [-0.1],
      [1.1],
      [0.005],
      [0.0004],
      drives,
      pins,
      pulls) catch (error:Exception) diagnosis = '$error';
    check(diagnosis.contains("coordinate 0") && diagnosis.contains("sustainable feed"),
      "infeasible feed reports its binding coordinate and sustainable scale");

  }

  public function testOrientationLattice():Void {
    var rotation = Quat.fromAxisAngle(new Vec3(1, 2, 3).normalized(), 0.73);
    var target = new Transform3(0.4, -0.1, 0.8, rotation.x, rotation.y, rotation.z, rotation.w);
    var ownAxis = rotation.rotate(new Vec3(0, 0, 1)).toArray();
    var kept = motionkit.robot.OrientationLattice.sample(target,
      motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(ownAxis), 0.2),
      1,
      1,
      1);
    near(motionkit.path.PoseMath.angle(kept[0].pose, target),
      0,
      "cone centre preserves the target spin when its axis already matches",
      1e-7);
    var almostOpposite = rotation.rotate(new Vec3(1e-5, 0, -1).normalized()).toArray();
    var almostFlipped = motionkit.robot.OrientationLattice.centre(target,
      motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(almostOpposite), 0.0));
    near(motionkit.robot.ToolFreedom.orientationError(almostFlipped,
      target,
      motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(almostOpposite), 0.0)),
      0,
      "cone axis alignment remains accurate near the antipodal case",
      1e-7);
    var opposite = rotation.rotate(new Vec3(0, 0, -1)).toArray();
    var flipped = motionkit.robot.OrientationLattice.centre(target,
      motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(opposite), 0.2));
    near(motionkit.robot.ToolFreedom.orientationError(flipped,
      target,
      motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of(opposite), 0.2)),
      0,
      "cone centre handles the antipodal axis",
      1e-7);

    for (freedom in [
      motionkit.path.OrientationPolicy.Fixed,
      motionkit.path.OrientationPolicy.FreeAboutTool,
      motionkit.path.OrientationPolicy.Free,
      motionkit.path.OrientationPolicy.Cone(motionkit.path.Direction3.of([0.3, 0.4, 0.5]), 0.4)
    ]) {
      var cells = motionkit.robot.OrientationLattice.sample(target, freedom);
      var expected = switch freedom {
        case Fixed:
          1;
        case FreeAboutTool:
          12;
        default:
          300;
      };
      check(cells.length == expected, "native orientation lattice count matches policy");
      var repeated = motionkit.robot.OrientationLattice.sample(target, freedom);
      for (i in 0...cells.length) {
        near(motionkit.robot.ToolFreedom.orientationError(cells[i].pose, target, freedom),
          0,
          "native orientation lattice satisfies ToolFreedom",
          1e-7);
        near(motionkit.path.PoseMath.distance(cells[i].pose, target),
          0,
          "orientation lattice preserves position",
          1e-12);
        check(cells[i].roll == repeated[i].roll
          && cells[i].tilt == repeated[i].tilt && cells[i].azimuth == repeated[i].azimuth,
          "orientation lattice coordinates are deterministic");
        near(motionkit.path.PoseMath.angle(cells[i].pose, repeated[i].pose),
          0,
          "orientation lattice pose is deterministic",
          1e-7);
      }
      if (freedom == motionkit.path.OrientationPolicy.Free) {
        var axis = rotation.rotate(new Vec3(0, 0, 1)), oppositeFound = false;
        for (cell in cells) {
          var q = new Quat(cell.pose.qx, cell.pose.qy, cell.pose.qz, cell.pose.qw);
          if (q.rotate(new Vec3(0, 0, 1)).dot(axis) < -1 + 1e-10) oppositeFound = true;
        }
        check(oppositeFound, "full-free orientation samples include the opposite tool axis");
      }
    }
  }
}

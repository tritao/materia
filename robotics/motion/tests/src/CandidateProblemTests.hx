import RobotKitRuntime;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.PathRequest;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StartTolerances;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.JointType;
import materia.robot.testing.CollisionFixture;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Candidate selection along a path, with its redundancy spline and orientation lattice. */
class CandidateProblemTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testCandidateProblem():Void {
    final fixture = buildContractArmFixture();
    final solver = ManipulatorKinematics(fixture.arm);
    final start = [0.2, -0.8, 0.6, -0.4, 0.5, 0.3];
    final end = start.copy();
    end[0] += 0.03;
    final request = PathRequest([0.0, 0.04],
      [solver.forward(start), solver.forward(end)],
      start,
      IkTolerance(1e-6, 1e-6),
      [for (_ in start) 0.5],
      [for (_ in start) 1.0],
      {maxCandidates: 1});
    final before = fixture.arm.numericSolveCount();
    final problem = materia.motion.robot.CandidateProblem(fixture.arm, request);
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
    final repeated = materia.motion.robot.CandidateProblem(fixture.arm, request);
    for (sample in 0...2) {
      check(problem.samples[sample].candidates.length == repeated.samples[sample].candidates.length,
        "candidate problem counts are deterministic");
      for (i in 0...problem.samples[sample].candidates.length) {
        final candidate = problem.samples[sample].candidates[i];
        final again = repeated.samples[sample].candidates[i];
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
        final expectedLabel = materia.motion.kinematics.SixAxisConfiguration.of("EAIK", candidate.branch, candidate.q);
        check(expectedLabel.accepts(candidate.configuration),
          "deferred labels preserve native branches and physical turns");
      }
    }
    check(fixture.arm.numericSolveCount() == before,
      "native PathRequest candidate construction makes no numeric IK calls");
    final selected = materia.motion.robot.StructuredLadder.search(problem);
    check(selected.diagnostic == null && selected.candidates.length == 2,
      "Haxe structured ladder selects a complete native route");
    final selectedAgain = materia.motion.robot.StructuredLadder.search(problem);
    final shiftedSpinTargets = [for (p in request.poses) {
      final rotation = Quat(p.qx, p.qy, p.qz, p.qw).multiply(Quat.fromAxisAngle(Vec3(0, 0, 1), Math.PI));
      Transform3(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w);
    }];
    final shiftedSpinProblem = materia.motion.robot.CandidateProblem(fixture.arm,
      PathRequest(request.distances,
      shiftedSpinTargets,
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      {maxCandidates: 32, freedoms: [OrientationPolicy.FreeAboutTool, OrientationPolicy.FreeAboutTool]}),
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 2, 4),
      true);
    check(shiftedSpinProblem.samples[0].candidates[0].roll == 2,
      "pinned free-spin metadata describes its actual orientation in the authored lattice");
    solver.preferredPosture = start.copy();
    solver.preferTargetOrientation = true;
    final cellPreferences = materia.motion.robot.JointPathPreferences(solver);
    final cachedCost = cellPreferences.forProblem(fixture.arm, shiftedSpinProblem);
    for (sample in 0
      ...shiftedSpinProblem.samples.length) {
      for (candidate in shiftedSpinProblem.samples[sample].candidates) {
        near(cachedCost(sample, candidate),
          materia.motion.robot.JointPathPreferences.sampleWeight(shiftedSpinProblem.request.distances, sample)
          * cellPreferences.cost(fixture.arm, shiftedSpinProblem.request.poses[sample], candidate.q),
          "analytic cell preference matches per-state FK across branches and turns",
          1e-8);
      }
    }
    final referenceCost = materia.motion.robot.StructuredLadder.search(shiftedSpinProblem,
      null,
      0,
      (sample,
      candidate) -> materia.motion.robot.JointPathPreferences.sampleWeight(shiftedSpinProblem.request.distances,
      sample) * cellPreferences.cost(fixture.arm, shiftedSpinProblem.request.poses[sample], candidate.q));
    final cachedSelection = materia.motion.robot.StructuredLadder.search(shiftedSpinProblem, null, 0, cachedCost);
    check(referenceCost.diagnostic == cachedSelection.diagnostic, "orientation cell cache preserves reachability");
    near(referenceCost.cost, cachedSelection.cost, "orientation cell cache preserves route cost", 1e-8);
    solver.preferredPosture = null;
    solver.preferTargetOrientation = false;
    check(materia.motion.robot.StructuredLadder.search(shiftedSpinProblem).diagnostic == null,
      "a shifted authored spin cannot disconnect a reachable pinned continuation");
    final freeOrientationPath = PosePath("task",
      [PoseLine(PoseWaypoint(request.poses[0], 1e-6, 1e-6),
      PoseWaypoint(request.poses[1], 1e-6, 1e-6),
      OrientationPolicy.Free,
      0.1,
      0.1)]);
    final freeOrientationDistances = [for (i in 0...3) freeOrientationPath.length() * i / 2];
    final freeOrientationRequest = PathRequest(freeOrientationDistances,
      [for (s in freeOrientationDistances) freeOrientationPath.poseAt(s)],
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      {maxCandidates: 32, freedoms: [for (_ in freeOrientationDistances) OrientationPolicy.Free]});
    final freeBefore = fixture.arm.numericSolveCount();
    final freeOrientationCurve = materia.motion.robot.StructuredJointPathPlanner(fixture.arm,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 2, 4)).plan(freeOrientationPath,
      freeOrientationRequest);
    check(fixture.arm.numericSolveCount() == freeBefore, "UR full-free structured refinement needs no numeric pose IK");
    for (i in 0...freeOrientationCurve.q.length) {
      near(materia.motion.path.PoseMath.distance(solver.forward(freeOrientationCurve.q[i]),
        freeOrientationRequest.poses[i]),
        0,
        "full-free serial refinement retains its hard position task",
        1e-6);
    }
    final freeCompiler = ProgramCompiler(solver,
      ValidationLimits(6, Int64.ofInt(1), Int64.ofInt(0)),
      "task",
      {
        maxVelocity: [for (_ in start) 1.0],
        maxAcceleration: [for (_ in start) 2.0],
        maxJerk: [for (_ in start) 20.0],
        jerkProvenance: [for (_ in start) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(6, 0.01, 0.01, 0.01)
      },
      {
        cartesianResolution: 0.01,
        maxJointJump: 0.5,
        positionTolerance: 1e-4,
        orientationTolerance: 1e-4,
        ikTolerance: request.tolerance,
        jointPathPlanner: materia.motion.robot.StructuredJointPathPlanner(fixture.arm,
          materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 2, 4))
      });
    final freeCompiled =
      freeCompiler.compile(MotionProgram([MotionOp.FollowPath(freeOrientationPath, "task", 0.1, [])]),
      start,
      Int64.ofInt(810));
    {
      defer freeCompiled.dispose();
      check(freeCompiled.blocks[0].plans.length > 0, "full-free serial path reaches native validated timing");
      final nativePath = freeCompiled.blocks[0].plans[0];
      for (j in 0...start.length) {
        near(nativePath.evaluate(0).positions[j],
          start[j],
          "compiled full-free path preserves the pinned configuration",
          1e-12);
      }
    }
    final flippedFreeWaypoints = [for (p in request.poses) {
      final rotation = Quat(p.qx, p.qy, p.qz, p.qw).multiply(Quat.fromAxisAngle(Vec3(1, 0, 0), Math.PI));
      PoseWaypoint(Transform3(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w), 1e-6,
        1e-6);
    }];
    final flippedFreePath = PosePath("task",
      [PoseLine(flippedFreeWaypoints[0], flippedFreeWaypoints[1], OrientationPolicy.Free, 0.1, 0.1)]);
    final flippedFreeRequest = PathRequest(freeOrientationDistances,
      [for (s in freeOrientationDistances) flippedFreePath.poseAt(s)],
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      {maxCandidates: 32, freedoms: [for (_ in freeOrientationDistances) OrientationPolicy.Free]});
    final flippedFreeProblem = materia.motion.robot.CandidateProblem(fixture.arm,
      flippedFreeRequest,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 2, 4),
      true);
    final flippedRefiner = materia.motion.robot.AnalyticPathRefiner(fixture.arm,
      flippedFreeProblem,
      materia.motion.robot.StructuredLadder.search(flippedFreeProblem));
    final flippedTask = materia.motion.robot.PosePathRefinement(flippedFreePath).at;
    // The planner de-quantizes its selection before refining; do the same.
    flippedRefiner.constrain([for (s in freeOrientationDistances) flippedTask(s)],
      [{first: 0, last: freeOrientationDistances.length - 1}]);
    final flippedCurve = flippedRefiner.refinePath(freeOrientationDistances, flippedTask);
    for (i in 0...flippedCurve.q.length) {
      near(materia.motion.path.PoseMath.distance(solver.forward(flippedCurve.q[i]),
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
    final freeMotion = flippedRefiner.orientationMotion(freeOrientationDistances[1],
      flippedFreeRequest.poses[1],
      OrientationPolicy.Free,
      [0.0, 0.0, 0.0],
      [0.0, 0.0, 0.0]);
    final authoredMotion = flippedRefiner.orientationMotion(freeOrientationDistances[1],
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
    final flippedCompiled =
      freeCompiler.compile(MotionProgram([MotionOp.FollowPath(flippedFreePath, "task", 0.1, [])]),
      start,
      Int64.ofInt(820));
    {
      defer flippedCompiled.dispose();
      check(flippedCompiled.blocks[0].plans.length > 0,
        "antipodal authored free orientation passes final native and task-space checks");
    }
    final bounded = materia.motion.robot.CandidateProblem(fixture.arm, request);
    final unboundedCount = bounded.samples[1].candidates.length;
    bounded.pruneUnreachableBounds();
    check(bounded.samples[1].candidates.length < unboundedCount,
      "forward jump bounds remove unreachable periodic lifts");
    final boundedRoute = materia.motion.robot.StructuredLadder.search(bounded);
    final constructedBounded = materia.motion.robot.CandidateProblem(fixture.arm, request, null, true);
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
    final serialSampler = materia.motion.robot.SerialCandidateSampler(fixture.arm);
    final boundedSamples = serialSampler.sample(solver.forward(end),
      start,
      materia.motion.path.OrientationPolicy.Fixed,
      [],
      {
        rollCount: 1,
        tiltRings: 1,
        azimuthCount: 1,
        maxJump: request.maxJump
      });
    final allSamples = serialSampler.sample(solver.forward(end),
      start,
      materia.motion.path.OrientationPolicy.Fixed,
      [],
      {rollCount: 1, tiltRings: 1, azimuthCount: 1});
    final feasible = [for (candidate in allSamples) {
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
    final coarseSelected = materia.motion.robot.StructuredLadder.search(problem,
      null,
      0,
      null,
      materia.motion.robot.StructuredLadder.CoarseSearchOptions(1, 1, 24, 0));
    check(coarseSelected.diagnostic == null && coarseSelected.candidates.length == selected.candidates.length,
      "Haxe coarse ladder selects a complete path");
    near(coarseSelected.cost, selected.cost, "full-corridor coarse route agrees with exact native search", 1e-12);
    near(selected.cost, selectedAgain.cost, "structured native route cost is deterministic", 1e-12);
    for (sample in 0...2) {
      final actual = solver.forward(selected.candidates[sample].q);
      near(materia.motion.path.PoseMath.distance(actual, request.poses[sample]),
        0,
        "selected native route retains task position",
        1e-6);
      near(materia.motion.path.PoseMath.angle(actual, request.poses[sample]),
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
    final collisionRoute = materia.motion.robot.LazyCollisionLadder.selectWithChecks(problem, q -> {
      collisionChecks++;
      return null;
    });
    near(collisionRoute.cost, selected.cost, "clear route retains native ladder cost", 1e-12);
    check(collisionChecks == problem.samples.length, "lazy collision checks only selected samples");
    final unreachableExitProblem = materia.motion.robot.CandidateProblem(fixture.arm, request);
    unreachableExitProblem.samples[1].candidates.truncate(0);
    var unreachableChecks = 0;
    final unreachableExit = materia.motion.robot.LazyCollisionLadder.selectWithChecks(unreachableExitProblem,
      q -> {
        unreachableChecks++;
        return null;
      }, 8, {exitCheck: q -> {
        unreachableChecks++;
        return null;
      }
    });
    check(unreachableExit.diagnostic != null
      && unreachableExit.failedSample == 1 && unreachableExit.candidates.length == 0 && unreachableChecks == 0,
      "an unreachable route retains its ladder diagnostic when an exit check is configured");
    throws(() -> materia.motion.robot.LazyCollisionLadder.selectWithChecks(problem,
      q -> ({a: "arm", b: "fixture", distance: 0.0, required: 0.01})),
      "impossible pinned start reports collision blockage");
    throws(() -> materia.motion.robot.LazyCollisionLadder.selectWithChecks(problem,
      q -> null,
      8,
      {sweep: (from, to) -> ({a: "tool", b: "post", distance: 0.0, required: 0.01})}),
      "sweep blockage cannot return a clear route");
    final rerouteRequest = PathRequest(request.distances,
      request.poses,
      start,
      request.tolerance,
      [for (_ in start) 10.0],
      request.velocity);
    final rerouteProblem = materia.motion.robot.CandidateProblem(fixture.arm, rerouteRequest);
    final initialRoute = materia.motion.robot.StructuredLadder.search(rerouteProblem);
    final freeStarts = materia.motion.robot.CandidateProblem(fixture.arm,
      rerouteRequest,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(12, 3, 8, false));
    final entries = materia.motion.robot.StructuredLadder.kBestStarts(freeStarts, 3);
    check(entries.length == 3, "free start retains three complete alternative entries");
    near(entries[0].cost,
      materia.motion.robot.StructuredLadder.search(freeStarts).cost,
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
    final secondEntry = materia.motion.robot.LazyCollisionLadder.selectWithChecks(freeStarts,
      q -> null, 2, {entrySweep: (from, to) -> {
        entryChecks++;
        return to == entries[0].candidates[0].q ? {
          a: "tool", b: "entry-post", distance: 0.0, required: 0.01
        }
          : null;
      }
    });
    check(secondEntry.candidates[0] == entries[1].candidates[0] && entryChecks == 2,
      "blocked first entry falls back to the second complete route");
    var impossibleEntry = "";
    try materia.motion.robot.LazyCollisionLadder.selectWithChecks(freeStarts,
      q -> null,
      2,
      {entrySweep: (from, to) -> ({a: "tool", b: "entry-post", distance: 0.0, required: 0.01})}) catch (error:Exception)
      impossibleEntry = '$error';
    check(impossibleEntry.contains("entry-post") && impossibleEntry.contains("sample 0"),
      "blocked entries report the physical pair and start sample within the retry budget");
    check(materia.motion.robot.StructuredLadder.kBestStarts(problem, 3).length == 1,
      "a pinned start produces one entry alternative");

    final preference = (sample:Int,
      candidate:materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> (sample == 1
      && candidate == initialRoute.candidates[1]) ? 1000.0 : 0.0;
    final preferredRoute = materia.motion.robot.StructuredLadder.search(rerouteProblem, null, 0, preference);
    final preferredClearRoute = materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null,
      2,
      {stateCost: preference});
    check(preferredClearRoute.candidates[1] == preferredRoute.candidates[1]
      && preferredClearRoute.candidates[1] != initialRoute.candidates[1],
      "lazy clearance retains process state preferences");
    near(preferredClearRoute.cost, preferredRoute.cost, "lazy clearance retains preference cost", 1e-12);
    final preferredRetry = materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> q == preferredRoute.candidates[1].q ? {
        a: "tool", b: "post", distance: 0.0, required: 0.01
      }
      : null, 2, {stateCost: preference});
    check(preferredRetry.candidates[1] != preferredRoute.candidates[1]
      && preferredRetry.candidates[1] != initialRoute.candidates[1],
      "collision retries retain process preferences while excluding blocked states");
    final motionWeights = [0.1, 0.2, 0.3, 2.0, 3.0, 4.0];
    final weightedRoute = materia.motion.robot.StructuredLadder.search(rerouteProblem, motionWeights, 0.5, preference);
    final weightedClear = materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null,
      2,
      {stateCost: preference, weights: motionWeights, rollWeight: 0.5});
    near(weightedClear.cost, weightedRoute.cost, "lazy clearance retains weighted motion and preference costs", 1e-12);
    check(weightedClear.candidates[1] == weightedRoute.candidates[1],
      "lazy clearance retains the weighted winning route");
    var weightedChecks = 0;
    final weightedRetry = materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem, q -> {
      weightedChecks++;
      return q == weightedRoute.candidates[1].q ? {
        a: "tool", b: "weighted-post", distance: 0.0, required: 0.01
      }
        : null;
    }, 2, {stateCost: preference, weights: motionWeights, rollWeight: 0.5});
    check(weightedRetry.candidates[1] != weightedRoute.candidates[1] && weightedChecks == 4,
      "weighted collision search retries within the same round bound");
    throws(() -> materia.motion.robot.StructuredJointPathPlanner(fixture.arm, null, null, null, {weights: [1.0]}),
      "planner rejects a mismatched motion weight vector");
    throws(() -> materia.motion.robot.StructuredJointPathPlanner(fixture.arm, null, null, null, {rollWeight: -1.0}),
      "planner rejects a negative roll-change cost");
    var exitChecks = 0;
    final clearExit = materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null, 2, {exitCheck: q -> {
        exitChecks++;
        return q == initialRoute.candidates[1].q ? {
          a: "tool", b: "retreat-post", distance: 0.0, required: 0.01
        }
          : null;
      }
    });
    check(exitChecks == 2 && clearExit.candidates[1] != initialRoute.candidates[1],
      "blocked retreat retries an alternative complete route");
    var impossibleExit = "";
    try materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null,
      2,
      {exitCheck: q -> ({a: "tool", b: "retreat-post", distance: 0.0, required: 0.01})}) catch (error:Exception)
      impossibleExit =
      '$error';
    check(impossibleExit.contains("retreat-post") && impossibleExit.contains("sample 1"),
      "impossible retreat identifies the blocking pair and final sample within the shared budget");
    final blockedEndpoint = initialRoute.candidates[1].q;
    var rerouteChecks = 0;
    final rerouted = materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem, q -> {
      rerouteChecks++;
      return q == blockedEndpoint ? {
        a: "wrist", b: "obstacle", distance: 0.0, required: 0.01
      }
        : null;
    }, 2);
    check(rerouted.diagnostic == null && rerouted.candidates[1].q != blockedEndpoint,
      "lazy collision retries select a different legal candidate");
    check(rerouteChecks == 4, "one rejected sample causes exactly two bounded search rounds");
    near(materia.motion.path.PoseMath.distance(solver.forward(rerouted.candidates[1].q), request.poses[1]),
      0,
      "collision rerouting retains the geometric task",
      1e-6);
    throws(() -> materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem, q -> q == blockedEndpoint ? {
      a: "wrist", b: "obstacle", distance: 0.0, required: 0.01
    }
      : null, 1), "collision retry budget is enforced before accepting an unchecked alternate");
    var sweepChecks = 0;
    final sweepRoute = materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null, 2, {sweep: (from, to) -> {
        sweepChecks++;
        return to == blockedEndpoint ? {
          a: "tool", b: "post", distance: 0.0, required: 0.01
        }
          : null;
      }
    });
    check(sweepRoute.candidates[1].q != blockedEndpoint && sweepChecks == 2,
      "lazy sweep exclusions reroute the blocked transition in two rounds");
    final blockedEdge = materia.motion.robot.StructuredLadder.BlockedLadderEdge(1,
      rerouteProblem.samples[0].candidates.indexOf(initialRoute.candidates[0]),
      rerouteProblem.samples[1].candidates.indexOf(initialRoute.candidates[1]));
    final filteredRoute = materia.motion.robot.StructuredLadder.search(rerouteProblem, null, 0, null, null,
      [blockedEdge]);
    check(filteredRoute.diagnostic == null && filteredRoute.candidates[1].q != blockedEndpoint,
      "Haxe edge records reach filtered native search");
    throws(() -> materia.motion.robot.StructuredLadder.search(rerouteProblem,
      null,
      0,
      null,
      null,
      [materia.motion.robot.StructuredLadder.BlockedLadderEdge(0, 0, 0)]),
      "Haxe rejects a nonadjacent blocked edge");
    var refinementChecks = 0;
    final refinedReroute = materia.motion.robot.LazyCollisionLadder.selectWithChecks(rerouteProblem,
      q -> null, 2, {refinedCheck: route -> {
        refinementChecks++;
        return route.candidates[1].q == blockedEndpoint ? materia.motion.robot.LazyCollisionLadder.RefinedCollision(1,
          true,
          {a: "refined-tool", b: "post", distance: 0.0, required: 0.01}) : null;
      }
    });
    check(refinementChecks == 2 && refinedReroute.candidates[1].q != blockedEndpoint,
      "refined sweep failure reroutes within the shared collision budget");
    final originalRoute = materia.motion.robot.StructuredLadder.search(rerouteProblem);
    check(originalRoute.candidates[1].q == blockedEndpoint,
      "lazy collision filtering leaves the source candidate problem unchanged");
    final refiner = materia.motion.robot.AnalyticPathRefiner(fixture.arm, problem, selected);
    var previous = start.copy();
    for (i in 0...11) {
      final q = start.copy();
      q[0] += 0.003 * i;
      final target = solver.forward(q);
      final refined = refiner.sample(0.004 * i, target, materia.motion.path.OrientationPolicy.Fixed, previous);
      check(refined.branch == selected.candidates[0].branch, "refinement retains the selected geometric branch");
      near(materia.motion.path.PoseMath.distance(solver.forward(refined.q), target),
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
    final h = 1e-4;
    final at = start.copy();
    final minus = start.copy();
    final plus = start.copy();
    at[0] += 0.015;
    minus[0] += 0.015 - 0.75 * h;
    plus[0] += 0.015 + 0.75 * h;
    final pa = solver.forward(at);
    final pm = solver.forward(minus);
    final pp = solver.forward(plus);
    final relative = Quat(pp.qx, pp.qy, pp.qz, pp.qw).multiply(Quat(pm.qx, pm.qy, pm.qz, pm.qw).conjugate());
    final length = Math.sqrt(relative.x * relative.x + relative.y * relative.y + relative.z * relative.z);
    final angularScale = 2 * Math.atan2(length, relative.w) / (2 * h * length);
    final taskFirst = [
      (pp.x - pm.x) / (2 * h),
      (pp.y - pm.y) / (2 * h),
      (pp.z - pm.z) / (2 * h),
      relative.x * angularScale,
      relative.y * angularScale,
      relative.z * angularScale
    ];
    final taskSecond = [
      (pp.x - 2 * pa.x + pm.x) / (h * h),
      (pp.y - 2 * pa.y + pm.y) / (h * h),
      (pp.z - 2 * pa.z + pm.z) / (h * h),
      0.0,
      0.0,
      0.0
    ];
    final derivatives = refiner.refinedDerivatives(0.02,
      at,
      pa,
      materia.motion.path.OrientationPolicy.Fixed,
      taskFirst,
      taskSecond);
    for (j in 0...at.length) {
      near(derivatives.first[j], j == 0 ? 0.75 : 0, "differential rates match the independently sampled FK path", 1e-5);
      near(derivatives.second[j], 0, "differential acceleration cancels Jacobian variation", 1e-4);
    }
    final refinedPath = refiner.refinePath([for (i in 0...21) 0.002 * i], (distance) -> {
      final q = start.copy();
      q[0] += 0.75 * distance;
      final p = solver.forward(q);
      return materia.motion.robot.AnalyticPathRefiner.RefinementTarget(p,
        materia.motion.path.OrientationPolicy.Fixed,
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
    final globalTask = (distance:Float) -> {
      final q = start.copy();
      q[0] += 0.75 * distance;
      final p = solver.forward(q);
      return materia.motion.robot.AnalyticPathRefiner.RefinementTarget(p,
        OrientationPolicy.Fixed,
        [-0.75 * p.y, 0.75 * p.x, 0.0, 0.0, 0.0, 0.75],
        [-0.5625 * p.x, -0.5625 * p.y, 0.0, 0.0, 0.0, 0.0]);
    };
    final sectionProblem = materia.motion.robot.CandidateProblem(fixture.arm,
      PathRequest([0.0, 0.02, 0.04],
      [for (s in [0.0, 0.02, 0.04]) globalTask(s).pose],
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      {maxCandidates: 32, freedoms: [OrientationPolicy.Fixed, OrientationPolicy.Fixed, OrientationPolicy.Fixed]}),
      null,
      true);
    final sectionSelection = materia.motion.robot.StructuredLadder.search(sectionProblem);
    final sectionRefiner = materia.motion.robot.AnalyticPathRefiner(fixture.arm, sectionProblem, sectionSelection);
    final firstSection = sectionRefiner.refineSection(refinedPath.s.slice(0, 11), globalTask);
    final secondSection = sectionRefiner.refineSection(refinedPath.s.slice(10), globalTask);
    for (section in [firstSection, secondSection]) {
      for (i in 0...section.s.length) {
        final globalIndex = Math.round(section.s[i] / 0.002);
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
    final reversalProblem = materia.motion.robot.CandidateProblem(fixture.arm,
      PathRequest([0.0, 0.02, 0.04],
      [globalTask(0).pose, globalTask(0.02).pose, globalTask(0).pose],
      start,
      request.tolerance,
      request.maxJump,
      request.velocity,
      {maxCandidates: 32, freedoms: [OrientationPolicy.Fixed, OrientationPolicy.Fixed, OrientationPolicy.Fixed]}),
      null,
      true);
    final reversalRefiner = materia.motion.robot.AnalyticPathRefiner(fixture.arm,
      reversalProblem,
      materia.motion.robot.StructuredLadder.search(reversalProblem));
    final arrivingSection = reversalRefiner.refineSection([0.0, 0.01, 0.02], globalTask);
    final departingSection = reversalRefiner.refineSection([0.02,
      0.03, 0.04], distance -> {
        final task = globalTask(0.04 - distance);
        return materia.motion.robot.AnalyticPathRefiner.RefinementTarget(task.pose,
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
    final timed = ToppraPathTiming().time(refinedPath,
      PathTimingLimits([for (_ in start) 1.0], [for (_ in start) 2.0]));
    try {
      final duration = timed.trajectory.durationSeconds();
      check(duration > 0 && Math.isFinite(duration), "refined path succeeds in one TOPP-RA timing pass");
      near(timed.distanceToTime(0.04), duration, "refined path end maps to timing end", 1e-6);
      for (i in 0...101) {
        final state = timed.trajectory.evaluate(duration * i / 100);
        for (j in 0...start.length) {
          check(Math.abs(state.velocities[j]) <= 1.00001, "timed refinement respects joint speed");
          check(Math.abs(state.accelerations[j]) <= 2.00001, "timed refinement respects joint acceleration");
        }
      }
      final exactLimits = ValidationLimits(start.length, Int64.ofInt(0), Int64.ofInt(0));
      for (j in 0...start.length) {
        final bound = fixture.arm.group.limitsOf(j);
        exactLimits.position(j, bound.lower, bound.upper);
        exactLimits.velocity(j, 1.00001);
        exactLimits.acceleration(j, 2.00001);
      }
      check(!timed.trajectory.validate(exactLimits).hasFailure(),
        "native extrema validation proves refined trajectory bounds");
      final finalState = timed.trajectory.evaluate(duration);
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
    final nativeCompileBefore = fixture.arm.numericSolveCount();
    final serialLimits = ValidationLimits(start.length, Int64.ofInt(1), Int64.ofInt(0));
    final serialCompiler = ProgramCompiler(solver,
      serialLimits,
      "task",
      {
        maxVelocity: [for (_ in start) 1.0],
        maxAcceleration: [for (_ in start) 2.0],
        maxJerk: [for (_ in start) 20.0],
        jerkProvenance: [for (_ in start) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(start.length, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.005,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02
      });
    check((serialCompiler.jointPathPlanner is materia.motion.robot.StructuredJointPathPlanner),
      "standalone UR adapter defaults to structured planning");
    final savedPosture = start.copy();
    solver.preferredPosture = savedPosture;
    final snapshot = materia.motion.robot.JointPathPreferences(solver);
    near(snapshot.cost(fixture.arm, request.poses[0], start), 0, "preferred posture has zero state cost", 1e-12);
    savedPosture[0] += 1;
    near(snapshot.cost(fixture.arm, request.poses[0], start), 0, "request preferences copy mutable posture", 1e-12);
    final updatedSnapshot = materia.motion.robot.JointPathPreferences(solver);
    near(updatedSnapshot.cost(fixture.arm, request.poses[0], start), 1, "new request sees updated preferences", 1e-12);
    final preferenceWorker = cast(solver.fork(), ManipulatorKinematics);
    savedPosture[0] += 1;
    near(materia.motion.robot.JointPathPreferences(preferenceWorker).cost(fixture.arm, request.poses[0], start),
      1,
      "worker preferences remain independent of caller mutation",
      1e-12);
    solver.preferredPosture = [0.0];
    throws(() -> materia.motion.robot.JointPathPreferences(solver),
      "structured posture preferences reject incomplete joint vectors");
    solver.preferredPosture = start.copy();
    solver.preferredPosture[0] = Math.NaN;
    throws(() -> materia.motion.robot.JointPathPreferences(solver),
      "structured posture preferences reject nonfinite joints");
    solver.preferredPosture = null;
    // Limit clearance: only a shortfall costs, at the clearance weight per unit squared.
    final lower = fixture.arm.group.limitsOf(0).lower;
    final clearance = [for (_ in start) 0.0];
    clearance[0] = 0.5;
    solver.limitClearance = clearance;
    final cleared = materia.motion.robot.JointPathPreferences(solver);
    final inside = start.copy();
    final outside = start.copy();
    inside[0] = lower + 0.2;
    outside[0] = lower + 0.6;
    final base = materia.motion.robot.JointPathPreferences(ManipulatorKinematics(fixture.arm, 1e-8));
    near(cleared.cost(fixture.arm, request.poses[0], outside),
      base.cost(fixture.arm, request.poses[0], outside),
      "a met limit clearance costs nothing",
      1e-12);
    near(cleared.cost(fixture.arm, request.poses[0], inside) - base.cost(fixture.arm, request.poses[0], inside),
      materia.motion.robot.JointPathPreferences.CLEARANCE * 0.3 * 0.3,
      "a clearance shortfall costs its square at the clearance weight",
      1e-12);
    final starts = cleared.armClearance(0);
    check(starts != null && Math.abs(starts.lower - (lower + 0.5)) < 1e-12,
      "the refinement sees where the clearance starts");
    check(cleared.armClearance(1) == null, "a joint without clearance has none");
    clearance[1] = -1;
    throws(() -> materia.motion.robot.JointPathPreferences(solver), "limit clearance rejects negative values");
    solver.limitClearance = null;
    solver.preferredOrientation = solver.forward(start);
    final orientationSnapshot = materia.motion.robot.JointPathPreferences(solver);
    solver.preferredOrientation = null;
    near(orientationSnapshot.cost(fixture.arm, request.poses[1], start),
      0,
      "explicit orientation preference overrides authored rotation",
      1e-12);
    solver.preferTargetOrientation = true;
    final targetSnapshot = materia.motion.robot.JointPathPreferences(solver);
    check(targetSnapshot.cost(fixture.arm, request.poses[1], start) > 0,
      "authored target orientation supplies a soft state cost");
    solver.preferTargetOrientation = false;
    final serialProgram = MotionProgram([MotionOp.MoveL(solver.forward(end), "task", 0.1, Blend.ExactStop)]);
    final serialCompiled = serialCompiler.compile(serialProgram, start, Int64.ofInt(920));
    check(serialCompiled.blocks[0].plans.length == 1,
      "UR MoveL compiles through structured selection and differential refinement");
    serialCompiled.dispose();
    check(fixture.arm.numericSolveCount() == nativeCompileBefore, "structured UR compilation uses no numeric pose IK");
    final serialWorker = serialCompiler.forWorker();
    final serialWorkerPlan = serialWorker.compile(serialProgram, start, Int64.ofInt(921));
    check(serialWorkerPlan.blocks[0].plans.length == 1, "UR worker compiles through independent structured planning");
    serialWorkerPlan.dispose();
    final entryPlanner = materia.motion.robot.StructuredJointPathPlanner(fixture.arm,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(12, 3, 8, false),
      null,
      CollisionFixture(fixture.arm, start).clearance());
    final entryCompiler = ProgramCompiler(solver,
      serialLimits,
      "task",
      {
        maxVelocity: [for (_ in start) 1.0],
        maxAcceleration: [for (_ in start) 2.0],
        maxJerk: [for (_ in start) 20.0],
        jerkProvenance: [for (_ in start) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(start.length, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.005,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02,
        jointPathPlanner: entryPlanner
      });
    final entryPath = PosePath("task",
      [PoseLine(PoseWaypoint(solver.forward(start), 0.005, 0.02),
      PoseWaypoint(solver.forward(end), 0.005, 0.02),
      OrientationPolicy.Interpolated,
      0.1,
      0.1)]);
    final current = start.copy();
    current[0] -= 0.02;
    final entryProgram = MotionProgram([
      MotionOp.SetOutput("process-ready", materia.motion.event.EventValue.Digital(true)),
      MotionOp.FollowPath(entryPath,
        "task",
        0.1,
        [PathEvent(0.0, "process-on", materia.motion.event.EventValue.Digital(true))])
    ]);
    final entryCompiled = entryCompiler.compile(entryProgram, current, Int64.ofInt(924));
    final entryBlock = entryCompiled.blocks[0];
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
    final entered = entryCompiler.compile(entryProgram, start, Int64.ofInt(926));
    check(entered.blocks[0].plans.length == 1, "an already selected start omits zero-length entry motion");
    entered.dispose();
    final retreatPlanner = materia.motion.robot.StructuredJointPathPlanner(fixture.arm,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(12, 3, 8, false),
      null,
      CollisionFixture(fixture.arm, start).clearance(),
      {retreat: current});
    final retreatCompiler = ProgramCompiler(solver,
      serialLimits,
      "task",
      {
        maxVelocity: [for (_ in start) 1.0],
        maxAcceleration: [for (_ in start) 2.0],
        maxJerk: [for (_ in start) 20.0],
        jerkProvenance: [for (_ in start) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(start.length, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.005,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02,
        jointPathPlanner: retreatPlanner
      });
    final retreated = retreatCompiler.compile(entryProgram, current, Int64.ofInt(930));
    check(retreated.blocks[0].plans.length == 3, "free path emits entry, process and safe retreat motions");
    final retreatPlan = retreated.blocks[0].plans[2];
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
    final copiedRetreat = retreatPlanner.retreatTarget();
    if (copiedRetreat == null) throw "retreat target was lost";
    copiedRetreat[0] += 0.1;
    final retainedRetreat = retreatPlanner.retreatTarget();
    if (retainedRetreat == null) throw "retreat target was lost";
    near(retainedRetreat[0], current[0], "retreat target is protected from caller mutation");
    final coneStartPose = solver.forward(start);
    final coneEndPose = solver.forward(end);
    final coneAxis = fixture.arm.tcpPose(start).transformVectorVec(Vec3(0, 0, 1)).toArray();
    final authoredCone = PosePath("task",
      [PoseLine(PoseWaypoint(coneStartPose, 1e-6, 1e-6),
      PoseWaypoint(coneEndPose, 1e-6, 1e-6),
      materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(coneAxis), 0.1),
      0.1,
      0.1)]);
    final coneCompiler = ProgramCompiler(solver,
      serialLimits,
      "task",
      {
        maxVelocity: [for (_ in start) 1.0],
        maxAcceleration: [for (_ in start) 2.0],
        maxJerk: [for (_ in start) 20.0],
        jerkProvenance: [for (_ in start) "KinematicsTests explicit scenario jerk input"],
        startTolerances: StartTolerances.uniform(start.length, 0.02, 0.02, 0.02)
      },
      {
        cartesianResolution: 0.005,
        maxJointJump: 0.5,
        positionTolerance: 0.005,
        orientationTolerance: 0.02,
        jointPathPlanner: materia.motion.robot.StructuredJointPathPlanner(fixture.arm,
          materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 4))
      });
    final coneCompiled = coneCompiler.compile(MotionProgram([MotionOp.FollowPath(authoredCone, "task", 0.1, [])]),
      start,
      Int64.ofInt(922));
    check(coneCompiled.blocks[0].plans.length == 1,
      "UR cone path compiles through projected-centre refinement and timing");
    coneCompiled.dispose();
    check(fixture.arm.numericSolveCount() == nativeCompileBefore,
      "structured cone compilation uses no numeric pose IK");
    function cornerQ(distance:Float):Array<Float> {
      final q = start.copy();
      q[0] += 0.75 * distance - 0.1 * 0.02 * 0.02 + (distance < 0.02 ? 0.1 * (distance - 0.02) * (distance - 0.02) : 0);
      return q;
    }
    final cornerRequest = PathRequest([0.0, 0.02, 0.04],
      [for (s in [0.0, 0.02, 0.04]) solver.forward(cornerQ(s))],
      start,
      IkTolerance(1e-6, 1e-6),
      request.maxJump,
      request.velocity);
    final cornerProblem = materia.motion.robot.CandidateProblem(fixture.arm, cornerRequest);
    final cornerRefiner = materia.motion.robot.AnalyticPathRefiner(fixture.arm,
      cornerProblem,
      materia.motion.robot.StructuredLadder.search(cornerProblem));
    final cornerPath = cornerRefiner.refinePath([for (i in 0...21) 0.002 * i],
      (distance) -> {
        final p = solver.forward(cornerQ(distance)),
          rate = 0.75 + (distance < 0.02 ? 0.2 * (distance - 0.02) : 0);
        final outgoing = distance < 0.02 ? 0.2 : 0.0, incoming = distance <= 0.02 ? 0.2 : 0.0;
        function acceleration(a:Float):Array<Float> return [
          -rate * rate * p.x - a * p.y,
          -rate * rate * p.y + a * p.x,
          0.0,
          0.0,
          0.0,
          a
        ];
        return materia.motion.robot.AnalyticPathRefiner.RefinementTarget(p,
          materia.motion.path.OrientationPolicy.Fixed,
          [-rate * p.y, rate * p.x, 0.0, 0.0, 0.0, rate],
          acceleration(outgoing),
          acceleration(incoming));
      });
    near(cornerPath.qDoublePrime[10][0], 0, "refined path preserves outgoing curvature", 1e-5);
    near(cornerPath.qDoublePrimeBefore[10][0], 0.2, "refined path preserves incoming curvature at a C1 knot", 1e-5);
    near(cornerPath.qPrime[10][0], 0.75, "curvature break retains its continuous tangent", 1e-6);
    final spinTargets = [for (p in request.poses) {
      final rotation = Quat(p.qx, p.qy, p.qz, p.qw).multiply(Quat.fromAxisAngle(Vec3(0, 0, 1), 0.17));
      Transform3(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w);
    }];
    final spinRequest = PathRequest(request.distances,
      spinTargets,
      start,
      IkTolerance(1e-6, 1e-6),
      request.maxJump,
      request.velocity,
      {maxCandidates: 1, freedoms: [for (_ in spinTargets) materia.motion.path.OrientationPolicy.FreeAboutTool]});
    final spinProblem = materia.motion.robot.CandidateProblem(fixture.arm, spinRequest);
    final spinSelected = materia.motion.robot.StructuredLadder.search(spinProblem);
    check(spinSelected.diagnostic == null, "free-spin refinement fixture has a selected path");
    final spinRefiner = materia.motion.robot.AnalyticPathRefiner(fixture.arm, spinProblem, spinSelected);
    previous = start.copy();
    for (i in 0...11) {
      final q = start.copy();
      q[0] += 0.003 * i;
      final p = solver.forward(q);
      final rotation = Quat(p.qx, p.qy, p.qz, p.qw).multiply(Quat.fromAxisAngle(Vec3(0, 0, 1), 0.17));
      final target = Transform3(p.x, p.y, p.z, rotation.x, rotation.y, rotation.z, rotation.w);
      final refined = spinRefiner.sample(0.004 * i, target, materia.motion.path.OrientationPolicy.FreeAboutTool,
        previous);
      near(materia.motion.robot.ToolFreedom.orientationError(solver.forward(refined.q),
        target,
        materia.motion.path.OrientationPolicy.FreeAboutTool),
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
    final excluded = materia.motion.robot.StructuredLadder.search(problem,
      null,
      0,
      (sample, candidate) -> sample == 1 ? Math.POSITIVE_INFINITY : 0.0);
    check(excluded.failedSample == 1 && excluded.failedDistance == request.distances[1] && excluded.diagnostic != null,
      "Haxe native ladder reports disabled-state disconnection at its sample distance");
    check(fixture.arm.numericSolveCount() == before, "native structured selection makes no numeric IK calls");
    final free = materia.motion.robot.CandidateProblem(fixture.arm,
      request,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(4, 1, 4, false));
    check(free.samples[0].candidates.length > 1, "free-start candidate problem retains the full first layer");
    final toolAxis = fixture.arm.tcpPose(start).transformVectorVec(Vec3(0, 0, 1)).toArray();
    final coneRequest = PathRequest([0.0],
      [solver.forward(start)],
      start,
      IkTolerance(1e-6, 1e-6),
      [for (_ in start) 0.5],
      [for (_ in start) 1.0],
      {
        maxCandidates: 1,
        freedoms: [materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(toolAxis), 0.1)]
      });
    final coneProblem = materia.motion.robot.CandidateProblem(fixture.arm,
      coneRequest,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1));
    check(coneProblem.samples[0].candidates.length == 1,
      "pinned cone start preserves its exact spin beyond the orientation grid");
    for (joint in 0...6) {
      near(coneProblem.samples[0].candidates[0].q[joint],
        start[joint],
        "pinned cone start remains exact",
        1e-12);
    }
    problem.samples[1].candidates.truncate(0);
    final empty = materia.motion.robot.StructuredLadder.search(problem);
    check(empty.failedSample == 1 && empty.diagnostic == "no candidates (unreachable or joint limits)",
      "Haxe native ladder distinguishes an empty candidate layer");

  }

  public function testRedundancySpline():Void {
    final knots = [0.0, 0.2, 0.7, 1.0];
    final affine = materia.motion.robot.RedundancySpline(knots,
      [for (x in knots) 0.3 + 0.7 * x]);
    final periodic = materia.motion.robot.RedundancySpline(knots, [for (x in knots) {
      final angle = 3.0 + 0.4 * x;
      angle > Math.PI ? angle - 2 * Math.PI : angle;
    }], 2 * Math.PI);
    for (i in 0...101) {
      final x = i / 100.0;
      final a = affine.evaluate(x);
      final r = periodic.evaluate(x);
      near(a.value, 0.3 + 0.7 * x, "redundancy spline reproduces affine external motion", 1e-10);
      near(a.first, 0.7, "affine external derivative", 1e-10);
      near(a.second, 0, "affine external curvature", 1e-10);
      near(r.value, 3.0 + 0.4 * x, "period-aware roll stays continuous across its seam", 1e-10);
      near(r.first, 0.4, "period-aware roll derivative", 1e-10);
      near(r.second, 0, "period-aware roll curvature", 1e-10);
    }
    final nonlinear = materia.motion.robot.RedundancySpline(knots, [0.0, 0.4, -0.1, 0.2]);
    for (i in 0...knots.length) {
      near(nonlinear.evaluate(knots[i]).value,
        [0.0, 0.4, -0.1, 0.2][i],
        "spline interpolates each selected knot",
        1e-10);
    }
    for (i in 1...100) {
      final x = i / 100.0;
      final step = 1e-5;
      final at = nonlinear.evaluate(x);
      final before = nonlinear.evaluate(x - step);
      final after = nonlinear.evaluate(x + step);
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
      final before = nonlinear.evaluate(knot - 1e-9);
      final after = nonlinear.evaluate(knot + 1e-9);
      near(before.first, after.first, "redundancy spline is C1 at knots", 1e-6);
      near(before.second, after.second, "redundancy spline is C2 at knots", 1e-6);
    }
    var rejected = false;
    try materia.motion.robot.RedundancySpline([0.0, 0.0], [0.0, 1.0]) catch (_:Exception) rejected = true;
    check(rejected, "spline rejects coincident distances");
    rejected = false;
    try nonlinear.evaluate(-0.1) catch (_:Exception) rejected = true;
    check(rejected, "spline rejects extrapolation");
    rejected = false;
    try materia.motion.robot.RedundancySpline([-1e308, 1e308], [0.0, 0.0]) catch (_:Exception) rejected = true;
    check(rejected, "spline rejects an overflowing interval");
    final two = materia.motion.robot.RedundancySpline([0.0, 1.0], [0.2, 0.6]);
    near(two.evaluate(0.3).value, 0.32, "two-knot spline remains linear", 1e-12);
    near(two.evaluate(0.3).first, 0.4, "two-knot spline has the exact derivative", 1e-12);
    final drives = materia.motion.kinematics.PathDriveLimits([0.0004], [for (_ in knots) 0.01]);
    final pins = [
      materia.motion.robot.ConstrainedRefinement.bound(0, [1.0], 0, 0),
      materia.motion.robot.ConstrainedRefinement.bound(knots.length - 1, [1.0], 1, 1)
    ];
    // A weak pull to a kinked route and a strong one to the straight line.
    final kinked = [0.0, 0.4, 0.5, 1.0];
    final pulls = [
      for (i in 0...knots.length) materia.motion.robot.ConstrainedRefinement.cost(i, [1.0],
        (kinked[i] + 10 * knots[i]) / 11, 11)
    ];
    final constrained = materia.motion.robot.ConstrainedRefinement.fit(knots,
      {lower: [-0.1], upper: [1.1], velocity: [0.03], acceleration: [0.0004]},
      drives,
      pins,
      pulls)[0];
    near(constrained.evaluate(0).value, 0, "QP keeps the start pin", 1e-7);
    near(constrained.evaluate(1).value, 1, "QP keeps the end pin", 1e-7);
    for (i in 1...100) {
      final x = i / 100.0;
      final h = 1e-5;
      final at = constrained.evaluate(x);
      final before = constrained.evaluate(x - h);
      final after = constrained.evaluate(x + h);
      near(at.first, (after.value - before.value) / (2 * h), "QP first derivative matches finite differences", 1e-6);
      near(at.second, (after.first - before.first) / (2 * h), "QP second derivative matches finite differences", 0.002);
      check(Math.abs(at.first) * 0.01 <= 0.03 + 1e-8, "QP respects drive speed between knots");
      check(Math.abs(at.second) * 0.0001 <= 0.0004 + 1e-8, "QP respects drive acceleration between knots");
    }
    final corrected = materia.motion.robot.CubicRedundancyCurve([0.0, 1.0],
      [-1e-10, 1 + 1e-10],
      [1 + 2e-10, 1 + 2e-10],
      0,
      1);
    near(corrected.evaluate(0).value, 0, "QP tolerance normalization keeps the exact lower physical bound", 1e-15);
    near(corrected.evaluate(1).value, 1, "QP tolerance normalization keeps the exact upper physical bound", 1e-15);
    near(corrected.evaluate(0.4).first, 1, "affine QP normalization preserves consistent derivatives", 1e-12);
    var diagnosis = "";
    try materia.motion.robot.ConstrainedRefinement.fit(knots,
      {lower: [-0.1], upper: [1.1], velocity: [0.005], acceleration: [0.0004]},
      drives,
      pins,
      pulls) catch (error:Exception) diagnosis = '$error';
    check(diagnosis.contains("coordinate 0") && diagnosis.contains("sustainable feed"),
      "infeasible feed reports its binding coordinate and sustainable scale");

  }

  public function testOrientationLattice():Void {
    final rotation = Quat.fromAxisAngle(Vec3(1, 2, 3).normalized(), 0.73);
    final target = Transform3(0.4, -0.1, 0.8, rotation.x, rotation.y, rotation.z, rotation.w);
    final ownAxis = rotation.rotate(Vec3(0, 0, 1)).toArray();
    final kept = materia.motion.robot.OrientationLattice.sample(target,
      materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(ownAxis), 0.2),
      1,
      1,
      1);
    near(materia.motion.path.PoseMath.angle(kept[0].pose, target),
      0,
      "cone centre preserves the target spin when its axis already matches",
      1e-7);
    final almostOpposite = rotation.rotate(Vec3(1e-5, 0, -1).normalized()).toArray();
    final almostFlipped = materia.motion.robot.OrientationLattice.centre(target,
      materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(almostOpposite), 0.0));
    near(materia.motion.robot.ToolFreedom.orientationError(almostFlipped,
      target,
      materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(almostOpposite), 0.0)),
      0,
      "cone axis alignment remains accurate near the antipodal case",
      1e-7);
    final opposite = rotation.rotate(Vec3(0, 0, -1)).toArray();
    final flipped = materia.motion.robot.OrientationLattice.centre(target,
      materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(opposite), 0.2));
    near(materia.motion.robot.ToolFreedom.orientationError(flipped,
      target,
      materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of(opposite), 0.2)),
      0,
      "cone centre handles the antipodal axis",
      1e-7);

    for (freedom in [
      materia.motion.path.OrientationPolicy.Fixed,
      materia.motion.path.OrientationPolicy.FreeAboutTool,
      materia.motion.path.OrientationPolicy.Free,
      materia.motion.path.OrientationPolicy.Cone(materia.motion.path.Direction3.of([0.3, 0.4, 0.5]), 0.4)
    ]) {
      final cells = materia.motion.robot.OrientationLattice.sample(target, freedom);
      final expected = switch freedom {
        case Fixed:
          1;
        case FreeAboutTool:
          12;
        default:
          300;
      };
      check(cells.length == expected, "native orientation lattice count matches policy");
      final repeated = materia.motion.robot.OrientationLattice.sample(target, freedom);
      for (i in 0...cells.length) {
        near(materia.motion.robot.ToolFreedom.orientationError(cells[i].pose, target, freedom),
          0,
          "native orientation lattice satisfies ToolFreedom",
          1e-7);
        near(materia.motion.path.PoseMath.distance(cells[i].pose, target),
          0,
          "orientation lattice preserves position",
          1e-12);
        check(cells[i].roll == repeated[i].roll
          && cells[i].tilt == repeated[i].tilt && cells[i].azimuth == repeated[i].azimuth,
          "orientation lattice coordinates are deterministic");
        near(materia.motion.path.PoseMath.angle(cells[i].pose, repeated[i].pose),
          0,
          "orientation lattice pose is deterministic",
          1e-7);
      }
      if (freedom == materia.motion.path.OrientationPolicy.Free) {
        final axis = rotation.rotate(Vec3(0, 0, 1));
        var oppositeFound = false;
        for (cell in cells) {
          final q = Quat(cell.pose.qx, cell.pose.qy, cell.pose.qz, cell.pose.qw);
          if (q.rotate(Vec3(0, 0, 1)).dot(axis) < -1 + 1e-10) oppositeFound = true;
        }
        check(oppositeFound, "full-free orientation samples include the opposite tool axis");
      }
    }
  }
}

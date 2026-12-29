import materia.motion.kinematics.IkTolerance;
import materia.motion.robot.ManipulatorKinematics;
import materia.process.WeldCorner;
import materia.process.WeldCorner.WristLimits;
import materia.process.WeldPathPlanner;
import materia.process.skill.WeldPlan;
import materia.process.skill.WeldPlan.WeldParameters;
import materia.process.tool.WeldSensor.WeldReading;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.testing.ArmFixture.arm;
import materia.robot.testing.ArmFixture.box;
import materia.robot.testing.CollisionFixture;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/**
 * The corner turn is derived from the angle and the wrist's limits; and a weld is planned for an arm (a UR5-style 6R arm
 * with a torch body on its wrist) so that it is reachable and clear: the torch's roll is chosen to keep its neck off a wall
 * beside the seam, and a seam that cannot be welded without hitting something is refused with the part and the pose.
 */
class WeldPlanningTests {
  static var assertions = 0;
  static final WRIST = WristLimits(3.0, 2.0);
  static final PARAMETERS:WeldParameters = {
    wireSpeed: 8.0,
    voltage: 24.0,
    travelSpeed: 0.0115,
    approach: 0.04,
    startDwell: 0.15,
    craterDwell: 0.15,
    burnback: 0.1
  };

  public static function run():Int {
    assertions = 0;
    testCornerTurn();
    testJoinedPathProblem();
    testOfflineOrientation();
    testProblemTravelAlternatives();
    testAirEntryGeometry();
    testRetainedWeaveGrid();
    testRotaryWristSelection();
    testRollAvoidsTheWall();
    testEntryBranchReachesTheWholeWeld();
    testClosedRunChoosesAReachableCorner();
    testBranchJumpIsRefused();
    testCompiledMotionRejectsAnEntry();
    testBlockedJointEntrySkipsDownstreamRolls();
    testEntryUsesTheCurrentConfiguration();
    testReverseTravelPreservesThePushAngle();
    testCollidingWeldIsRefused();
    println('ProcessKit weld planning tests passed ($assertions assertions)');
    return assertions;
  }

  static function testOfflineOrientation():Void {
    final camera = Transform3.from(Vec3(0.0, 0.04, -0.08), Quat.fromAxisAngle(Vec3(0.0, 1.0, 0.0), Math.PI / 2));
    final views = materia.process.WeldLaserView.rolls(camera, Vec3(0.0, 0.0, 1.0), 0.0);
    check(views.length == 2 && views[0] == 0.0 && views[1] == Math.PI,
      "CAD transverse sheet through the wire permits both physical viewing sides");
    check(materia.process.WeldLaserView.rolls(camera, Vec3(0.0, 0.0, 1.0), 0.001).length == 1,
      "an offset laser sheet cannot claim a coincident half-turn view");
    check(materia.process.WeldLaserView.rolls(Transform3.identity(), Vec3(0.0, 0.0, 1.0), 0.0).length == 1,
      "a sheet normal along the wire has no transverse half-turn view");
    final original = seam();
    final rolled = original.rolled(Math.PI);
    near(rolled.start().translation().sub(original.start().translation()).norm(), 0.0, 0.0,
      "viewing side preserves seam position");
    near(rolled.start().rotation().rotate(Vec3(0.0, 0.0, 1.0))
      .sub(original.start().rotation().rotate(Vec3(0.0, 0.0, 1.0)))
      .norm(), 0.0, 1e-12, "viewing side preserves physical wire direction");
    final fixture = cell(null);
    final planning = materia.process.WeldingPlanRunner.planning(fixture.clearance.arm, 2.0, fixture.clearance);
    final selected = planning.checked(seam(), fixture.start, materia.process.TrackedWeldingRunner.ORIENTATION_POLICY,
      [Math.PI]);
    check(selected.problem.plan.start().rotation().angularDistance(rolled.start().rotation()) < 1e-7,
      "offline verification retains its permitted physical viewing side");
    for (section in selected.problem.sections) {
      for (primitive in section.primitives) {
        check(primitive.orientationPolicy() == materia.process.TrackedWeldingRunner.ORIENTATION_POLICY,
          "offline station verification uses the tracked execution orientation policy");
      }
    }
    for (index in 0...selected.curves.length) {
      final curve = selected.curves[index];
      for (sample in 0...curve.q.length) {
        final actual = planning.compiler.solver.forward(curve.q[sample]);
        final wanted = selected.problem.sections[index].poseAt(curve.s[sample]);
        near(materia.motion.path.PoseMath.angle(actual, wanted), 0.0, 1e-4,
          "retained offline joint curve reaches the complete authored torch orientation");
      }
    }
    println('Tracked offline station orientation passed ($assertions assertions)');
  }

  static function testJoinedPathProblem():Void {
    final requested = seam();
    final problem = materia.process.WeldPathProblem(requested, WRIST, [WeldCorner.AROUND], "weld-task");
    final trackedPlan = WeldPlan([
      materia.process.skill.WeldPlan.WeldSegment(requested.start(), requested.stop(), "observable seam",
        Vec3(0, 0, 1))
    ], requested.parameters);
    final tracked = materia.process.WeldPathProblem(trackedPlan, WRIST, [WeldCorner.AROUND], "weld-task", {
      approachSpeed: 0.05,
      startDistance: 0.0,
      airClearance: 0.0,
      orientationPolicy: materia.motion.path.OrientationPolicy.Interpolated
    });
    for (alternative in [tracked, tracked.reversed(), tracked.recovery(0.02), tracked.withAirClearance(0.01)]) {
      for (section in alternative.sections) {
        for (primitive in section.primitives) {
          check(primitive.orientationPolicy() == materia.motion.path.OrientationPolicy.Interpolated,
            "tracked planning preserves full observable orientation across route alternatives");
        }
      }
    }
    near(problem.seamOffset, PARAMETERS.approach, 1e-12, "joined weld retains approach distance before deposition");
    near(problem.seamLength, requested.length(), 1e-12, "joined weld preserves deposited seam length");
    near(problem.path.length(),
      requested.length() + 2 * PARAMETERS.approach,
      1e-12,
      "joined geometric route covers approach, seam and retreat");
    check(problem.sections.length == 4, "joined weld retains approach, deposition, burnback and retreat stops");
    check(problem.phases[0] == materia.process.WeldPathProblem.WeldPathPhase.Approach
      && problem.phases[1] == materia.process.WeldPathProblem.WeldPathPhase.Weld
      && problem.phases[2] == materia.process.WeldPathProblem.WeldPathPhase.Burnback
      && problem.phases[3] == materia.process.WeldPathProblem.WeldPathPhase.Retreat,
      "stopped sections retain their engagement phases");
    near(problem.seamEnd, problem.seamOffset + problem.seamLength, 0, "deposition ends at its global process boundary");
    near(problem.burnbackEnd - problem.seamEnd,
      WeldPathPlanner.LIFT,
      1e-12,
      "burnback retains the complete lift distance");
    near(problem.sections[2].primitives[0].speedLimit(),
      WeldPathPlanner.LIFT / PARAMETERS.burnback,
      1e-12,
      "burnback geometry uses the execution lift speed");
    check(!problem.contact(problem.approach) && !problem.contact(problem.retreat),
      "air endpoints keep the air clearance margin");
    check(problem.contact(problem.seam.poseAt(0.05)), "seam positions permit the contact margin");
    check(problem.contact(Transform3(0.4, 0.2, 0.155)),
      "burnback lift remains inside the geometric contact zone");
    for (approach in [WeldPathPlanner.LIFT, WeldPathPlanner.LIFT / 2]) {
      final parameters:WeldParameters = {
        wireSpeed: PARAMETERS.wireSpeed,
        voltage: PARAMETERS.voltage,
        travelSpeed: PARAMETERS.travelSpeed,
        approach: approach,
        startDwell: PARAMETERS.startDwell,
        craterDwell: PARAMETERS.craterDwell,
        burnback: PARAMETERS.burnback
      };
      final shortProblem = materia.process.WeldPathProblem(WeldPlan(requested.segments, parameters),
        WRIST,
        [WeldCorner.AROUND],
        "weld-task");
      check(shortProblem.sections.length == (approach == WeldPathPlanner.LIFT ? 3 : 4),
        "coincident retreat omits zero-length motion while shorter retreats preserve reverse travel");
      near(shortProblem.path.length(),
        requested.length() + approach + WeldPathPlanner.LIFT + Math.abs(approach - WeldPathPlanner.LIFT),
        1e-12,
        "short retreat preserves actual execution travel");
    }
    final restart = problem.recovery(0.037);
    near(restart.startDistance, 0.037, 0, "recovery retains original seam coordinates");
    near(restart.fullSeamLength, problem.seamLength, 0, "recovery retains complete authored extent");
    near(restart.seamLength, problem.seamLength - 0.037, 1e-12, "recovery selects only remaining geometry");
    for (distance in [0.0, 0.01, restart.seamLength]) {
      final expected = problem.seam.poseAt(distance + restart.startDistance);
      final actual = restart.seam.poseAt(distance);
      near(materia.motion.path.PoseMath.distance(expected, actual), 0, 1e-12,
        "restart preserves authored TCP geometry");
      near(materia.motion.path.PoseMath.angle(expected, actual), 0, 1e-7, "restart preserves authored orientation");
    }
    var rejected = false;
    try problem.recovery(problem.seamLength) catch (_:Exception) rejected = true;
    check(rejected, "restart at the completed seam is refused");
    final fixture = arm();
    final solver = ManipulatorKinematics(fixture.arm);
    final before = fixture.arm.numericSolveCount();
    final backend = materia.motion.robot.BranchIk.of(fixture.arm);
    check(backend.family() == "EAIK", "authored weld fixture has a model-derived analytic family");
    final goals = backend.branches(problem.approach, [0.0, -1.5708, 1.5708, -1.5708, -1.5708, 0.0]);
    check(goals.length > 0, "joined wire approach has an analytic start");
    final start = goals[0].q;
    final request = problem.request(start, IkTolerance(1e-6, 1e-6), [for (_ in start) 0.2], [for (_ in start) 3.0]);
    final drivenRequest = problem.request(start,
      IkTolerance(1e-6, 1e-6),
      [for (_ in start) 0.2],
      [for (_ in start) 3.0],
      WeldPathPlanner.STEP,
      [for (_ in start) 2.0]);
    final drivenLimits:materia.motion.kinematics.PathDriveLimits = drivenRequest.drives
      ?? throw Exception("Missing driven limits");
    check(!drivenLimits.fixedFeed[0], "approach speed is an air cap rather than a prescribed process feed");
    for (i in 0...drivenRequest.distances.length) {
      final s = drivenRequest.distances[i];
      if (Math.abs(s - problem.seamOffset) < 1e-12) {
        check(drivenLimits.fixedFeed[i],
          "outgoing weld span requires its prescribed process feed");
      }
      if (Math.abs(s - problem.seamEnd) < 1e-12) {
        check(!drivenLimits.fixedFeed[i],
          "outgoing burnback owns the weld-end feed mask");
      }
    }
    final variableFeedRequest = problem.request(start,
      IkTolerance(1e-6, 1e-6),
      [for (_ in start) 0.2],
      [for (_ in start) 3.0],
      WeldPathPlanner.STEP,
      [for (_ in start) 2.0],
      false);
    final variableFeedLimits:materia.motion.kinematics.PathDriveLimits = variableFeedRequest.drives
      ?? throw Exception("Missing variable feed limits");
    for (fixed in variableFeedLimits.fixedFeed) {
      check(!fixed,
        "Cartesian corner policy leaves every feed as a drive-limited cap");
    }
    for (boundary in [problem.seamOffset, problem.seamEnd, problem.burnbackEnd]) {
      var retained = false;
      for (distance in request.distances) {
        if (Math.abs(distance - boundary) < 1e-12) retained = true;
      }
      check(retained, "global selection grid retains each engagement stop");
    }
    final world = cell(null).clearance.withGroup(fixture.arm);
    final planner = materia.motion.robot.StructuredJointPathPlanner(fixture.arm,
      materia.motion.robot.CandidateProblem.CandidateSamplingOptions(8, 2, 4),
      null,
      world,
      {contactPose: problem.contact});
    final curves = planner.planSections(problem.sections, request);
    check(curves.length == 4, "one joined weld problem refines all four process timing sections");
    var offset = 0.0;
    for (section in 0...curves.length) {
      final curve = curves[section];
      for (i in 0...curve.q.length) {
        final target = problem.sections[section].poseAt(curve.s[i]);
        near(materia.motion.path.PoseMath.distance(solver.forward(curve.q[i]), target),
          0,
          1e-6,
          "joined weld refinement preserves authored TCP positions");
        check(world.violation(curve.q[i], problem.contact(solver.forward(curve.q[i]))) == null,
          "joined weld curve respects physical air/contact clearance");
      }
      if (section > 0) {
        for (j in 0...start.length) {
          near(curves[section - 1].q[curves[section - 1].q.length - 1][j],
            curve.q[0][j],
            1e-7,
            "joined approach/seam/retreat share physical boundary joints");
        }
      }
      offset += problem.sections[section].length();
    }
    near(request.distances[request.distances.length - 1], offset, 0, "joined request covers the full global route");
    check(fixture.arm.numericSolveCount() == before, "joined weld builder and selection need no numeric pose IK");
    final measured = [0.0, -1.5708, 1.5708, -1.5708, -1.5708, 0.0];
    var entryChecks = 0;
    var acceptedEntry:Null<materia.motion.trajectory.Trajectory> = null;
    final freeRequest = problem.request(measured,
      IkTolerance(1e-6, 1e-6),
      [for (_ in measured) 0.2],
      [for (_ in measured) 3.0]);
    var freeCurves:Array<materia.motion.planner.JointPathSamples>;
    {
      defer {
        acceptedEntry?.dispose();
      }
      freeCurves = problem.select(fixture.arm, freeRequest, {clearance: world,
        entryCheck: (from, to) -> {
          entryChecks++;
          final previousEntry = acceptedEntry;
          if (previousEntry != null) {
            previousEntry.dispose();
            acceptedEntry = null;
          }
          final generated = materia.motion.trajectory.Trajectory.generateStateToState({
            position: from,
            velocity: [for (_ in from) 0.0],
            acceleration: [for (_ in from) 0.0]
          },
            to,
            {velocity: [for (_ in from) 3.0], acceleration: [for (_ in from) 2.0], jerk: [for (_ in from) 20.0]});
          acceptedEntry = generated;
          return materia.motion.robot.TrajectoryClearance.violation(world,
            generated,
            false,
            0.01,
            q -> problem.contact(solver.forward(q)));
        }
      });
      final finalEntry = acceptedEntry;
      check(entryChecks > 0 && finalEntry != null, "free weld start checks its actual generated entry motion");
      if (finalEntry == null) throw "expected accepted free-entry trajectory";
      final entered = finalEntry.evaluate(finalEntry.durationSeconds()).positions;
      for (j in 0...measured.length) {
        near(entered[j],
          freeCurves[0].q[0][j],
          1e-7,
          "accepted free-entry motion reaches the globally selected approach start");
      }
      check(freeCurves.length == 4, "free entry choice covers the complete approach, weld, burnback and retreat");
      check(fixture.arm.numericSolveCount() == before, "free-start weld selection needs no numeric pose IK");
    }
    final offline = materia.process.WeldingPlanRunner.planning(fixture.arm, 2.0, world);
    final offlineSelection = offline.checked(requested, measured);
    check(offlineSelection.curves.length == offlineSelection.problem.sections.length,
      "offline station verification returns execution's complete selected route");
    check(fixture.arm.numericSolveCount() == before, "offline station verification performs no numeric pose IK");
    final offlineLast = offlineSelection.curves[offlineSelection.curves.length - 1];
    check(world.violation(offlineLast.q[offlineLast.q.length - 1], false) == null,
      "offline verified departure satisfies the air margin");
    final compiler = materia.motion.robot.ProgramCompiler(solver,
      materia.motion.trajectory.ValidationLimits(6, std.Int64.ofInt(1), std.Int64.ofInt(0)),
      "weld-task",
      {
        maxVelocity: [for (_ in measured) 3.0],
        maxAcceleration: [for (_ in measured) 2.0],
        maxJerk: [for (_ in measured) 20.0],
        jerkProvenance: [for (_ in measured) "WeldPlanningTests explicit scenario jerk input"],
        startTolerances: materia.motion.robot.StartTolerances.uniform(6, 0.01, 0.01, 0.01)
      },
      {
        cartesianResolution: 0.002,
        maxJointJump: 0.2,
        positionTolerance: 0.001,
        orientationTolerance: 0.02,
        ikTolerance: IkTolerance(1e-6, 1e-6)
      });
    final forwardSelection = problem.selectWithCost(fixture.arm, freeRequest, {clearance: world});
    final reverseProblem = problem.reversed();
    final reverseSelection = reverseProblem.selectWithCost(fixture.arm,
      reverseProblem.request(measured, compiler.ikTolerance, compiler.perJointMaxJump, compiler.maxVelocity),
      {clearance: world});
    check(Math.isFinite(forwardSelection.cost) && Math.isFinite(reverseSelection.cost),
      "both travel directions expose the shared ladder objective without timing");
    final recoveryProblem = problem.recovery(0.037);
    final recoveryRequest = recoveryProblem.request(measured,
      compiler.ikTolerance,
      compiler.perJointMaxJump,
      compiler.maxVelocity);
    var recoveryEntries = 0;
    final recoveryCurves = recoveryProblem.select(fixture.arm, recoveryRequest, {clearance: world,
      entryCheck: (from, to) -> {
        recoveryEntries++;
        final entry = compiler.generateEntry(from, to);
        defer entry.dispose();
        final violation = materia.motion.robot.TrajectoryClearance.violation(world,
          entry,
          false,
          0.01,
          q -> recoveryProblem.contact(solver.forward(q)));
        return recoveryEntries == 1 ? {
          a: "entry", b: "blocked test route", distance: 0.0, required: 0.003
        }
          : violation;
      }
    });
    check(recoveryEntries > 1, "recovery ladder retries after rejecting a generated entry motion");
    final recoveryProgram = materia.process.WeldPathProgram(recoveryProblem,
      recoveryCurves,
      {arc: "arc", wireSpeed: "wire", voltage: "voltage"},
      0.039);
    final recoveryCompiled = recoveryProgram.compile(compiler, fixture.arm, measured, std.Int64.ofInt(701), world);
    {
      defer recoveryCompiled.dispose();
      var dwells = 0;
      var maintenance = false;
      var restored = false;
      for (block in recoveryCompiled.blocks) {
        if (block.barrier is Dwell(_)) {
          dwells++;
        }
        for (i in 0...block.plans.length) {
          final section = recoveryProgram.sectionOps.indexOf(block.opIndices[i]);
          if (section >= 0 && recoveryProblem.phases[section] == materia.process.WeldPathProblem.WeldPathPhase.Weld) {
            final status = recoveryProgram.progress(recoveryCompiled,
              materia.motion.robot.ManipulatorProgress(recoveryCompiled.blocks.indexOf(block), block.opIndices[i],
              0.001));
            near(status.seamDistance, 0.038, 1e-12, "recovery progress stays in original seam coordinates");
            for (event in block.plans[i].events) {
              if (event.channel == "wire") {
                if (event.value is Analog(rate)) {
                  if (rate == materia.process.tool.WeldArcModel.MIN_WIRE_SPEED) maintenance = true;
                  else if (maintenance
                    && std.Int64.toFloat(event.timeNs) * 1e-9 < block.plans[i].durationSeconds - 1e-8) {
                    restored = true;
                  }
                }
              }
            }
          }
        }
      }
      check(dwells == 1, "restrike omits pooling while preserving crater dwell");
      check(maintenance && restored, "recovery maintains arc across overlap then restores deposition");
      final done = recoveryProgram.progress(recoveryCompiled, materia.motion.robot.ManipulatorProgress(0, -1, 0), true);
      near(done.seamDistance, problem.seamLength, 0, "recovery completion reaches original seam extent");
    }
    check(fixture.arm.numericSolveCount() == before,
      "sliced recovery selection and retained compilation use analytic kinematics");
    final selectedProgram = materia.process.WeldPathProgram(problem,
      freeCurves,
      {arc: "arc", wireSpeed: "wire", voltage: "voltage"});
    final compiled = selectedProgram.compile(compiler, fixture.arm, measured, std.Int64.ofInt(801), world);
    {
      defer compiled.dispose();
      var sectionsFound = 0;
      var waits = 0;
      var dwells = 0;
      var quantity = 0.0;
      var arcEnds = 0;
      for (block in compiled.blocks) {
        switch block.barrier {
          case WaitInput(channel, _, _):
            check(channel == materia.process.WeldingPlanRunner.ARC_ESTABLISHED,
              "selected execution waits for established arc");
            final blockIndex = compiled.blocks.indexOf(block);
            final cursor = materia.motion.robot.ManipulatorProgress(blockIndex, -1, 0, null, block.barrier);
            final status = selectedProgram.progress(compiled, cursor);
            check(status.phase == materia.process.WeldPathProgram.WeldExecutionPhase.WaitingForArc
              && status.seamDistance == 0,
              "selected progress distinguishes ignition before deposition");
            waits++;
          case Dwell(_):
            final status = selectedProgram.progress(compiled,
              materia.motion.robot.ManipulatorProgress(compiled.blocks.indexOf(block), -1, 0, null, block.barrier));
            check(status.phase == (dwells == 0 ? materia.process.WeldPathProgram.WeldExecutionPhase.Pooling
              : materia.process.WeldPathProgram.WeldExecutionPhase.FillingCrater),
              "selected progress distinguishes start and crater dwells");
            near(status.seamDistance,
              dwells == 0 ? 0 : problem.seamLength,
              0,
              "dwell progress retains authored deposition extent");
            dwells++;
          case null:
        }
        for (index in 0...block.plans.length) {
          final section = selectedProgram.sectionOps.indexOf(block.opIndices[index]);
          if (section < 0) continue;
          sectionsFound++;
          final timed = block.plans[index];
          final curve = freeCurves[section];
          final halfway = problem.sections[section].length() / 2;
          final status = selectedProgram.progress(compiled,
            materia.motion.robot.ManipulatorProgress(compiled.blocks.indexOf(block), block.opIndices[index], halfway));
          near(status.seamDistance,
            if (section == 0) 0 else if (section == 1) halfway else problem.seamLength,
            1e-12,
            "selected progress counts deposition while excluding approach, burnback and retreat travel");
          final begin = timed.evaluate(0);
          final end = timed.evaluate(timed.durationSeconds);
          for (j in 0...6) {
            near(begin.positions[j], curve.q[0][j], 1e-7, "timed weld reuses selected section entry");
            near(end.positions[j], curve.q[curve.q.length - 1][j], 1e-7, "timed weld reuses selected section exit");
            near(begin.velocities[j], 0, 1e-7, "engagement section starts stopped");
            near(end.velocities[j], 0, 1e-7, "engagement section ends stopped");
          }
          final rates = [for (event in timed.events) if (event.channel == "wire") event];
          if (problem.phases[section] == materia.process.WeldPathProblem.WeldPathPhase.Weld) {
            check(rates.length > 1, "deposition rates use the actual compiled clock");
            for (i in 0...rates.length - 1) {
              switch rates[i].value {
                case Analog(rate):
                  quantity += rate * std.Int64.toFloat(std.Int64.sub(rates[i + 1].timeNs, rates[i].timeNs)) * 1e-9;
                case _:
                  throw "Expected timed wire rate";
              }
            }
          }
          if (problem.phases[section] == materia.process.WeldPathProblem.WeldPathPhase.Burnback) {
            for (event in timed.events) {
              if (event.channel == "arc") {
                switch event.value {
                  case Digital(false):
                    near(std.Int64.toFloat(event.timeNs) * 1e-9,
                      timed.durationSeconds,
                      1e-8,
                      "arc turns off at the completed burnback lift");
                    arcEnds++;
                  case _:
                    throw "Expected burnback arc off";
                }
              }
            }
          }
        }
      }
      check(sectionsFound == 4 && waits == 1 && dwells == 2 && arcEnds == 1,
        "one selected compilation retains all process phases and engagement barriers");
      near(quantity,
        PARAMETERS.wireSpeed / PARAMETERS.travelSpeed * problem.seamLength,
        1e-6,
        "selected execution deposits the authored quantity over the final clock");
      check(fixture.arm.numericSolveCount() == before, "selected weld compilation performs no numeric pose IK");
      final stopped = selectedProgram.progress(compiled, materia.motion.robot.ManipulatorProgress(0, -1, 0));
      check(stopped.phase == materia.process.WeldPathProgram.WeldExecutionPhase.Approaching
        && stopped.seamDistance == 0,
        "an inactive cursor does not falsely report a completed weld");
      final finished = selectedProgram.progress(compiled, materia.motion.robot.ManipulatorProgress(0, -1, 0), true);
      check(finished.phase == materia.process.WeldPathProgram.WeldExecutionPhase.Complete
        && finished.seamDistance == problem.seamLength,
        "only confirmed execution completion closes the deposited seam");
    }
    final harness = materia.robot.simulation.SimulationHarness(0.01);
    final blueprint = materia.robot.runtime.RobotRuntimeCompiler.compile(fixture.arm.robot,
      materia.robot.profile.RobotProfile());
    final channels = {arc: "selected.arc", wireSpeed: "selected.wire", voltage: "selected.voltage"};
    blueprint.channels.push(materia.robot.execution.ProcessChannelDeclaration(channels.arc,
      materia.robot.execution.ProcessEventValue.Digital(false)));
    blueprint.channels.push(materia.robot.execution.ProcessChannelDeclaration(channels.wireSpeed,
      materia.robot.execution.ProcessEventValue.Analog(0)));
    blueprint.channels.push(materia.robot.execution.ProcessChannelDeclaration(channels.voltage,
      materia.robot.execution.ProcessEventValue.Analog(0)));
    final runtime = harness.simulation.addRobot(blueprint);
    final robot = materia.robot.simulation.SimulatedRobot("selected-weld",
      runtime,
      fixture.arm.robot.name,
      [for (link in fixture.arm.robot.links) link.name],
      [for (joint in fixture.arm.robot.joints) joint.name]);
    robot.submit(materia.robot
      .core.RobotCommand.JointTargets([for (j in 0...6) materia.robot.core.JointTarget.position(j,
      measured[j])],
      null));
    var tick = 0;
    for (_ in 0...400) harness.step(std.Int64.ofInt(++tick));
    var arc = false;
    final runner = materia.process.WeldingPlanRunner.create(robot, fixture.arm, () -> {
      final batch = runtime.pollEvents();
      for (event in batch.events) {
        if (event.channel == channels.arc) {
          if (event.value is materia.robot.execution.ProcessEventValue.Digital(value)) {
            arc = value;
          }
        }
      }
      return batch;
    }, channels, materia.motion.robot.PlanningLimits.ofGroup(fixture.arm, materia.robot.model.SteadyLoads(), 2.0), 1,
      world);
    final executionProblem = materia.process.WeldPathProblem(requested,
      WRIST,
      [WeldCorner.AROUND],
      materia.process.WeldingPlanRunner.FRAME);
    try {
      runner.run(requested);
      for (_ in 0...4000) {
        runner.update(0.01,
          WeldReading(arc:,
          currentA: arc ? 200.0 : 0.0,
          voltageV: 24.0,
          touch: false,
          fault: materia.process.tool.WeldFault.None,
          powerW: arc ? 4800.0 : 0.0));
        harness.step(std.Int64.ofInt(++tick));
        if (runner.completed() || runner.failure() != null) break;
      }
      final selectedPlan = runner.lastPlan();
      check(selectedPlan != null && selectedPlan.selected, "default runner uses global joint selection");
      check(runner.completed() && runner.failure() == null,
        'selected runner executes its retained compilation: ${runner.failure()}');
      check(runner.motion.planningMetrics().seconds == 0 && runner.motion.planningMetrics().numericIkSolves == 0,
        "selected runner launch performs no additional compilation");
      check(runner.restarts() == 0 && !arc, "selected runner completes burnback without a recovery or active arc");
      final completedRun = runner.current;
      check(completedRun != null && completedRun.state == materia.process.ProcessRunState.Completion,
        "selected runner completes through the process lifecycle");
      runner.runSelected(executionProblem, freeCurves);
      var interrupted = false;
      for (_ in 0...5000) {
        final cursor = runner.motion.progress();
        final inject = !interrupted && arc && cursor.pathDistance > 0.04;
        if (inject) interrupted = true;
        runner.update(0.01,
          WeldReading(arc: arc && !inject,
          currentA: arc ? 200.0 : 0.0,
          voltageV: 24.0,
          touch: false,
          fault: inject ? materia.process.tool.WeldFault.ArcLost : materia.process.tool.WeldFault.None,
          powerW: arc ? 4800.0 : 0.0));
        harness.step(std.Int64.ofInt(++tick));
        if (runner.completed() || runner.failure() != null) break;
      }
      check(interrupted && runner.restarts() == 1, "selected runner handles one injected arc loss");
      final recoveredRun = runner.current;
      if (recoveredRun == null) throw "expected active run after selected recovery";
      near(recoveredRun.interruptedAt - recoveredRun.lastProgramStart,
        materia.process.WeldingPlanRunner.BACKOFF,
        1e-12,
        "selected recovery activates the original-coordinate backoff boundary");
      check(runner.completed() && runner.failure() == null, 'selected recovery completes: ${runner.failure()}');
      check(runner.motion.planningMetrics().seconds == 0 && runner.planningIkSolves == 0,
        "selected recovery submits retained compilation with no worker or numeric solve");
      check(!arc && recoveredRun.state == materia.process.ProcessRunState.Completion,
        "selected recovery completes through process lifecycle with arc off");

    } catch (error:Exception) {
      runner.abort();
      harness.dispose();
      throw error;
    }
    harness.dispose();

  }

  static function testProblemTravelAlternatives():Void {
    final lean = Quat.fromAxisAngle(Vec3(1, 0, 0), 0.75 * Math.PI);
    final points = [
      Vec3(0.35, 0.2, 0.15),
      Vec3(0.45, 0.2, 0.15),
      Vec3(0.45, 0.3, 0.15),
      Vec3(0.35, 0.3, 0.15)
    ];
    final segments:Array<materia.process.skill.WeldPlan.WeldSegment> = [];
    for (i in 0...3) {
      final rotation = Quat.fromAxisAngle(Vec3(0, 0, 1), i * Math.PI / 2).multiply(lean);
      segments.push(materia.process.skill.WeldPlan.WeldSegment(Transform3.from(points[i], rotation),
        Transform3.from(points[i + 1], rotation),
        'side$i',
        Vec3(0, 0, 1)));
    }
    final authored = WeldPlan(segments,
      PARAMETERS);
    final styles = [WeldCorner.AROUND, WeldCorner.ARC, WeldCorner.ROTATION];
    final original = materia.process.WeldPathProblem(authored, WRIST, styles, "weld-task");
    styles[1] = WeldCorner.AROUND; // Caller mutation must not change the saved alternative.
    final reversed = original.reversed();
    check([for (s in reversed.plan.segments) s.name].join(",") == "side2,side1,side0",
      "reversed problem visits each seam once in opposite order");
    near(reversed.plan.length(), authored.length(), 1e-12, "reversed problem preserves deposited length");
    check(authored.segments[0].name == "side0", "travel alternative leaves authored seam order intact");
    final expected = materia.process.WeldPathProblem(authored.reversed(),
      WRIST,
      [WeldCorner.AROUND, WeldCorner.ROTATION, WeldCorner.ARC],
      "weld-task");
    for (i in 0...21) {
      final distance = expected.seam.length() * i / 20;
      near(materia.motion.path.PoseMath.distance(reversed.seam.poseAt(distance), expected.seam.poseAt(distance)),
        0,
        1e-9,
        "reversed problem preserves physical corner positions");
      near(materia.motion.path.PoseMath.angle(reversed.seam.poseAt(distance), expected.seam.poseAt(distance)),
        0,
        1e-7,
        "reversed problem maps each saved corner style to its physical join");
    }
    final restored = authored.reversed().reversed();
    for (i in 0...segments.length) {
      near(restored.segments[i].start.rotation().angularDistance(segments[i].start.rotation()),
        0,
        1e-7,
        "reversing twice restores authored orientation");
      check(restored.segments[i].open == segments[i].open, "reversed travel preserves the material open-side frame");
    }
    final alternative = original.withCornerStyles([WeldCorner.AROUND, WeldCorner.AROUND, WeldCorner.AROUND]);
    var changed = false;
    for (i in 0...101) {
      final distance = original.seam.length() * i / 100;
      if (materia.motion.path.PoseMath.angle(original.seam.poseAt(distance),
        alternative.seam.poseAt(distance)) > 1e-4) {
        changed = true;
      }
    }
    check(changed, "corner alternatives are distinct geometric problems before IK or timing");
    near(alternative.seam.length(), original.seam.length(), 1e-12, "corner alternatives preserve deposited length");
  }

  static function testRetainedWeaveGrid():Void {
    final model = RobotModel("woven-retained-grid");
    final base = model.addLink(Link("base"));
    var parent = base;
    for (j in 0...3) {
      final child = model.addLink(Link('weave-link-$j'));
      final joint = model.addJoint(Joint('weave-joint-$j', JointType.Prismatic, parent, child));
      joint.axis = [for (k in 0...3) k == j ? 1.0 : 0.0];
      joint.limits.lower = -1;
      joint.limits.upper = 1;
      parent = child;
    }
    final tip = model.addFrame(Frame("tip", parent));
    final group = Manipulator(model, base.id, tip.id);
    final parameters:WeldParameters = {
      wireSpeed: 8.0,
      voltage: 24.0,
      travelSpeed: 0.01,
      approach: 0.04,
      startDwell: 0.15,
      craterDwell: 0.15,
      burnback: 0.1,
      weave: materia.motion.path.WeaveProfile(materia.motion.path.WeavePattern.Sine, 0.002, 50.0, 0.01)
    };
    final requested =
      WeldPlan([materia.process.skill.WeldPlan.WeldSegment(Transform3.from(Vec3(0.1, 0.2, 0.3), Quat.identity()),
      Transform3.from(Vec3(0.28, 0.2, 0.3), Quat.identity()),
      "weave",
      Vec3(0, 0, 1))],
      parameters);
    final problem = materia.process.WeldPathProblem(requested, WRIST, [WeldCorner.AROUND], "weld-task");
    final solver = ManipulatorKinematics(group);
    final start = [problem.approach.x, problem.approach.y, problem.approach.z];
    final compiler = materia.motion.robot.ProgramCompiler(solver,
      materia.motion.trajectory.ValidationLimits(3, std.Int64.ofInt(1), std.Int64.ofInt(0)),
      "weld-task",
      {
        maxVelocity: [1.0, 1, 1],
        maxAcceleration: [2.0, 2, 2],
        maxJerk: [20.0, 20, 20],
        jerkProvenance: [for (_ in 0...3) "WeldPlanningTests explicit scenario jerk input"],
        startTolerances: materia.motion.robot.StartTolerances.uniform(3, 0.01, 0.01, 0.01)
      },
      {
        cartesianResolution: 0.002,
        maxJointJump: 0.2,
        positionTolerance: 0.001,
        orientationTolerance: 0.02,
        ikTolerance: IkTolerance(1e-6, 1e-6)
      });
    final request = problem.request(start, compiler.ikTolerance, compiler.perJointMaxJump, compiler.maxVelocity);
    check(request.distances.length > 150, "woven selection samples curvature beyond the spatial step");
    final curves = problem.select(group, request, {
      sampling: materia.motion.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1, true)
    });
    final program = materia.process.WeldPathProgram(problem, curves,
      {arc: "arc", wireSpeed: "wire", voltage: "voltage"});
    final compiled = program.compile(compiler, group, start, std.Int64.ofInt(990));
    for (section in 0...program.sectionOps.length) {
      var found = false;
      for (block in compiled.blocks) {
        for (i in 0...block.opIndices.length) {
          if (block.opIndices[i]
            == program.sectionOps[section]) {
            found = true;
            near(block.pathLengths[i],
              problem.sections[section].length(),
              1e-12,
              "woven execution retains the selected section extent");
          }
        }
      }
      check(found, "woven retained geometry compiles every selected section");
    }
    check(group.numericSolveCount() == 0, "woven selection and retained compilation remain analytic");
    compiled.dispose();
  }

  static function testAirEntryGeometry():Void {
    final base = seam();
    final segment = base.segments[0];
    final requested = WeldPlan([materia.process.skill.WeldPlan.WeldSegment(segment.start, segment.stop, "air seam",
      Vec3(0, 0, 1))],
      PARAMETERS);
    final direct = materia.process.WeldPathProblem(requested, WRIST, [WeldCorner.AROUND], "weld-task");
    final air = direct.withAirClearance(0.12);
    near(air.approach.z - direct.approach.z, 0.12, 1e-12, "air entry uses declared open side");
    near(air.retreat.z - direct.retreat.z, 0.12, 1e-12, "air retreat clears the same work");
    near(air.seam.length(), direct.seam.length(), 1e-12, "air alternative preserves deposited seam");
    near(air.path.length() - direct.path.length(), 0.24, 1e-12, "air route includes both extra legs");
    near(air.reversed().approach.z, air.retreat.z, 1e-12, "opposite travel preserves the physical air route");
    near(air.recovery(0.05).approach.z, air.approach.z, 1e-12, "recovery retains air clearance");
    check(!air.contact(air.approach) && !air.contact(air.retreat), "air route retains air collision margin");
    var rejected = false;
    try materia.process.WeldPathProblem(base, WRIST, [WeldCorner.AROUND],
      "weld-task").withAirClearance(0.12) catch (error:Exception) rejected = '$error'.contains("open side");
    check(rejected, "air entry cannot invent a missing material open side");
  }

  static function testRotaryWristSelection():Void {
    final model = RobotModel("XYZ-CA");
    final base = model.addLink(Link("base"));
    var parent = base;
    for (id in ["x", "y", "z", "c", "a"]) {
      final child = model.addLink(Link(id + "-link"));
      final rotary = id == "c" || id == "a";
      final joint = model.addJoint(Joint(id, rotary ? JointType.Revolute : JointType.Prismatic, parent, child));
      joint.axis = if (id == "x" || id == "a") [1.0, 0, 0] else if (id == "y") [0.0, 1, 0] else [0.0, 0, 1];
      joint.limits.lower = -3.0;
      joint.limits.upper = 3.0;
      joint.limits.velocity = rotary ? 2.0 : 0.1;
      parent = child;
    }
    final flange = model.addFrame(Frame("flange", parent));
    final group = Manipulator(model, base.id, flange.id);
    var ids = [for (id in group.jointIds()) '$id'];
    var selected = [for (index in materia.process.WeldingPlanRunner.wristJointIndices(group)) ids[index]];
    check(selected.join(",") == "a,c", "a CA wrist uses both rotary joints and no linear velocity as an angular cap");
    final z = [for (link in model.links) if (link.id == "z-link") link][0];
    final fixedFrame = model.addFrame(Frame("fixed-torch", z));
    final xyz = Manipulator(model, base.id, fixedFrame.id);
    check(materia.process.WeldingPlanRunner.wristJointIndices(xyz).length == 0,
      "a fixed XYZ torch has no rotary wrist limits");
    final fixture = arm();
    ids = [for (id in fixture.arm.jointIds()) '$id'];
    selected = [for (index in materia.process.WeldingPlanRunner.wristJointIndices(fixture.arm)) ids[index]];
    check(selected.join(",") == "j5,j4,j3", "a six-axis arm retains its nearest three rotary wrist joints");
  }

  static function testCornerTurn():Void {
    final travel = 0.0115;
    check(WeldCorner.turnLength(0.0, travel, WRIST) == 0.0, "a straight join has no turn");
    check(WeldCorner.turnLength(1e-9, travel, WRIST) == 0.0, "an orientation change of nothing has no turn");
    final shallow = WeldCorner.turnLength(0.3, travel, WRIST);
    final quarter = WeldCorner.turnLength(Math.PI / 2, travel, WRIST);
    final half = WeldCorner.turnLength(Math.PI, travel, WRIST);
    check(shallow >= WeldCorner.MIN_TURN && shallow < quarter,
      'a shallower corner turns over less than a quarter turn ($shallow m, $quarter m)');
    check(quarter < half || half == WeldCorner.MAX_TURN,
      'a sharper corner turns over more, up to the limit ($quarter m, $half m)');
    check(half <= WeldCorner.MAX_TURN && shallow >= WeldCorner.MIN_TURN, "turns stay within their bounds");
    // The time of a quarter turn at 0.5 of a wrist of 3 rad/s and 2 rad/s^2: the speed limit (1.5) is not reached, so 2 sqrt(a / 1).
    near(WeldCorner.turnTime(Math.PI / 2, WRIST),
      2.0 * Math.sqrt(Math.PI / 2),
      1e-9,
      "a quarter turn takes 2 sqrt(a / alpha')");
    near(quarter,
      travel * WeldCorner.turnTime(Math.PI / 2, WRIST) / 2.0,
      1e-9,
      "the tip travels at its speed while the torch turns, half on each side");
    // A stronger wrist turns faster, so the stretch is shorter; a faster weld needs more of it.
    final strong = WeldCorner.turnLength(Math.PI / 2, travel, WristLimits(6.0, 8.0));
    check(strong < quarter, "a stronger wrist needs less path to turn");
    check(WeldCorner.turnLength(Math.PI / 2, travel * 1.5, WRIST) > quarter, "a faster weld needs more path to turn");
    // A turn at speed w' over a long way reaches the speed limit: a - w'^2 / alpha' > 0.
    final long = WeldCorner.turnTime(2 * Math.PI, WRIST);
    near(long, 2 * Math.PI / 1.5 + 1.5 / 1.0, 1e-9, "a long turn reaches the speed limit");
    // The turn keeps the wire on the shortest arc between its two directions. Two sides of a post: wires 75 degrees apart, the
    // second rolled a quarter turn. Half way, the wire is the bisector of the two, steeper than the rotations' own interpolation.
    final first = Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), 0.0).multiply(Quat.fromAxisAngle(Vec3(1.0, 0.0, 0.0),
      Math.PI * 0.75));
    final second = Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), Math.PI / 2).multiply(first);
    final w1 = first.rotate(Vec3(0.0, 0.0, 1.0));
    final w2 = second.rotate(Vec3(0.0, 0.0, 1.0));
    final wire = WeldCorner.orientationAt(first, second, 0.5).rotate(Vec3(0.0, 0.0, 1.0));
    final bisector = w1.add(w2).normalized();
    near(wire.dot(bisector), 1.0, 1e-9, "half way through a turn the wire is the bisector of the two");
    // Round a corner whose edge is vertical (travel along +Y, then along -X), the wire keeps its elevation: the nozzle keeps its
    // distance from the edge. The great arc between the wires would steepen it half way.
    final yaw = Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), Math.PI / 2);
    final leaning = Quat.fromAxisAngle(Vec3(1.0, 0.0, 0.0), Math.PI * 0.75);
    final away = yaw.multiply(leaning);
    final around = WeldCorner.orientationAt(leaning,
      away, 0.5, Vec3(0.0, 1.0, 0.0), Vec3(-1.0, 0.0, 0.0)).rotate(Vec3(0.0,
      0.0,
      1.0));
    near(around.z,
      leaning.rotate(Vec3(0.0, 0.0, 1.0)).z,
      1e-9,
      "round a vertical corner the wire keeps its elevation");
    final shortcut = WeldCorner.orientationAt(leaning, away, 0.5).rotate(Vec3(0.0, 0.0, 1.0));
    check(shortcut.z < around.z - 0.05, "where the shortest arc between the wires would have steepened it");
    near(WeldCorner.orientationAt(first, second, 0.0).angularDistance(first),
      0.0,
      1e-9,
      "a turn starts at its first orientation");
    near(WeldCorner.orientationAt(first, second, 1.0).angularDistance(second), 0.0, 1e-9, "and ends at its second");
    // The roll turns evenly: a quarter turn in all, an eighth at half way, while the wire stays put when the wires are equal.
    final rolled = WeldCorner.orientationAt(first, Quat.fromAxisAngle(w1, Math.PI / 2).multiply(first), 0.5);
    near(rolled.rotate(Vec3(0.0, 0.0, 1.0)).dot(w1), 1.0, 1e-9, "a turn of the roll alone leaves the wire");
    near(first.angularDistance(rolled), Math.PI / 4, 1e-9, "and turns it evenly");
    final continued = WeldCorner.continuationRoll(first, second);
    final held = second.multiply(Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), continued));
    near(held.rotate(Vec3(0.0, 0.0, 1.0)).dot(w2),
      1.0,
      1e-9,
      "continuation roll preserves the next seam's wire direction");
    near(first.angularDistance(held),
      Math.atan2(w1.cross(w2).norm(), w1.dot(w2)),
      1e-9,
      "continuation uses only the wire's swing, with no added twist");
    // A short segment gives no more than its share to a corner.
    near(WeldCorner.given(0.02, 0.020), WeldCorner.SHARE * 0.020, 1e-12, "a short segment gives its share");
    near(WeldCorner.given(0.02, 0.2), 0.02, 1e-12, "a long segment gives the whole turn");
    check(WeldCorner.given(0.0, 0.2) == 0.0, "no turn takes nothing from a segment");
  }

  /**
   * The cell: the torch is a bar behind the wire tip (along -Z of the tool frame) with a neck sticking out to the tool's
   * +X; a table below the seam; and, when `wall` is given, a wall as a fixed body beside the seam's end.
   */
  static function cell(wallX:Null<Float>):{
    planner:WeldPathPlanner,
    clearance:CollisionClearance,
    start:Array<Float>
  } {
    final made = arm();
    final d6 = 0.0823;
    final start = [0.0, -1.5708, 1.5708, -1.5708, -1.5708, 0.0];
    final fixture = CollisionFixture(made.arm, start);
    fixture.mechanism("torch", "wrist_3_link", box(-0.012, 0.012, d6 - 0.012, d6 + 0.012, -0.14, -0.03), true);
    fixture.mechanism("neck", "wrist_3_link", box(0.0, 0.10, d6 - 0.012, d6 + 0.012, -0.14, -0.10), true);
    fixture.fixture("table", box(-0.8, 0.8, -0.8, 0.8, -0.1, 0.0), true);
    if (wallX != null) fixture.fixture("wall", box(wallX, wallX + 0.05, 0.05, 0.35, 0.0, 0.5), false);
    final clearance = fixture.clearance();
    final solver = ManipulatorKinematics(made.arm, 1e-8);
    solver.preferTargetOrientation = true;
    final planner = WeldPathPlanner(solver,
      IkTolerance(2e-4, 1e-3, 300, 0.03),
      [for (_ in 0...6) 3.0],
      WRIST,
      clearance);
    return {planner: planner, clearance: clearance, start: start};
  }

  /** A straight seam along +X at height 0.15, the wire pointing down. */
  static function seam():WeldPlan {
    final down = Quat.fromAxisAngle(Vec3(1.0, 0.0, 0.0), Math.PI);
    return WeldPlan.straight(Transform3.from(Vec3(0.35, 0.2, 0.15), down),
      Transform3.from(Vec3(0.45, 0.2, 0.15), down),
      PARAMETERS);
  }

  static function testRollAvoidsTheWall():Void {
    final free = cell(null);
    final open = free.planner.plan(seam(), free.start);
    near(open.rolls[0], 0.0, 1e-9, "with nothing beside it the torch keeps the seam frame's own roll");
    check(open.entry.name == "along the wire", 'it comes in along the wire (${open.entry.name})');
    check(open.checked > 20, 'every pose along the way was checked (${open.checked})');
    // A wall 30 mm past the seam's end, on the side the neck points to at roll 0: the neck would hit it, the other side is clear.
    final walled = cell(0.48);
    final turned = walled.planner.plan(seam(), walled.start);
    check(Math.abs(turned.rolls[0]) > 0.5,
      'beside a wall the torch is rolled so that its neck points away (${turned.rolls[0]} rad)');
    println('weld planning: open seam roll ${open.rolls[0]} via "${open.entry.name}", ${open.checked} poses; beside a wall roll ${turned.rolls[0]}, ${turned.checked} poses');
    check(turned.checked > open.checked / 2,
      'and the rolls tried before it were checked too (${turned.checked} poses)');
  }

  static function testEntryBranchReachesTheWholeWeld():Void {
    final planner = WeldPathPlanner(EntryBranchFixture(), IkTolerance(2e-4, 1e-3, 300, 0.03), [3.0], WRIST);
    final planned = planner.plan(seam(), [0.0]);
    check(planned.entry.joints[0] == 1.0,
      "entries that only reach the start are replaced by a later IK branch that reaches the whole seam");
    near(planned.rolls[0], 0.0, 1e-9, "choosing the other entry branch keeps the requested weld orientation");
  }

  static function testCollidingWeldIsRefused():Void {
    // A wall right at the seam's end: no roll takes the neck and the torch clear of it, nor any way in or out.
    final tight = cell(0.452);
    var message:Null<String> = null;
    try tight.planner.plan(seam(), tight.start) catch (error:Exception) message = '$error';
    check(message != null, "a weld that cannot be done clear of the wall is refused");
    final text = message ?? "";
    check(text.contains("wall") && (text.contains("torch") || text.contains("neck")),
      'the reason names the parts: $text');
    check(text.contains("mm") && text.contains("tip "), 'and the pose of the tip: $text');
    println('weld planning: refused: $text');
  }

  static function testClosedRunChoosesAReachableCorner():Void {
    final rotation = seam().start().rotation();
    final points = [
      Vec3(0.35, 0.2, 0.15),
      Vec3(0.45, 0.2, 0.15),
      Vec3(0.45, 0.3, 0.15),
      Vec3(0.35, 0.3, 0.15)
    ];
    final segments = [for (i in 0...4) materia.process.skill.WeldPlan.WeldSegment(Transform3.from(points[i], rotation),
      Transform3.from(points[(i + 1) % 4], rotation),
      'side$i')];
    final requested = WeldPlan(segments, PARAMETERS);
    final planner = WeldPathPlanner(EntryCornerFixture(), IkTolerance(2e-4, 1e-3, 300, 0.03), [3.0], WRIST);
    final planned = planner.plan(requested, [0.0]);
    check(planned.plan.segments[0].name == "side1", "a closed run may start at the next reachable corner");
    check([for (segment in planned.plan.segments) segment.name].join(",") == "side1,side2,side3,side0",
      "every seam keeps its direction and is welded exactly once");
    near(planned.plan.length(), requested.length(), 1e-9, "changing the entry corner preserves the deposited length");
    check(requested.segments[0].name == "side0", "planning leaves the CAD mission unchanged");
  }

  static function testBranchJumpIsRefused():Void {
    final planner = WeldPathPlanner(BranchJumpFixture(), IkTolerance(2e-4, 1e-3, 300, 0.03), [3.0], WRIST);
    var message = "";
    try planner.plan(seam(), [0.0]) catch (error:Exception) message = '$error';
    check(message.contains("IK branch discontinuity"),
      "reachable individual poses with a joint branch jump are refused before welding");
  }

  static function testCompiledMotionRejectsAnEntry():Void {
    var calls = 0;
    final planner = WeldPathPlanner(ContinuousBranchFixture(),
      IkTolerance(2e-4, 1e-3, 300, 0.03), [3.0], WRIST, null, null, (planned,
      start) -> {
        calls++;
        if (planned.entry.joints[0] < 1.0) throw "The compiler rejects this entry branch";
        return materia.motion.robot.CompiledProgram([], []);
      });
    final planned = planner.plan(seam(), [0.0]);
    check(calls == 3, "each complete candidate is compiled before it can be accepted");
    check(planned.entry.joints[0] == 1.0, "a compiler rejection tries a different entry before starting the weld");
  }

  static function testEntryUsesTheCurrentConfiguration():Void {
    final solver = CurrentEntryFixture();
    final planner = WeldPathPlanner(solver, IkTolerance(2e-4, 1e-3, 300, 0.03), [3.0], WRIST);
    final planned = planner.plan(seam(), [0.3]);
    near(planned.entry.joints[0],
      0.3,
      1e-9,
      "the current arm configuration can reach an entry missed by broad IK sampling");
    check(solver.discoveries == 0, "a fully proved current branch avoids global IK discovery");
  }

  static function testBlockedJointEntrySkipsDownstreamRolls():Void {
    for (op in [0, 1]) testBlockedEntryOperation(op);
  }

  static function testBlockedEntryOperation(op:Int):Void {
    final made = arm();
    final clearance = EntryTrajectoryClearance(made.arm);
    var calls = 0;
    final straight = seam();
    final middle = Transform3.from(Vec3(0.4, 0.2, 0.15), straight.start().rotation());
    final requested = WeldPlan([
      materia.process.skill.WeldPlan.WeldSegment(straight.start(), middle, "first"),
      materia.process.skill.WeldPlan.WeldSegment(middle, straight.stop(), "second")
    ],
      PARAMETERS);
    final planner = WeldPathPlanner(EntryTrajectorySolver(),
      IkTolerance(2e-4, 1e-3, 300, 0.03), [3.0], WRIST, clearance, null, (planned,
      start) -> {
        calls++;
        // The sampled entry sweep clears, but the compiler's actual entry
        // passes through the obstacle on the first two entry branches.
        final q = planned.entry.joints[0] < 1.0 ? 3.0 : 1.0;
        final trajectory = materia.motion.trajectory.Trajectory.generateStateToState({
          position: [q],
          velocity: [0.0],
          acceleration: [0.0]
        },
          [q + 0.001],
          {velocity: [3.0], acceleration: [2.0], jerk: [100.0]});
        final limits = materia.motion.trajectory.ValidationLimits(1, std.Int64.ofInt(1), std.Int64.ofInt(1));
        final plan = materia.motion.trajectory.ExecutionPlan.create(trajectory,
          limits,
          std.Int64.ofInt(1),
          {positions: [q], velocities: [0.0], accelerations: [0.0]},
          {position: [0.01], velocity: [0.01], acceleration: [0.01]});
        trajectory.dispose();
        return materia.motion.robot.CompiledProgram([materia.motion.robot.ProgramBlock([plan], [op], null)], []);
      });
    final planned = planner.plan(requested, [0.0]);
    check(calls == 3, 'blocked entry operation $op is checked once, regardless of downstream seam rolls');
    check(planned.entry.joints[0] == 1.0, "a blocked compiled entry advances to a clear entry branch");
    check(planned.plan.segments.length == 2, "entry pruning preserves every seam in the accepted run");
  }

  static function testReverseTravelPreservesThePushAngle():Void {
    final down = seam().start().rotation();
    final tilted = Quat.fromAxisAngle(Vec3(0.0, 1.0, 0.0), -0.17453292519943295).multiply(down);
    final requested = WeldPlan.straight(Transform3.from(seam().start().translation(), tilted),
      Transform3.from(seam().stop().translation(), tilted),
      PARAMETERS);
    final planner = WeldPathPlanner(EntryCornerFixture(), IkTolerance(2e-4, 1e-3, 300, 0.03), [3.0], WRIST);
    final planned = planner.plan(requested, [0.0]);
    near(planned.plan.start().translation().x,
      requested.stop().translation().x,
      1e-9,
      "a seam may enter from its other reachable endpoint");
    near(planned.plan.stop().translation().x,
      requested.start().translation().x,
      1e-9,
      "reversed travel deposits the whole seam");
    final before = tilted.rotate(Vec3(0.0, 0.0, 1.0));
    final after = planned.plan.start().rotation().rotate(Vec3(0.0, 0.0, 1.0));
    near(after.x, -before.x, 1e-9, "reversing travel reverses the push component of the wire");
    near(after.z, before.z, 1e-9, "and preserves the wire's work angle in the face cross-section");
  }

  static function near(actual:Float, expected:Float, tolerance:Float, message:String):Void {
    assertions++;
    if (!(Math.abs(actual - expected)
      <= tolerance)) {
      throw 'Assertion failed: $message (expected $expected, got $actual)';
    }
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'Assertion failed: $message';
  }
}

/** Three reachable entry branches; only the third can reach the last half of the seam. */
private class EntryBranchFixture implements materia.motion.kinematics.KinematicsSolver {
  public function new() {}
  public function jointCount():Int return 1;
  public function affineMap():Null<materia.motion.kinematics.AffineJointMap> return null;
  public function fork():materia.motion.kinematics.KinematicsSolver return this;
  public function forward(q:Array<Float>):Transform3 throw "The fixture only solves poses";
  public function sampleCandidates(target:Transform3,
      maxCount:Int,
      tolerance:IkTolerance,
      ?freedom:materia.motion.path.OrientationPolicy):Array<Array<Float>> return [
        [0.0],
        [0.5],
        [1.0]
      ];
  public function solvePose(target:Transform3,
      seed:Array<Float>,
      tolerance:IkTolerance,
      ?freedom:materia.motion.path.OrientationPolicy):Null<Array<Float>> return (seed[0] < 1.0
    && target.x >= 0.4) ? null : seed.copy();
  public function solveDifferential(q:Array<Float>,
      twist:materia.motion.kinematics.Twist6,
      ?redundancyRate:Array<Float>,
      ?freedom:materia.motion.path.OrientationPolicy):Null<Array<Float>> throw "The fixture only solves poses";
  public function solvePath(request:materia.motion
    .kinematics.PathRequest):Array<Null<Array<Float>>> throw "The fixture only solves poses";
}

/** The weld poses are reachable, but an approach is available only on the far side of the perimeter. */
private class EntryCornerFixture extends EntryBranchFixture {
  public function new() super();
  override public function sampleCandidates(target:Transform3,
      maxCount:Int,
      tolerance:IkTolerance,
      ?freedom:materia.motion.path.OrientationPolicy):Array<Array<Float>> return target.x >= 0.4 ? [[1.0]] : [];
}

/** Each pose has an IK answer, but reaching the second half requires a discontinuous joint change. */
private class BranchJumpFixture extends EntryBranchFixture {
  public function new() super();
  override public function solvePose(target:Transform3,
      seed:Array<Float>,
      tolerance:IkTolerance,
      ?freedom:materia.motion.path.OrientationPolicy):Null<Array<Float>> return [seed[0] + (target.x >= 0.4
    ? 1.0 : 0.0)];
}

private class ContinuousBranchFixture extends EntryBranchFixture {
  public function new() super();
  override public function solvePose(target:Transform3,
      seed:Array<Float>,
      tolerance:IkTolerance,
      ?freedom:materia.motion.path.OrientationPolicy):Null<Array<Float>> return seed.copy();
}

private class CurrentEntryFixture extends ContinuousBranchFixture {
  public var discoveries:Int = 0;
  public function new() super();
  override public function sampleCandidates(target:Transform3,
      maxCount:Int,
      tolerance:IkTolerance,
      ?freedom:materia.motion.path.OrientationPolicy):Array<Array<Float>> {
    discoveries++;
    return [];
  }
}

private class EntryTrajectorySolver extends ContinuousBranchFixture {
  public function new() super();
  override public function forward(q:Array<Float>):Transform3 return Transform3(0.35,
    0.2,
    0.19,
    0,
    0,
    0,
    1);
}

/**
 * A clearance world with one obstacle: the torch is too close to an upright wherever joint 0 exceeds 2 rad.
 * Process planning asks it for poses and sampled sweeps only; anything else fails the test loudly.
 */
private class EntryTrajectoryClearance implements materia.robot.manipulation.ClearanceWorld {
  final arm:materia.robot.manipulation.KinematicGroup;

  public function new(arm:materia.robot.manipulation.KinematicGroup) this.arm = arm;

  public function group():materia.robot.manipulation.KinematicGroup return arm;
  public function distanceBetween(q:Array<Float>, first:String, second:String):Float return unused("distanceBetween");

  public function violation(q:Array<Float>, ?contact:Bool,
      ?wanted:Float, ?displacements:Array<Float>):Null<materia.robot.manipulation.ClearanceViolation> return q[0] > 2.0
    ? {
      a: "torch", b: "upright", distance: 0.002, required: 0.003
    }
    : null;

  public function sweep(from:Array<Float>,
      to:Array<Float>,
      ?contact:Bool,
      ?maxJointStep:Float,
      ?wanted:Float,
      ?contactAt:(Array<Float>) -> Bool,
      ?endpointsChecked:Bool):Null<materia.robot.manipulation.ClearanceViolation> {
    final step:Float = maxJointStep ?? 0.02;
    var steps = 1;
    final inner = endpointsChecked == true;
    for (joint in 0...from.length) {
      steps = Math.max(steps,
        Math.ceil(Math.abs(to[joint] - from[joint]) / step)).toInt();
    }
    for (k in (inner ? 1 : 0)...(inner ? steps : steps + 1)) {
      final found = violation([for (joint in 0...from.length) from[joint] + (to[joint] - from[joint]) * k / steps]);
      if (found != null) return found;
    }
    return null;
  }

  public function closest(q:Array<Float>,
      ?contact:Bool, ?wanted:Float):Null<materia.robot.manipulation.ClearanceViolation> return unused("closest");
  public function closestSweep(from:Array<Float>, to:Array<Float>, ?contact:Bool,
      ?maxJointStep:Float,
      ?wanted:Float):Null<materia.robot.manipulation.ClearanceViolation> return unused("closestSweep");
  public function motionEnvelope(lower:Array<Float>,
      upper:Array<Float>):materia.kinematics.ClearanceMotionEnvelope return unused("motionEnvelope");
  public function displacementBounds(q:Array<Float>,
      errors:Array<Float>):Array<Float> return unused("displacementBounds");
  public function tcpDisplacementBound(q:Array<Float>, errors:Array<Float>):Float return unused("tcpDisplacementBound");
  public function auditDisplacement(q:Array<Float>,
      perturbed:Array<Float>,
      errors:Array<Float>,
      ?envelope:materia.kinematics.ClearanceMotionEnvelope):Float return unused("auditDisplacement");
  public function withGroup(group:materia.robot.manipulation.KinematicGroup):materia.robot
    .manipulation.ClearanceWorld return EntryTrajectoryClearance(group);
  public function pairCount():Int return 1;
  public function bodyCount():Int return 2;
  public function movingNames():Array<String> return ["torch"];

  static function unused<T>(query:String):T throw 'The entry-trajectory fixture does not answer $query';
}

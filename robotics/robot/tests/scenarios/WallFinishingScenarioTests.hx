package materia.robot.scenarios;

import RobotKitRuntime;
import materia.motion.planner.SimplePathTiming;
import materia.motion.robot.PlanningLimits;
import materia.motion.robot.ProgramCompiler;
import materia.process.manipulation.WorkPatchPlanner;
import materia.process.motion.SurfacePlanRunner;
import materia.process.perception.SimulatedSurfaceScanner;
import materia.process.perception.SurfaceRegistration;
import materia.process.work.CoverageMap;
import materia.process.work.Polygon2;
import materia.process.work.Provenance;
import materia.process.work.SourceKind;
import materia.process.work.WorkSurface;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.autonomy.skill.GoTo;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotSnapshot;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Sensor;
import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.Navigator;
import materia.robot.navigation.OccupancyCell;
import materia.robot.navigation.OccupancyGrid2;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.robot.recording.McapRecordingReader;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.ReplayRobot;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.HolonomicDrivePlant;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationTruthLocalization;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import materia.robot.spatial.SpatialOps;
import materia.robot.tool.ChannelToolAdapter;
import materia.robot.tool.SimulatedSprayer;
import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.Int64;

/**
 * M9 acceptance test: a simulated wall-finishing robot (omni base + UR-class
 * 6R arm + sprayer + scanner) end to end: design WorkSurface -> scan ->
 * registration -> patch plan -> navigate -> execute -> coverage ->
 * verification, cross-checked against the simulator's own FK, then recorded
 * to MCAP and replayed.
 *
 * The "BIM wall" is built directly as a WorkSurface here rather than through
 * `machinekit/cadbridge` (see ARCHITECTURE.md "Simulated wall-finishing robot
 * (M9)"): robot/tests stays part of the CAD-agnostic core, matching
 * `robotkit/haxeon.toml`'s own nativekit-only dependency. A separate
 * BIM-wall-to-patch-plan end-to-end check lives in
 * `machinekit/cadbridge/tests`.
 *
 * `runScenario` also drives the same scenario against the MuJoCo backend
 * (`runMuJoCo`/`testSimulatedWallFinishingScenarioMuJoCo`, backend = 1),
 * with coverage/tracking-error acceptance loosened per the plan (coverage
 * >= 97%, TCP tracking error reported rather than held to the default
 * backend's exact-FK precision). `runMuJoCo` is not called from
 * `RobotWorldTests.main()`/`run()` — the standard `robot/tests` haxeon
 * project's native build has no MuJoCo support compiled in, so it is
 * exercised only by the separate `robot/tests/mujoco` haxeon project;
 * see ARCHITECTURE.md for why that needed its own CMake wrapper.
 */
class WallFinishingScenarioTests {
  static var assertions = 0;
  public static var lastDefaultBackendReport:String = "";
  public static var lastMuJoCoReport:String = "";

  public static function run():Int {
    assertions = 0;
    testSimulatedWallFinishingScenario();
    println('RobotKit wall-finishing scenario tests passed ($assertions assertions)');
    return assertions;
  }

  /**
   * Entry for `robot/tests/mujoco` (a separate haxeon project whose
   * native.cmake source is `robot/robotd/native-mujoco`, a thin CMake
   * wrapper that forces `NKSIM_BUILD_MUJOCO=ON` for just that project — see
   * ARCHITECTURE.md "Simulated wall-finishing robot (M9)"). Not called from
   * `RobotWorldTests.main()`/`run()`: the standard `robot/tests`
   * project's own native build has MuJoCo backend support compiled out, so
   * `new SimulationHarness(dt, substeps, 1)` there would throw `RK_ERROR_UNSUPPORTED`.
   */
  public static function runMuJoCo():Int {
    assertions = 0;
    testSimulatedWallFinishingScenarioMuJoCo();
    println('RobotKit wall-finishing MuJoCo scenario tests passed ($assertions assertions)');
    return assertions;
  }

  static function testSimulatedWallFinishingScenario():Void runScenario(0, 0.02, 1, true, 0.99);

  static function testSimulatedWallFinishingScenarioMuJoCo():Void runScenario(1, 0.01, 2, false, 0.97);

  static function runScenario(backend:Int,
      physicsTimestep:Float,
      physicsSubsteps:Int,
      strictFkCrossCheck:Bool,
      minCoverage:Float):Void {
    final fixture = buildWallFinishingRobotModel();
    final model = fixture.model;
    final manipulator = fixture.arm.withTool(fixture.flangeTTcp);
    final linkNames = [for (link in model.links) link.name];
    final jointNames = [for (joint in model.joints) joint.name];
    final blueprint = RobotRuntimeCompiler.compile(model, fixture.profile);
    // This synthetic DH arm has no authored collision meshes. The default
    // per-link bounds boxes overlap while the elbow folds during approach,
    // creating a false self-contact that blocks the planned MoveJ near 2.8 rad.
    // Keep collisions with the wall/environment, but do not infer self-contact
    // from those placeholder boxes in this fixture.
    blueprint.selfCollision = false;
    blueprint.channels.push(ProcessChannelDeclaration("surface.process", ProcessEventValue.Digital(false)));

    final simulationHarness = SimulationHarness(physicsTimestep, physicsSubsteps, backend);

    final simulation = simulationHarness.simulation;
    final recordingPath = '/tmp/robotkit-${std.process.Environment.id()}-wall-finishing-backend$backend.mcap';
    final writer = McapRobotRecording(recordingPath, 4 * 1024 * 1024);
    final runtime = simulation.addRobot(blueprint);
    final sourceRobot = SimulatedRobot("wall-finishing-robot", runtime, model.name, linkNames, jointNames);
    final robot = RecordingRobot(sourceRobot, writer);

    final base = MobileBase.fromBlueprint(robot, blueprint);
    final plant = HolonomicDrivePlant(simulationHarness, 0, base);
    final localization = SimulationTruthLocalization(simulation, 0, "map", "base");
    final navigation = Navigation(base, localization, 0.2, 0.3, 1.0);
    final grid = OccupancyGrid2(0.1, Pose2(-2.0, -2.0), 40, 40, "map", OccupancyCell.Free);
    final baseFootprint = base.footprint;
    if (baseFootprint == null) throw "Wall-finishing model did not provide a base footprint";
    final costmap = Costmap2(grid, baseFootprint.radius);
    final navigator = Navigator(navigation, AStarPlanner(costmap), costmap);

    var tick = 0;
    final timestep = physicsTimestep;
    final seed = [0.2, -1.0, 1.3, -0.3, 0.5, 0.0];
    // Hold the arm at its seed configuration from the very first tick.
    // Nothing else commands the arm during navigation between patches, and
    // the default backend's purely kinematic joint placement (M8.5 F4) never
    // drifts an uncommanded joint away from its rest value -- but MuJoCo has
    // real dynamics, so an uncommanded joint free-falls under gravity while
    // the base drives to each patch, eventually exceeding these joints'
    // velocity envelope. A real robot would not let its arm flail while
    // driving between patches either.
    robot.submit(RobotCommand.JointTargets(manipulator.toJointTargets(seed), null));
    var latestSnapshot:RobotSnapshot = plant.step(Int64.ofInt(tick++));
    localization.update(latestSnapshot);

    // -- design WorkSurface (stands in for a BIM wall face; see class doc) --
    // A small exclusion relative to the wall keeps RasterToolpathGenerator's
    // conservative pullback margin around it (documented in ARCHITECTURE.md,
    // materia.robot.work) a small fraction of the total allowed area, so the
    // >= 99% coverage target is reachable without an enormous raster.
    final boundary = Polygon2([
      Vec2(-0.5, -0.15),
      Vec2(0.5, -0.15),
      Vec2(0.5, 0.15),
      Vec2(-0.5, 0.15)
    ]);
    final exclusion = Polygon2([
      Vec2(0.08, -0.01),
      Vec2(0.1, -0.01),
      Vec2(0.1, 0.01),
      Vec2(0.08, 0.01)
    ]);
    // Surface-local Y (vertical) maps to map Z. WorkPatchPlanner's own
    // candidate search has no notion of a separate wheeled-base height: the
    // 3D candidate pose it verifies reachable (before `.toPose2()` drops Z
    // for navigation) sits at map Z = translation.z + patchCenterY exactly,
    // and HolonomicDrivePlant keeps the chassis at its authored map Z = 0. With
    // the boundary centered at local Y = 0 (patchCenterY = 0) and this
    // translation's Z = 0, those two heights coincide exactly, so the
    // candidate WorkPatchPlanner verified reachable is the same one the real
    // (ground-level) chassis actually executes from -- no separate "floor"
    // is modelled in this synthetic map frame, so there is no inconsistency
    // in the wall's local Y range spanning both sides of Z = 0.
    final mapTSurfaceRotation = Quat.fromColumnMajorMatrix([0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0]);
    final mapTSurface = Transform3.from(Vec3(-0.47, 0.0, 0.0), mapTSurfaceRotation);
    final design = WorkSurface("finish-wall", "map", mapTSurface, boundary, [exclusion], {
      tolerance: 0.002,
      materialTag: "gypsum",
      provenance: Provenance("bim:wall-1", SourceKind.Design)
    });

    // -- scan --
    final trueOffset = Transform3.from(Vec3(0.0, 0.0, 0.004), Quat.fromAxisAngle(Vec3(0.0, 1.0, 0.0), 0.005));
    final cloud = SimulatedSurfaceScanner.scan(design,
      trueOffset,
      0.002,
      0.02,
      0.0005,
      42,
      latestSnapshot.sourceTimestampNs);
    check(cloud.size() > 100, 'Simulated scan samples the design surface (got ${cloud.size()} points)');

    // -- registration --
    final registration = SurfaceRegistration.register(design, cloud, 42, 500, 0.02);
    check(registration.accepted, 'Registration accepts the injected offset (${registration.rejectionReason})');
    check(Math.abs(registration.translationCorrection - 0.004) < 0.001,
      'Registration recovers the injected 4mm offset (got ${registration.translationCorrection})');
    final registered = registration.registered;
    if (registered == null) throw "Registration did not produce a registered surface";
    // The registered surface's own frame_T_surface (design's transform
    // composed with the recovered correction) is the actual map_T_surface
    // WorkPatchPlanner/ReachabilityChecker/execution must agree on -- not
    // the uncorrected design transform, which differs by the (small)
    // injected registration offset.
    final registeredMapTSurface = registered.frame_T_surface;

    // -- patch plan --
    final plan = WorkPatchPlanner.plan(registered, registeredMapTSurface, manipulator, seed, {
      maxPatchWidth: 0.35,
      toolWidth: 0.06,
      overlap: 0.2,
      standoff: 0.03,
      feedRate: 0.05,
      leadInOut: 0.0,
      standoffDistanceMin: 0.4,
      standoffDistanceMax: 0.55
    }, {
      standoffSteps: 4,
      lateralSteps: 5,
      clearance: 0.05
    });
    check(plan.patches.length >= 1, "Wall splits into at least one patch");
    check(plan.fullyPlanned, "Every patch is fully reachable from its chosen base pose");

    final coverage = CoverageMap(registered, 0.01);
    var maxPositionTrackingError = 0.0;
    final trackingErrors:Array<Float> = [];
    final sprayer = SimulatedSprayer();
    final planRunner = SurfacePlanRunner.create(robot, manipulator, () -> {
      final batch = runtime.pollEvents();
      for (event in batch.events) writer.recordProcessEvent(robot.id(), event);
      return batch;
    }, 0.03, PlanningLimits.ofGroup(manipulator, null, 0.3), 0.6, {cartesianResolution: 0.02});
    final adapter = ChannelToolAdapter();
    adapter.bindSprayerFlow("surface.process", sprayer, 0.3);

    var timingCompared = false;
    for (patch in plan.patches) {
      // -- navigate --
      // Tight tolerances keep the achieved base pose close to the candidate
      // WorkPatchPlanner verified reachable, since that check used the exact
      // candidate pose with no navigation slack.
      final goal = NavigationGoal(patch.basePose, "map", 0.003, 0.005);
      final runner = SkillRunner();
      final goTo = GoTo(navigator, goal, snapshot -> {
        latestSnapshot = snapshot;
        localization.update(snapshot);
        return PerceptionSnapshot();
      });
      var status = runner.start(goTo);
      var navSteps = 0;
      // A fixed tick budget must scale with the timestep so every backend
      // gets the same simulated-time budget to converge (the MuJoCo run
      // uses a smaller physicsTimestep, per the plan's `new SimulationHarness(0.01,
      // 2, 1)`, so it needs proportionally more ticks for the same 40s).
      final maxNavSteps = (40.0 / timestep).toInt();
      while ((switch (status) {
        case SkillStatus.Running: true;
        default: false;
      }) && navSteps < maxNavSteps) {
        final snapshot = plant.step(Int64.ofInt(tick++));
        latestSnapshot = snapshot;
        localization.update(snapshot);
        status = runner.update(snapshot, timestep);
        navSteps++;
      }
      check((switch (status) {
        case SkillStatus.Succeeded: true;
        default: false;
      }), 'Base navigates to patch base pose (status $status)');
      // Let the runtime finish the navigation stop before submitting the arm
      // plan. MuJoCo can need several owner cycles to settle the stop ramp.
      var stopSteps = 0;
      do {
        latestSnapshot = plant.step(Int64.ofInt(tick++));
        localization.update(latestSnapshot);
        stopSteps++;
      } while (latestSnapshot.safety != RobotKitRuntimeConstants.RK_SAFETY_READY
        && stopSteps < (2.0 / timestep).toInt());
      check(latestSnapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_READY,
        "Base stop finishes before the patch plan");

      // -- execute --
      final localizationState = localization.state();
      if (localizationState == null) throw "Wall-finishing scenario lost localization after navigation";
      final achieved = localizationState.pose;
      final actualBaseTransform = SpatialOps.fromPose2(achieved, 0.0);
      final baseTWork = actualBaseTransform.inverse().compose(registeredMapTSurface);

      if (backend == 0 && !timingCompared) {
        final program = planRunner.programForPatch(patch, baseTWork, seed);
        final toppraCompiler = planRunner.motion.compiler;
        final simpleCompiler = ProgramCompiler(toppraCompiler.solver,
          toppraCompiler.limits,
          toppraCompiler.frameId,
          {
            maxVelocity: toppraCompiler.maxVelocity,
            maxAcceleration: toppraCompiler.maxAcceleration,
            maxJerk: toppraCompiler.maxJerk,
            jerkProvenance: toppraCompiler.jerkProvenance,
            startTolerances: toppraCompiler.startTolerances
          },
          {
            timing: SimplePathTiming(),
            cartesianResolution: 0.01,
            maxJointJump: toppraCompiler.maxJointJump,
            positionTolerance: toppraCompiler.positionTolerance,
            orientationTolerance: toppraCompiler.orientationTolerance,
            ikTolerance: toppraCompiler.ikTolerance
          });
        final initial = [for (index in planRunner.motion.jointIndices) robot.snapshot().positions.get(index)];
        final toppraProgram = toppraCompiler.compile(program, initial, Int64.ofInt(100000));
        final simpleProgram = simpleCompiler.compile(program, initial, Int64.ofInt(200000));
        var toppraSeconds = 0.0;
        var simpleSeconds = 0.0;
        for (block in toppraProgram.blocks) {
          for (planned in block.plans) toppraSeconds += planned.durationSeconds;
        }
        for (block in simpleProgram.blocks) {
          for (planned in block.plans) simpleSeconds += planned.durationSeconds;
        }
        toppraProgram.dispose();
        simpleProgram.dispose();
        // The 1 ms task-space check can require a denser Cartesian path;
        // allow a small timing spread between the two validated profiles.
        check(toppraSeconds <= simpleSeconds * 1.05,
          'TOPP-RA patch cycle time $toppraSeconds exceeds simple timing $simpleSeconds');
        timingCompared = true;
      }

      // Execute the complete patch as validated plans. Process records, not
      // host step indices, drive the simulated sprayer.
      if (std.process.Environment.variable("PROCESS_PATH_BENCHMARK") == "1") {
        // runPatch starts a lookahead worker; its return time only measures startup.
        // Measure a complete synchronous compilation of the identical patch instead.
        final planningStarted = std.time.Clock.unixTime();
        final solvesBefore = planRunner.manipulator.numericSolveCount();
        final benchmarkProgram = planRunner.programForPatch(patch, baseTWork, seed);
        final benchmarkInitial =
          [for (index in planRunner.motion.jointIndices) robot.snapshot().setpointPositions.get(index)];
        final compiled = planRunner.motion.compiler.compile(benchmarkProgram, benchmarkInitial, Int64.ofInt(300000));
        var cycle = 0.0;
        for (block in compiled.blocks) {
          for (planned in block.plans) cycle += planned.durationSeconds;
        }
        println("PROCESS_PATH_RUN " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("example", std.json.JsonValue.Text("wall-finishing")),
          std.json.JsonField("backend", std.json.JsonValue.Integer(Int64.ofInt(backend))),
          std.json.JsonField("planningSeconds",
            std.json.JsonValue.Number(std.time.Clock.unixTime() - planningStarted)),
          std.json.JsonField("cycleSeconds", std.json.JsonValue.Number(cycle)),
          std.json.JsonField("numericIkSolves",
            std.json.JsonValue.Integer(Int64.ofInt(planRunner.manipulator.numericSolveCount() - solvesBefore)))
        ]))));
        compiled.dispose();
      }
      planRunner.runPatch(patch, baseTWork, seed);
      final planStartSnapshot = robot.snapshot();
      check(planRunner.running(),
        'Patch plan starts (${planRunner.failure()}, safety=${planStartSnapshot.safety}, active=${planStartSnapshot.trajectoryActive}, queue=${planStartSnapshot.trajectoryQueueDepth})');
      var eventCursor = 0;
      var timedEventsChecked = 0;
      var executeTicks = 0;
      var held = false;
      var resumed = false;
      var holdTicks = 0;
      var paintedWhileHeld = false;
      while (planRunner.running() && executeTicks < (180.0 / timestep).toInt()) {
        final snapshot = plant.step(Int64.ofInt(tick++));
        latestSnapshot = snapshot;
        localization.update(snapshot);
        planRunner.update(timestep);
        final fired = planRunner.firedEvents();
        while (eventCursor < fired.length) {
          final event = fired[eventCursor++];
          adapter.apply(event);
          if (event.cause == RobotKitRuntimeConstants.RK_EVENT_SCHEDULED && Int64.compare(snapshot.activePlanId,
            event.planId) == 0) {
            final offset = Int64.toFloat(Int64.sub(snapshot.trajectoryTimeNs, event.scheduledTimeNs)) * 1e-9;
            check(offset >= -1e-6 && offset <= timestep + 1e-6,
              'Spray event follows path position within one owner cycle ($offset s)');
            timedEventsChecked++;
          }
        }
        if (backend == 0 && !held && sprayer.flow() > 0.0
          && planRunner.motion.progress().op == 2 && planRunner.motion.progress().pathDistance > 0.05) {
          planRunner.hold();
          held = true;
        } else if (held && !resumed) {
          holdTicks++;
          if (holdTicks > 1 && sprayer.flow() > 0.0) paintedWhileHeld = true;
          if (holdTicks >= 30) {
            planRunner.resume();
            resumed = true;
          }
        }

        final reportedQ = [for (i in 0...6) snapshot.positions.get(3 + i)];
        final wrist3FromSim = simulation.linkPose(0, WRIST3_LINK_INDEX);
        final wrist3FromSimTransform = Transform3.fromArrays(wrist3FromSim.position, wrist3FromSim.rotation);
        final tcpFromSim = wrist3FromSimTransform.compose(fixture.linkTFlange).compose(fixture.flangeTTcp);
        final basePoseNow = simulation.robotPose(0);
        final baseTransformNow = Transform3.fromArrays(basePoseNow.position, basePoseNow.rotation);
        final tcpFromFk = baseTransformNow.compose(manipulator.tcpPose(reportedQ));
        final positionError = tcpFromSim.translation().sub(tcpFromFk.translation()).norm();
        trackingErrors.push(positionError);
        maxPositionTrackingError = Math.max(maxPositionTrackingError, positionError);
        if (sprayer.flow() > 0.0) {
          final surfacePoint = registeredMapTSurface.inverse().compose(tcpFromFk);
          coverage.markFootprint(Vec2(surfacePoint.translation().x, surfacePoint.translation().y), 0.03);
        }
        executeTicks++;
      }
      check(planRunner.completed(), 'Patch plans finish (${planRunner.failure()}, ticks=$executeTicks)');
      check(timedEventsChecked > 0, "Patch checks scheduled spray timing");
      if (backend == 0) {
        check(held && resumed, "FollowPath holds and resumes mid-patch");
        check(!paintedWhileHeld, "No paint is applied during the hold");
      }

    }

    if (strictFkCrossCheck) {
      // Default backend applies joint targets exactly (no dynamics), so the
      // simulator's own link pose must match RobotKit's FK to numerical
      // precision -- this is the cross-check the plan requires between
      // SimKit and materia.robot.manipulation's forward kinematics.
      check(maxPositionTrackingError < 1e-6,
        'Simulator link pose matches base pose . FK(reported joints) . flange_T_tcp (max error $maxPositionTrackingError)');
    } else {
      // MuJoCo has real per-joint computed-torque dynamics and finite
      // settling time (M8.5 F2), so commanded and observed joint positions
      // never match exactly; a loose sanity bound still catches an actuator
      // regression (e.g. a stalled or diverging joint) without asserting
      // simulator-vs-FK agreement to default-backend precision.
      check(maxPositionTrackingError < 0.02,
        'Simulator link pose stays within a loose sanity bound of base pose . FK(reported joints) . flange_T_tcp (max error $maxPositionTrackingError)');
    }

    final coverageFraction = coverage.coverageFraction();
    final exclusionCoverageFraction = coverage.exclusionCoverageFraction();
    check(coverageFraction >= minCoverage,
      'Observed coverage reaches the design target (got $coverageFraction, need >= $minCoverage)');
    check(exclusionCoverageFraction < 0.01,
      'No process-on footprint touches the excluded opening (got $exclusionCoverageFraction)');
    var rms = 0.0;
    for (value in trackingErrors) rms += value * value;
    rms = trackingErrors.length == 0 ? 0.0 : Math.sqrt(rms / trackingErrors.length);
    final report = 'coverage=$coverageFraction exclusionCoverage=$exclusionCoverageFraction '
      + 'trackingMax=$maxPositionTrackingError trackingRms=$rms '
      + 'registrationTranslation=${registration.translationCorrection} '
      + 'registrationRotation=${registration.rotationCorrectionRadians}';
    if (std.process.Environment.variable("PROCESS_PATH_BENCHMARK")
      == "1") {
      println("PROCESS_PATH_QUALITY "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("example", std.json.JsonValue.Text("wall-finishing")),
          std.json.JsonField("backend", std.json.JsonValue.Integer(Int64.ofInt(backend))),
          std.json.JsonField("coverage", std.json.JsonValue.Number(coverageFraction)),
          std.json.JsonField("exclusionCoverage", std.json.JsonValue.Number(exclusionCoverageFraction)),
          std.json.JsonField("trackingMaxMetres", std.json.JsonValue.Number(maxPositionTrackingError)),
          std.json.JsonField("trackingRmsMetres", std.json.JsonValue.Number(rms))
        ]))));
    }
    if (backend == 0) {
      lastDefaultBackendReport = report;
      println('M9 default-backend scenario: $report');
    } else {
      lastMuJoCoReport = report;
      println('M9 MuJoCo scenario: $report');
    }

    check(robot.recordingError == null, "recording adapter preserves an error-free wall-finishing run");
    writer.close();
    final recording = McapRecordingReader.load(recordingPath);
    check(recording.commands.length > 3 && recording.snapshots.length > 3,
      "MCAP stores the wall-finishing command batches and observation stream");

    // -- replay: re-run the same command stream against a ReplayRobot --
    final replayDescription = RobotDescription("wall-finishing-robot",
      "recorded wall-finishing robot",
      linkNames,
      jointNames);
    final replayCapabilities = RobotCapabilities("wall-finishing-robot",
      jointNames.length,
      [
        materia.robot.core.JointTargetMode.Position,
        materia.robot.core.JointTargetMode.Velocity,
        materia.robot.core.JointTargetMode.Effort
      ],
      materia.robot.core.ExecutionCapabilities.unavailable(),
      materia.robot.core.TimingCapabilities(false, false, materia.trajectory.validation.ValidationGuarantee.Unchecked));
    final replay = ReplayRobot("wall-finishing-robot", recording, replayDescription, replayCapabilities);
    for (command in recording.commands) {
      replay.submit(command);
      replay.advance();
    }
    check(replay.generatedCommands.commands.length == recording.commands.length,
      "replay reproduces every recorded plan and mobile base command");
    var commandsMatch = true;
    for (index in 0...recording.commands.length) {
      switch [recording.commands[index], replay.generatedCommands.commands[index]] {
        case [JointTargets(sourceTargets, _), JointTargets(replayTargets, _)]:
          if (sourceTargets.length != replayTargets.length) commandsMatch = false;
          else for (targetIndex in 0...sourceTargets.length) {
            if (sourceTargets[targetIndex].joint
              != replayTargets[targetIndex].joint || Math.abs(sourceTargets[targetIndex].target
              - replayTargets[targetIndex].target) > 1e-9) {
              commandsMatch = false;
            }
          }
        case [ExecutionPlan(source), ExecutionPlan(replayed)]:
          if (Int64.compare(source.planId, replayed.planId) != 0 || source.segments.length != replayed.segments.length
            || source.events.length != replayed.events.length) {
            commandsMatch = false;
          }
        case [Hold, Hold] | [Resume, Resume] | [Abort, Abort]:
          // Payloadless commands carry no extra fields to compare.
          {}
        case _:
          commandsMatch = false;
      }
    }
    check(commandsMatch, "replayed command batches exactly match the recorded wall-finishing run");
    replay.close();

    robot.close();
    simulationHarness.dispose();
    if (std.fs.Files.metadata(recordingPath).isOk()) std.fs.Files.delete(recordingPath).unwrap();
    if (std.fs.Files.metadata(recordingPath
      + ".incomplete.status").isOk()) {
      std.fs.Files.delete(recordingPath + ".incomplete.status").unwrap();
    }
  }

  // Link order fixed by buildWallFinishingRobotModel's addLink calls:
  // base(0), wheel0(1), wheel1(2), wheel2(3), shoulder_link(4),
  // upper_arm_link(5), forearm_link(6), wrist_1_link(7), wrist_2_link(8),
  // wrist_3_link(9).
  static inline final WRIST3_LINK_INDEX:Int = 9;

  /**
   * Omni base (three wheels at 120-degree intervals) + UR5-style 6R arm
   * (same published DH-equivalent offsets as KinematicsTests/PlacementTests'
   * fixture, attached directly to the base link) + sprayer flange offset +
   * a base-mounted lidar-kind "scanner" sensor.
   */
  static function buildWallFinishingRobotModel():{
    model:RobotModel,
    profile:materia.robot.profile.RobotProfile,
    arm:Manipulator,
    flangeTTcp:Transform3,
    linkTFlange:Transform3
  } {
    final profile = materia.robot.profile.RobotProfile();
    final model = RobotModel("wall-finishing-robot");
    final base = model.addLink(Link("base", "link/base"));

    final wheelRadius = 0.05;
    final baseRadius = 0.3;
    final wheelAngles = [Math.PI * 0.5, Math.PI * 0.5 + Math.PI * 2.0 / 3.0, Math.PI * 0.5 + Math.PI * 4.0 / 3.0];
    final wheelIds:Array<String> = [];
    for (i in 0...3) {
      final wheel = model.addLink(Link('wheel$i', 'link/wheel$i'));
      final joint = Joint('wheel$i-joint', JointType.Continuous, base, wheel, 'joint/wheel$i') {
        limits = JointLimits(-1000.0, 1000.0, 20.0, 1000.0, 1.0),
        parentFramePosition = [baseRadius * Math.cos(wheelAngles[i]), baseRadius * Math.sin(wheelAngles[i]), 0.0],
        axis = [0.0, 1.0, 0.0]
      };
      model.addJoint(joint);
      wheelIds.push(joint.id);
    }
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Holonomic(wheelIds, wheelRadius,
      baseRadius),
      0.4,
      0.6,
      0.5,
      1.0,
      0.5,
      0.5);

    final d1 = 0.089159,
      shoulderOffset = 0.13585,
      elbowOffset = -0.1197,
      a2 = 0.425,
      a3 = 0.39225,
      d4 = 0.10915,
      d5 = 0.09465,
      d6 = 0.0823;
    final linkNames = [
      "shoulder_link",
      "upper_arm_link",
      "forearm_link",
      "wrist_1_link",
      "wrist_2_link",
      "wrist_3_link"
    ];
    final links = [base].concat([for (name in linkNames) model.addLink(Link(name, 'link/$name'))]);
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
      final joint = model.addJoint(Joint(jointNames[i],
        JointType.Revolute,
        links[i],
        links[i + 1],
        'joint/${jointNames[i]}'));
      joint.parentFramePosition = offsets[i].toArray();
      joint.axis = axes[i];
      joint.limits.lower = -2.0 * Math.PI;
      joint.limits.upper = 2.0 * Math.PI;
      // Synthetic arm: retain the former runner assumption as an explicit fixture cap.
      joint.limits.velocity = 2.0;
      joint.limits.maxAcceleration = 0.3;
    }
    final flangeOffset = Vec3(0.0, d6, 0.0);
    final flange = model.addFrame(Frame("flange", links[6], "frame/flange"));
    flange.position = flangeOffset.toArray();
    final arm = Manipulator(model, base.id, flange.id, null, null, null, profile);

    final scannerFrame = model.addFrame(Frame("scanner mount", base, "frame/scanner"));
    scannerFrame.position = [0.3, 0.0, 0.1];
    final scanner = model.addSensor(Sensor("wall scanner", "lidar", 5.0, "sensor/scanner"));
    scanner.frame = scannerFrame;
    scanner.rayCount = 16;
    scanner.maxRange = 5.0;

    final flangeTTcp = Transform3.from(Vec3(0.0, 0.0, 0.08), Quat.identity());
    final linkTFlange = Transform3.from(flangeOffset, Quat.identity());
    return {model: model, profile: profile, arm: arm, flangeTTcp: flangeTTcp, linkTFlange: linkTFlange};
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}

package robotkit.scenarios;

import RobotKitRuntime;
import motionkit.planner.SimplePathTiming;
import motionkit.robot.PlanningLimits;
import motionkit.robot.ProgramCompiler;
import processkit.manipulation.WorkPatchPlanner;
import processkit.motion.SurfacePlanRunner;
import processkit.perception.SimulatedSurfaceScanner;
import processkit.perception.SurfaceRegistration;
import processkit.work.CoverageMap;
import processkit.work.Polygon2;
import processkit.work.Provenance;
import processkit.work.SourceKind;
import processkit.work.WorkSurface;
import robotkit.autonomy.mobile.MobileBase;
import robotkit.autonomy.skill.GoTo;
import robotkit.core.RobotCapabilities;
import robotkit.core.RobotCommand;
import robotkit.core.RobotDescription;
import robotkit.core.RobotSnapshot;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Sensor;
import robotkit.navigation.AStarPlanner;
import robotkit.navigation.Costmap2;
import robotkit.navigation.Navigation;
import robotkit.navigation.NavigationGoal;
import robotkit.navigation.Navigator;
import robotkit.navigation.OccupancyCell;
import robotkit.navigation.OccupancyGrid2;
import robotkit.perception.PerceptionSnapshot;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import robotkit.recording.McapRecordingReader;
import robotkit.recording.McapRobotRecording;
import robotkit.recording.RecordingRobot;
import robotkit.recording.ReplayRobot;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.HolonomicDrivePlant;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.simulation.SimulationTruthLocalization;
import robotkit.skill.SkillRunner;
import robotkit.skill.SkillStatus;
import robotkit.spatial.SpatialOps;
import robotkit.tool.ChannelToolAdapter;
import robotkit.tool.SimulatedSprayer;
import spatialkit.Pose2;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec2;
import spatialkit.Vec3;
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
 * (M9)"): robotkit/tests stays part of the CAD-agnostic core, matching
 * `robotkit/haxeon.toml`'s own nativekit-only dependency. A separate
 * BIM-wall-to-patch-plan end-to-end check lives in
 * `machinekit/cadbridge/tests`.
 *
 * `runScenario` also drives the same scenario against the MuJoCo backend
 * (`runMuJoCo`/`testSimulatedWallFinishingScenarioMuJoCo`, backend = 1),
 * with coverage/tracking-error acceptance loosened per the plan (coverage
 * >= 97%, TCP tracking error reported rather than held to the default
 * backend's exact-FK precision). `runMuJoCo` is not called from
 * `RobotWorldTests.main()`/`run()` — the standard `robotkit/tests` haxeon
 * project's native build has no MuJoCo support compiled in, so it is
 * exercised only by the separate `robotkit/tests/mujoco` haxeon project;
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
   * Entry for `robotkit/tests/mujoco` (a separate haxeon project whose
   * native.cmake source is `robotkit/robotd/native-mujoco`, a thin CMake
   * wrapper that forces `NKSIM_BUILD_MUJOCO=ON` for just that project — see
   * ARCHITECTURE.md "Simulated wall-finishing robot (M9)"). Not called from
   * `RobotWorldTests.main()`/`run()`: the standard `robotkit/tests`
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
    var fixture = buildWallFinishingRobotModel();
    var model = fixture.model;
    var manipulator = fixture.arm.withTool(fixture.flangeTTcp);
    var linkNames = [for (link in model.links) link.name];
    var jointNames = [for (joint in model.joints) joint.name];
    var blueprint = RobotRuntimeCompiler.compile(model, fixture.profile);
    // This synthetic DH arm has no authored collision meshes. The default
    // per-link bounds boxes overlap while the elbow folds during approach,
    // creating a false self-contact that blocks the planned MoveJ near 2.8 rad.
    // Keep collisions with the wall/environment, but do not infer self-contact
    // from those placeholder boxes in this fixture.
    blueprint.selfCollision = false;
    blueprint.channels.push(new ProcessChannelDeclaration("surface.process", ProcessEventValue.Digital(false)));

    var simulationHarness = new SimulationHarness(physicsTimestep, physicsSubsteps, backend);

    var simulation = simulationHarness.simulation;
    var recordingPath = '/tmp/robotkit-${std.process.Environment.id()}-wall-finishing-backend$backend.mcap';
    var writer = new McapRobotRecording(recordingPath, 4 * 1024 * 1024);
    var runtime = simulation.addRobot(blueprint);
    var sourceRobot = new SimulatedRobot("wall-finishing-robot", runtime, model.name, linkNames, jointNames);
    var robot = new RecordingRobot(sourceRobot, writer);

    var base = MobileBase.fromBlueprint(robot, blueprint);
    var plant = new HolonomicDrivePlant(simulationHarness, 0, base);
    var localization = new SimulationTruthLocalization(simulation, 0, "map", "base");
    var navigation = new Navigation(base, localization, 0.2, 0.3, 1.0);
    var grid = new OccupancyGrid2(0.1, new Pose2(-2.0, -2.0), 40, 40, "map", OccupancyCell.Free);
    var baseFootprint = base.footprint;
    if (baseFootprint == null) throw "Wall-finishing model did not provide a base footprint";
    var costmap = new Costmap2(grid, baseFootprint.radius);
    var navigator = new Navigator(navigation, new AStarPlanner(costmap), costmap);

    var tick = 0;
    var timestep = physicsTimestep;
    var seed = [0.2, -1.0, 1.3, -0.3, 0.5, 0.0];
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
    // robotkit.work) a small fraction of the total allowed area, so the
    // >= 99% coverage target is reachable without an enormous raster.
    var boundary = new Polygon2([
      new Vec2(-0.5, -0.15),
      new Vec2(0.5, -0.15),
      new Vec2(0.5, 0.15),
      new Vec2(-0.5, 0.15)
    ]);
    var exclusion = new Polygon2([
      new Vec2(0.08, -0.01),
      new Vec2(0.1, -0.01),
      new Vec2(0.1, 0.01),
      new Vec2(0.08, 0.01)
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
    var mapTSurfaceRotation = Quat.fromColumnMajorMatrix([0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0]);
    var mapTSurface = Transform3.from(new Vec3(-0.47, 0.0, 0.0), mapTSurfaceRotation);
    var design = new WorkSurface("finish-wall",
      "map",
      mapTSurface,
      boundary,
      [exclusion],
      0.002,
      "gypsum",
      new Provenance("bim:wall-1", SourceKind.Design));

    // -- scan --
    var trueOffset = Transform3.from(new Vec3(0.0, 0.0, 0.004), Quat.fromAxisAngle(new Vec3(0.0, 1.0, 0.0), 0.005));
    var cloud = SimulatedSurfaceScanner.scan(design,
      trueOffset,
      0.002,
      0.02,
      0.0005,
      42,
      latestSnapshot.sourceTimestampNs);
    check(cloud.size() > 100, 'Simulated scan samples the design surface (got ${cloud.size()} points)');

    // -- registration --
    var registration = SurfaceRegistration.register(design, cloud, 42, 500, 0.02);
    check(registration.accepted, 'Registration accepts the injected offset (${registration.rejectionReason})');
    check(Math.abs(registration.translationCorrection - 0.004) < 0.001,
      'Registration recovers the injected 4mm offset (got ${registration.translationCorrection})');
    var registered = registration.registered;
    if (registered == null) throw "Registration did not produce a registered surface";
    // The registered surface's own frame_T_surface (design's transform
    // composed with the recovered correction) is the actual map_T_surface
    // WorkPatchPlanner/ReachabilityChecker/execution must agree on -- not
    // the uncorrected design transform, which differs by the (small)
    // injected registration offset.
    var registeredMapTSurface = registered.frame_T_surface;

    // -- patch plan --
    var plan = WorkPatchPlanner.plan(registered,
      registeredMapTSurface,
      manipulator,
      0.35,
      0.06,
      0.2,
      0.03,
      0.05,
      0.0,
      0.4,
      0.55,
      seed,
      4,
      5,
      0.05);
    check(plan.patches.length >= 1, "Wall splits into at least one patch");
    check(plan.fullyPlanned, "Every patch is fully reachable from its chosen base pose");

    var coverage = new CoverageMap(registered, 0.01);
    var maxPositionTrackingError = 0.0;
    var trackingErrors:Array<Float> = [];
    var sprayer = new SimulatedSprayer();
    var planRunner = SurfacePlanRunner.create(robot, manipulator, () -> {
      var batch = runtime.pollEvents();
      for (event in batch.events) writer.recordProcessEvent(robot.id(), event);
      return batch;
    }, 0.03, PlanningLimits.ofGroup(manipulator, null, 0.3), 0.6, null, null, 0.02);
    var adapter = new ChannelToolAdapter();
    adapter.bindSprayerFlow("surface.process", sprayer, 0.3);

    var timingCompared = false;
    for (patch in plan.patches) {
      // -- navigate --
      // Tight tolerances keep the achieved base pose close to the candidate
      // WorkPatchPlanner verified reachable, since that check used the exact
      // candidate pose with no navigation slack.
      var goal = new NavigationGoal(patch.basePose, "map", 0.003, 0.005);
      var runner = new SkillRunner();
      var goTo = new GoTo(navigator, goal, snapshot -> {
        latestSnapshot = snapshot;
        localization.update(snapshot);
        return new PerceptionSnapshot();
      });
      var status = runner.start(goTo);
      var navSteps = 0;
      // A fixed tick budget must scale with the timestep so every backend
      // gets the same simulated-time budget to converge (the MuJoCo run
      // uses a smaller physicsTimestep, per the plan's `new SimulationHarness(0.01,
      // 2, 1)`, so it needs proportionally more ticks for the same 40s).
      var maxNavSteps = (40.0 / timestep).toInt();
      while ((switch (status) {
        case SkillStatus.Running: true;
        default: false;
      }) && navSteps < maxNavSteps) {
        var snapshot = plant.step(Int64.ofInt(tick++));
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
      var localizationState = localization.state();
      if (localizationState == null) throw "Wall-finishing scenario lost localization after navigation";
      var achieved = localizationState.pose;
      var actualBaseTransform = SpatialOps.fromPose2(achieved, 0.0);
      var baseTWork = actualBaseTransform.inverse().compose(registeredMapTSurface);

      if (backend == 0 && !timingCompared) {
        var program = planRunner.programForPatch(patch, baseTWork, seed);
        var toppraCompiler = planRunner.motion.compiler;
        var simpleCompiler = new ProgramCompiler(toppraCompiler.solver,
          toppraCompiler.limits,
          toppraCompiler.frameId,
          toppraCompiler.maxVelocity,
          toppraCompiler.maxAcceleration,
          toppraCompiler.maxJerk,
          toppraCompiler.jerkProvenance,
          toppraCompiler.startTolerances,
          new SimplePathTiming(),
          0.01,
          toppraCompiler.maxJointJump,
          toppraCompiler.positionTolerance,
          toppraCompiler.orientationTolerance,
          toppraCompiler.ikTolerance);
        var initial = [for (index in planRunner.motion.jointIndices) robot.snapshot().positions.get(index)];
        var toppraProgram = toppraCompiler.compile(program, initial, Int64.ofInt(100000));
        var simpleProgram = simpleCompiler.compile(program, initial, Int64.ofInt(200000));
        var toppraSeconds = 0.0, simpleSeconds = 0.0;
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
        var planningStarted = std.time.Clock.unixTime();
        var solvesBefore = planRunner.manipulator.numericSolveCount();
        var benchmarkProgram = planRunner.programForPatch(patch, baseTWork, seed);
        var benchmarkInitial =
          [for (index in planRunner.motion.jointIndices) robot.snapshot().setpointPositions.get(index)];
        var compiled = planRunner.motion.compiler.compile(benchmarkProgram, benchmarkInitial, Int64.ofInt(300000));
        var cycle = 0.0;
        for (block in compiled.blocks) {
          for (planned in block.plans) cycle += planned.durationSeconds;
        }
        println("PROCESS_PATH_RUN " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("example", std.json.JsonValue.Text("wall-finishing")),
          new std.json.JsonField("backend", std.json.JsonValue.Integer(Int64.ofInt(backend))),
          new std.json.JsonField("planningSeconds",
            std.json.JsonValue.Number(std.time.Clock.unixTime() - planningStarted)),
          new std.json.JsonField("cycleSeconds", std.json.JsonValue.Number(cycle)),
          new std.json.JsonField("numericIkSolves",
            std.json.JsonValue.Integer(Int64.ofInt(planRunner.manipulator.numericSolveCount() - solvesBefore)))
        ]))));
        compiled.dispose();
      }
      planRunner.runPatch(patch, baseTWork, seed);
      var planStartSnapshot = robot.snapshot();
      check(planRunner.running(),
        'Patch plan starts (${planRunner.failure()}, safety=${planStartSnapshot.safety}, active=${planStartSnapshot.trajectoryActive}, queue=${planStartSnapshot.trajectoryQueueDepth})');
      var eventCursor = 0;
      var timedEventsChecked = 0;
      var executeTicks = 0;
      var held = false, resumed = false, holdTicks = 0, paintedWhileHeld = false;
      while (planRunner.running() && executeTicks < (180.0 / timestep).toInt()) {
        var snapshot = plant.step(Int64.ofInt(tick++));
        latestSnapshot = snapshot;
        localization.update(snapshot);
        planRunner.update(timestep);
        var fired = planRunner.firedEvents();
        while (eventCursor < fired.length) {
          var event = fired[eventCursor++];
          adapter.apply(event);
          if (event.cause == RobotKitRuntimeConstants.RK_EVENT_SCHEDULED && Int64.compare(snapshot.activePlanId,
            event.planId) == 0) {
            var offset = Int64.toFloat(Int64.sub(snapshot.trajectoryTimeNs, event.scheduledTimeNs)) * 1e-9;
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

        var reportedQ = [for (i in 0...6) snapshot.positions.get(3 + i)];
        var wrist3FromSim = simulation.linkPose(0, WRIST3_LINK_INDEX);
        var wrist3FromSimTransform = Transform3.fromArrays(wrist3FromSim.position, wrist3FromSim.rotation);
        var tcpFromSim = wrist3FromSimTransform.compose(fixture.linkTFlange).compose(fixture.flangeTTcp);
        var basePoseNow = simulation.robotPose(0);
        var baseTransformNow = Transform3.fromArrays(basePoseNow.position, basePoseNow.rotation);
        var tcpFromFk = baseTransformNow.compose(manipulator.tcpPose(reportedQ));
        var positionError = tcpFromSim.translation().sub(tcpFromFk.translation()).norm();
        trackingErrors.push(positionError);
        maxPositionTrackingError = Math.max(maxPositionTrackingError, positionError);
        if (sprayer.flow() > 0.0) {
          var surfacePoint = registeredMapTSurface.inverse().compose(tcpFromFk);
          coverage.markFootprint(new Vec2(surfacePoint.translation().x, surfacePoint.translation().y), 0.03);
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
      // SimKit and robotkit.manipulation's forward kinematics.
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

    var coverageFraction = coverage.coverageFraction();
    var exclusionCoverageFraction = coverage.exclusionCoverageFraction();
    check(coverageFraction >= minCoverage,
      'Observed coverage reaches the design target (got $coverageFraction, need >= $minCoverage)');
    check(exclusionCoverageFraction < 0.01,
      'No process-on footprint touches the excluded opening (got $exclusionCoverageFraction)');
    var rms = 0.0;
    for (value in trackingErrors) rms += value * value;
    rms = trackingErrors.length == 0 ? 0.0 : Math.sqrt(rms / trackingErrors.length);
    var report = 'coverage=$coverageFraction exclusionCoverage=$exclusionCoverageFraction '
      + 'trackingMax=$maxPositionTrackingError trackingRms=$rms '
      + 'registrationTranslation=${registration.translationCorrection} '
      + 'registrationRotation=${registration.rotationCorrectionRadians}';
    if (std.process.Environment.variable("PROCESS_PATH_BENCHMARK")
      == "1") {
      println("PROCESS_PATH_QUALITY "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("example", std.json.JsonValue.Text("wall-finishing")),
          new std.json.JsonField("backend", std.json.JsonValue.Integer(Int64.ofInt(backend))),
          new std.json.JsonField("coverage", std.json.JsonValue.Number(coverageFraction)),
          new std.json.JsonField("exclusionCoverage", std.json.JsonValue.Number(exclusionCoverageFraction)),
          new std.json.JsonField("trackingMaxMetres", std.json.JsonValue.Number(maxPositionTrackingError)),
          new std.json.JsonField("trackingRmsMetres", std.json.JsonValue.Number(rms))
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
    var recording = McapRecordingReader.load(recordingPath);
    check(recording.commands.length > 3 && recording.snapshots.length > 3,
      "MCAP stores the wall-finishing command batches and observation stream");

    // -- replay: re-run the same command stream against a ReplayRobot --
    var replayDescription = new RobotDescription("wall-finishing-robot",
      "recorded wall-finishing robot",
      linkNames,
      jointNames);
    var replayCapabilities = new RobotCapabilities("wall-finishing-robot",
      jointNames.length,
      [
        robotkit.core.JointTargetMode.Position,
        robotkit.core.JointTargetMode.Velocity,
        robotkit.core.JointTargetMode.Effort
      ],
      robotkit.core.ExecutionCapabilities.unavailable(),
      new robotkit.core.TimingCapabilities(false, false, trajectorykit.validation.ValidationGuarantee.Unchecked));
    var replay = new ReplayRobot("wall-finishing-robot", recording, replayDescription, replayCapabilities);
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
    profile:robotkit.profile.RobotProfile,
    arm:Manipulator,
    flangeTTcp:Transform3,
    linkTFlange:Transform3
  } {
    var profile = new robotkit.profile.RobotProfile();
    var model = new RobotModel("wall-finishing-robot");
    var base = model.addLink(new Link("base", "link/base"));

    var wheelRadius = 0.05;
    var baseRadius = 0.3;
    var wheelAngles = [Math.PI * 0.5, Math.PI * 0.5 + Math.PI * 2.0 / 3.0, Math.PI * 0.5 + Math.PI * 4.0 / 3.0];
    var wheelIds:Array<String> = [];
    for (i in 0...3) {
      var wheel = model.addLink(new Link('wheel$i', 'link/wheel$i'));
      var joint = new Joint('wheel$i-joint', JointType.Continuous, base, wheel, 'joint/wheel$i') {
        limits = new JointLimits(-1000.0, 1000.0, 20.0, 1000.0, 1.0),
        parentFramePosition = [baseRadius * Math.cos(wheelAngles[i]), baseRadius * Math.sin(wheelAngles[i]), 0.0],
        axis = [0.0, 1.0, 0.0]
      };
      model.addJoint(joint);
      wheelIds.push(joint.id);
    }
    profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Holonomic(wheelIds, wheelRadius,
      baseRadius),
      0.4,
      0.6,
      0.5,
      1.0,
      0.5,
      0.5);

    var d1 = 0.089159,
      shoulderOffset = 0.13585,
      elbowOffset = -0.1197,
      a2 = 0.425,
      a3 = 0.39225,
      d4 = 0.10915,
      d5 = 0.09465,
      d6 = 0.0823;
    var linkNames = ["shoulder_link", "upper_arm_link", "forearm_link", "wrist_1_link", "wrist_2_link", "wrist_3_link"];
    var links = [base].concat([for (name in linkNames) model.addLink(new Link(name, 'link/$name'))]);
    var offsets = [
      new Vec3(0.0, 0.0, d1),
      new Vec3(0.0, shoulderOffset, 0.0),
      new Vec3(0.0, elbowOffset, a2),
      new Vec3(0.0, 0.0, a3),
      new Vec3(0.0, d4, 0.0),
      new Vec3(0.0, 0.0, d5)
    ];
    var axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    var jointNames = [
      "shoulder_pan_joint",
      "shoulder_lift_joint",
      "elbow_joint",
      "wrist_1_joint",
      "wrist_2_joint",
      "wrist_3_joint"
    ];
    for (i in 0...6) {
      var joint = model.addJoint(new Joint(jointNames[i],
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
    var flangeOffset = new Vec3(0.0, d6, 0.0);
    var flange = model.addFrame(new Frame("flange", links[6], "frame/flange"));
    flange.position = flangeOffset.toArray();
    var arm = new Manipulator(model, base.id, flange.id, null, null, null, profile);

    var scannerFrame = model.addFrame(new Frame("scanner mount", base, "frame/scanner"));
    scannerFrame.position = [0.3, 0.0, 0.1];
    var scanner = model.addSensor(new Sensor("wall scanner", "lidar", 5.0, "sensor/scanner"));
    scanner.frame = scannerFrame;
    scanner.rayCount = 16;
    scanner.maxRange = 5.0;

    var flangeTTcp = Transform3.from(new Vec3(0.0, 0.0, 0.08), Quat.identity());
    var linkTFlange = Transform3.from(flangeOffset, Quat.identity());
    return {model: model, profile: profile, arm: arm, flangeTTcp: flangeTTcp, linkTFlange: linkTFlange};
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}

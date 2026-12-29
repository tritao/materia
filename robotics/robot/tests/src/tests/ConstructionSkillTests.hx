package tests;

import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.native.NativeCollisionWorld;
import materia.motion.robot.PlanningLimits;
import materia.process.motion.SurfacePlanRunner;
import materia.process.perception.SimulatedSurfaceScanner;
import materia.process.skill.FinishSurface;
import materia.process.skill.Paint;
import materia.process.skill.RegisterSurface;
import materia.process.skill.Sand;
import materia.process.skill.ScanSurface;
import materia.process.work.Polygon2;
import materia.process.work.WorkSurface;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotSnapshot;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.localization.HolonomicOdometryLocalization;
import materia.robot.manipulation.Manipulator;
import materia.robot.manipulation.ToolPlanningContext;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.Navigation;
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
import materia.robot.skill.Skill;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import materia.robot.tool.SimulatedSander;
import materia.robot.tool.SimulatedSprayer;
import materia.robot.tool.Tool;
import materia.robot.tool.ToolGeometry;
import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.Int64;

/**
 * M10 acceptance tests: `ScanSurface`, `RegisterSurface`, `Paint`, and
 * `Sand` (thin `FinishSurface` variants) run through `SkillRunner` against
 * the M9-style simulated robot (omni base + UR-class arm), then against a
 * `ReplayRobot` of a recording, mirroring the forklift skills' pattern.
 * `HolonomicOdometryLocalization` (new here) is what makes replay possible
 * at all for a holonomic base: `SimulationTruthLocalization` needs a live
 * `Simulation`, which a `ReplayRobot` does not have.
 */
class ConstructionSkillTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testConstructionSkillsOnSimulationAndReplay();
    println('RobotKit construction skill tests passed ($assertions assertions)');
    return assertions;
  }

  static function testConstructionSkillsOnSimulationAndReplay():Void {
    final fixture = buildFixture();
    final model = fixture.model;
    final manipulator = fixture.arm;
    final linkNames = [for (link in model.links) link.name];
    final jointNames = [for (joint in model.joints) joint.name];
    final blueprint = RobotRuntimeCompiler.compile(model, fixture.profile);
    blueprint.channels.push(ProcessChannelDeclaration("surface.process", ProcessEventValue.Digital(false)));

    final simulationHarness = SimulationHarness(0.02);

    final simulation = simulationHarness.simulation;
    final recordingPath = '/tmp/robotkit-${std.process.Environment.id()}-construction-skills.mcap';
    final writer = McapRobotRecording(recordingPath, 4 * 1024 * 1024);
    final runtime = simulation.addRobot(blueprint);
    final sourceRobot = SimulatedRobot("construction-robot", runtime, model.name, linkNames, jointNames);
    final robot = RecordingRobot(sourceRobot, writer);

    final base = MobileBase.fromBlueprint(robot, blueprint);
    final plant = HolonomicDrivePlant(simulationHarness, 0, base);
    final localization = HolonomicOdometryLocalization([0, 1, 2], fixture.wheelRadius, fixture.baseRadius);
    final navigation = Navigation(base, localization, 0.2, 0.3, 1.0);
    final grid = OccupancyGrid2(0.1, Pose2(-2.0, -2.0), 40, 40, "odom", OccupancyCell.Free);
    final baseFootprint = base.footprint;
    if (baseFootprint == null) throw "construction skill fixture did not provide a base footprint";
    final costmap = Costmap2(grid, baseFootprint.radius);
    final navigator = Navigator(navigation, AStarPlanner(costmap), costmap);

    var tick = 0;
    final timestep = 0.02;
    var latestSnapshot:RobotSnapshot = plant.step(Int64.ofInt(tick++));
    localization.update(latestSnapshot);
    final observe:(RobotSnapshot) -> PerceptionSnapshot = snapshot -> {
      latestSnapshot = snapshot;
      localization.update(snapshot);
      return PerceptionSnapshot();
    };
    final runner = SkillRunner();
    function runToCompletion(skill:Skill):SkillStatus {
      var status = runner.start(skill);
      var steps = 0;
      while ((switch (status) {
        case SkillStatus.Running: true;
        default: false;
      }) && steps < 20000) {
        final snapshot = plant.step(Int64.ofInt(tick++));
        observe(snapshot);
        status = runner.update(snapshot, timestep);
        steps++;
      }
      return status;
    }

    // -- design surface (small wall; see PlacementTests for this exact map_T_surface convention) --
    final boundary = Polygon2([
      Vec2(-0.25, 0.0),
      Vec2(0.25, 0.0),
      Vec2(0.25, 0.3),
      Vec2(-0.25, 0.3)
    ]);
    final rotation = Quat.fromColumnMajorMatrix([0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0]);
    final map_T_surface = Transform3.from(Vec3(-0.47, 0.0, -0.15), rotation);
    final design = WorkSurface("skill-wall", "odom", map_T_surface, boundary);

    // -- ScanSurface --
    final trueOffset = Transform3.from(Vec3(0.0, 0.0, 0.003), Quat.fromAxisAngle(Vec3(0.0, 1.0, 0.0), 0.004));
    final scan = ScanSurface(() -> {
      return SimulatedSurfaceScanner.scan(design, trueOffset, 0.0015, 0.02, 0.0003, 5, Int64.ofInt(0));
    });
    check((switch (runToCompletion(scan)) {
      case SkillStatus.Succeeded: true;
      default: false;
    }), "ScanSurface completes through SkillRunner");
    final cloud = scan.cloud;
    check(cloud != null && cloud.size() > 20, "ScanSurface captures a non-trivial point cloud");
    if (cloud == null) throw "ScanSurface did not capture a point cloud";

    // -- RegisterSurface --
    final register = RegisterSurface(design, cloud, 5);
    check((switch (runToCompletion(register)) {
      case SkillStatus.Succeeded: true;
      default: false;
    }), "RegisterSurface completes through SkillRunner");
    final registrationOutcome = register.registration;
    check(registrationOutcome != null && registrationOutcome.accepted, "RegisterSurface accepts the injected offset");
    if (registrationOutcome == null
      || registrationOutcome.registered == null) {
      throw "RegisterSurface did not produce a registered surface";
    }
    final registered:WorkSurface = registrationOutcome.registered;

    final spec:FinishSpec = {
      toolWidth: 0.08,
      overlap: 0.2,
      standoff: 0.02,
      feedRate: 0.2,
      leadInOut: 0.0,
      maxPatchWidth: 1.0,
      standoffDistanceMin: 0.46,
      standoffDistanceMax: 0.5,
      maxAcceleration: 0.3,
      coverageCellSize: 0.01,
      footprintRadius: 0.04,
      maxJointStep: 4.0 * Math.PI
    };
    final seed = [0.2, -1.0, 1.3, -0.3, 0.5, 0.0];

    // -- Paint --
    final sprayer = SimulatedSprayer();
    function eventSource():{events:Array<materia.robot.execution.FiredProcessEvent>, overflow:Bool} {
      final batch = runtime.pollEvents();
      for (event in batch.events) writer.recordProcessEvent(robot.id(), event);
      return batch;
    }
    final paintMotion = SurfacePlanRunner.create(robot,
      manipulator,
      eventSource,
      spec.feedRate,
      PlanningLimits.ofGroup(manipulator, null, spec.maxAcceleration),
      spec.maxJointStep);
    final paint = Paint({
      navigator: navigator,
      manipulator: manipulator,
      robot: robot,
      observePerception: observe,
      runner: paintMotion,
      seed: seed
    }, {
      map_T_surface: registered.frame_T_surface,
      surface: registered,
      spec: spec
    }, sprayer, 0.3, 2.0);
    check((switch (runToCompletion(paint)) {
      case SkillStatus.Succeeded: true;
      default: false;
    }), 'Paint completes through SkillRunner (${paint.status()})');
    final paintCoverage = paint.coverage();
    check(paintCoverage != null && paintCoverage.coverageFraction() >= 0.9,
      'Paint covers at least 90% of the wall (got ${paintCoverage?.coverageFraction() ?? -1.0})');
    var sprayedOn = false;
    for (event in sprayer.history) {
      if (event.flow > 0.0) sprayedOn = true;
    }
    check(sprayedOn, "Paint commands the simulated sprayer while the raster is process-on");

    // -- Sand --
    final sander = SimulatedSander();
    final sandMotion = SurfacePlanRunner.create(robot,
      manipulator,
      eventSource,
      spec.feedRate,
      PlanningLimits.ofGroup(manipulator, null, spec.maxAcceleration),
      spec.maxJointStep);
    final sand = Sand({
      navigator: navigator,
      manipulator: manipulator,
      robot: robot,
      observePerception: observe,
      runner: sandMotion,
      seed: seed
    }, {
      map_T_surface: registered.frame_T_surface,
      surface: registered,
      spec: spec
    }, sander, 8000.0, 15.0);
    check((switch (runToCompletion(sand)) {
      case SkillStatus.Succeeded: true;
      default: false;
    }), 'Sand completes through SkillRunner (${sand.status()})');
    var sandedOn = false;
    for (event in sander.history) {
      if (event.contactForce > 0.0) sandedOn = true;
    }
    check(sandedOn, "Sand commands a contact-force setpoint on the simulated sander");

    // A skill must pass its mounted tool and cell obstacles to the planner,
    // then stop before navigation or process output when the tool is blocked.
    final mounted = Tool("paint-head",
      "paint head",
      Transform3.identity(),
      ToolGeometry.box(Vec3(0.05, 0.05, 0.05)));
    final obstacles = CollisionDescription();
    obstacles.addFixed("wall", Transform3.identity(), Box(10, 10, 10), 0);
    var worlds = 0;
    final cell = ToolPlanningContext(mounted, obstacles, () -> {
      worlds++;
      return NativeCollisionWorld();
    });
    final preparedBeforeSkill = cell.obstacles.objects.length;
    final blockedPaint = Paint({
      navigator: navigator,
      manipulator: manipulator,
      robot: robot,
      observePerception: observe,
      runner: paintMotion,
      seed: seed
    }, {
      map_T_surface: registered.frame_T_surface,
      surface: registered,
      spec: spec,
      toolPlanning: cell
    }, SimulatedSprayer(), 0.3, 2.0);
    final blockedStatus = runToCompletion(blockedPaint);
    check(cell.obstacles.objects.length == preparedBeforeSkill && worlds > 0,
      "FinishSurface preserves the planning description and uses its collision backend");
    check(switch blockedStatus {
      case Failed(_):
        true;
      case _:
        false;
    }, "Paint rejects a path blocked by a 3D obstacle at planning time");
    check(blockedPaint.coverage() == null, "Blocked Paint does not start coverage or process execution");

    final wrongTcp = Tool("wrong-tcp",
      "wrong TCP",
      Transform3.from(Vec3(0.01, 0.0, 0.0), Quat.identity()),
      ToolGeometry.box(Vec3(0.05, 0.05, 0.05)));
    var rejected = false;
    try {
      Paint({
        navigator: navigator,
        manipulator: manipulator,
        robot: robot,
        observePerception: observe,
        runner: paintMotion,
        seed: seed
      }, {
        map_T_surface: registered.frame_T_surface,
        surface: registered,
        spec: spec,
        toolPlanning: ToolPlanningContext(wrongTcp, cell.obstacles, cell.makeWorld)
      }, SimulatedSprayer(), 0.3, 2.0);
    } catch (_:Exception) rejected = true;
    check(rejected, "Paint rejects a tool whose TCP differs from the manipulator TCP");

    writer.close();
    robot.close();
    simulationHarness.dispose();
    final recording = McapRecordingReader.load(recordingPath);
    check(recording.commands.length > 10 && recording.snapshots.length > 10,
      "construction skill run is recorded to MCAP");

    // Replay the plan command stream and inspect its recorded process output.
    final replayDescription = RobotDescription("construction-robot",
      "recorded construction robot",
      linkNames,
      jointNames);
    final replayCapabilities = RobotCapabilities("construction-robot",
      jointNames.length,
      [
        materia.robot.core.JointTargetMode.Position,
        materia.robot.core.JointTargetMode.Velocity,
        materia.robot.core.JointTargetMode.Effort
      ],
      materia.robot.core.ExecutionCapabilities(true,
      {maximumPolynomialDegree: 5, maximumJoints: 64, maximumSegments: 4096},
      {timedEvents: true, replacementBoundaries: true, holdResume: true},
      materia.trajectory.validation.ValidationGuarantee.Unchecked),
      materia.robot.core.TimingCapabilities(false, false, materia.trajectory.validation.ValidationGuarantee.Unchecked));
    final replay = ReplayRobot("construction-robot", recording, replayDescription, replayCapabilities);
    for (command in recording.commands) {
      replay.submit(command);
      replay.advance();
    }
    check(replay.generatedCommands.commands.length == recording.commands.length,
      "ReplayRobot preserves the plan and navigation command stream");
    check(recording.processEvents.length > 0, "MCAP preserves process output records from Paint and Sand");
    replay.close();

    if (std.fs.Files.metadata(recordingPath).isOk()) std.fs.Files.delete(recordingPath).unwrap();
    if (std.fs.Files.metadata(recordingPath
      + ".incomplete.status").isOk()) {
      std.fs.Files.delete(recordingPath + ".incomplete.status").unwrap();
    }
  }

  static function buildFixture():{
    model:RobotModel,
    profile:materia.robot.profile.RobotProfile,
    arm:Manipulator,
    wheelRadius:Float,
    baseRadius:Float
  } {
    final profile = materia.robot.profile.RobotProfile();
    final model = RobotModel("construction-skill-robot");
    final base = model.addLink(Link("base", "link/base"));

    final wheelRadius = 0.05;
    final baseRadius = 0.3;
    final wheelAngles = [Math.PI * 0.5, Math.PI * 0.5 + Math.PI * 2.0 / 3.0, Math.PI * 0.5 + Math.PI * 4.0 / 3.0];
    final wheelIds:Array<String> = [];
    for (i in 0...3) {
      final wheel = model.addLink(Link('wheel$i', 'link/wheel$i'));
      final joint = Joint('wheel$i-joint', JointType.Continuous, base, wheel, 'joint/wheel$i');
      // A continuous joint still compiles to a bounded native revolute joint
      // (RobotRuntimeCompiler has no separate "unbounded" native type), so
      // lower/upper must be set wide -- the default JointLimits() is [0, 0],
      // which rejects any nonzero wheel position with RK_ERROR_LIMIT.
      joint.limits = JointLimits(-1000.0, 1000.0, 20.0, 1000.0, 1.0);
      joint.parentFramePosition = [baseRadius * Math.cos(wheelAngles[i]), baseRadius * Math.sin(wheelAngles[i]), 0.0];
      joint.axis = [0.0, 1.0, 0.0];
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
      joint.limits.velocity = 3.0;
      joint.limits.effort = 150.0;
      joint.limits.maxAcceleration = 0.3;
    }
    final flange = model.addFrame(Frame("flange", links[6], "frame/flange"));
    flange.position = [0.0, d6, 0.0];
    final arm = Manipulator(model, base.id, flange.id, null, null, null, profile);
    return {model: model, profile: profile, arm: arm, wheelRadius: wheelRadius, baseRadius: baseRadius};
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}

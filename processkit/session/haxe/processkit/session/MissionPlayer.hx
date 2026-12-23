package processkit.session;

import RobotKitRuntime;
import cnckit.controller.RobotCellAlarm;
import cnckit.controller.RobotInterfaceChannels;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import collisionkit.native.NativeCollisionWorld;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifact.SceneArtifactScrewEntrySearch;
import materia.project.SceneArtifact.SceneArtifactWeld;
import materia.project.SceneContactRegistration.SceneContactWork;
import materia.project.SceneScrewDefinition;
import materia.project.SceneScrewDefinition.SceneScrew;
import materia.project.SceneScrewInvocation.ScrewInvocation;
import motionkit.MotionOptions;
import motionkit.axis.MotionAxisBlueprint;
import motionkit.event.EventValue;
import motionkit.kinematics.IkTolerance;
import motionkit.planner.MotionPlanner;
import motionkit.planner.RrtConnect;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.CartesianAdmittance;
import motionkit.robot.CollisionPlannerSpace;
import motionkit.robot.HandlingPlanRunner;
import motionkit.robot.JointMotionPolicy;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.ManipulatorPlannerSpace;
import motionkit.robot.MotionProgramSkill;
import motionkit.robot.MotionSystem;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.PlanningLimits;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.ServoSession;
import motionkit.robot.StartTolerances;
import motionkit.robot.StepperSlip;
import motionkit.trajectory.ValidationLimits;
import processkit.WeldingPlanRunner;
import processkit.perception.ContactMeasurement;
import processkit.perception.ContactPoseEnvelope;
import processkit.screwdriving.ChannelScrewdriverOutputs;
import processkit.screwdriving.FasteningRunReport;
import processkit.screwdriving.FasteningRunReport.FasteningPass;
import processkit.screwdriving.ForceGuidedScrewEntry;
import processkit.screwdriving.ScrewEntryController.ScrewEntryLimits;
import processkit.screwdriving.ScrewEntrySearch;
import processkit.screwdriving.ScrewPlan;
import processkit.screwdriving.ScrewScenePlan;
import processkit.screwdriving.ScrewdriverArmKinematics;
import processkit.screwdriving.ScrewdrivingArmMotion;
import processkit.screwdriving.ScrewdrivingRunner;
import processkit.screwdriving.ScrewdrivingRunner.TighteningResult;
import processkit.screwdriving.TighteningProgram;
import processkit.session.MissionCellServices.MissionContactSelection;
import processkit.session.MissionCellServices.MissionPower;
import processkit.session.MissionHandling.HandlingToolKinematics;
import processkit.session.MissionPerception.LookSkill;
import processkit.session.MissionPerception.PerceptionFailure;
import processkit.session.MissionPerception.SolveCameraSkill;
import processkit.session.SessionCapabilities.SessionRetry;
import processkit.session.SessionCapabilities.SessionVirtualDeviceWait;
import processkit.session.SimulatedTools.GripObject;
import processkit.session.SimulationAssemblyParts.SimulationAssemblyPart;
import processkit.simulation.SimulatedScrewdriver;
import processkit.skill.DriveFastening;
import processkit.skill.FasteningExecution;
import processkit.skill.WeldPlan;
import robotkit.autonomy.skill.GoTo;
import robotkit.autonomy.skill.HandlePart;
import robotkit.collision.CollisionClearance;
import robotkit.collision.CollisionSceneBuilder;
import robotkit.collision.CollisionSceneBuilder.CollisionOwner;
import robotkit.core.RobotSnapshot;
import robotkit.localization.Localization;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.manipulation.ClearanceViolation;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.model.SteadyLoads;
import robotkit.navigation.AStarPlanner;
import robotkit.navigation.Costmap2;
import robotkit.navigation.MotionGuard;
import robotkit.navigation.MotionGuardState;
import robotkit.navigation.Navigation;
import robotkit.navigation.NavigationGoal;
import robotkit.navigation.Navigator;
import robotkit.navigation.OccupancyGrid2;
import robotkit.perception.FrameAwarePerception;
import robotkit.perception.LidarFreeSpace;
import robotkit.perception.LidarMapFilter;
import robotkit.perception.LidarObstaclePerception;
import robotkit.perception.Obstacle;
import robotkit.perception.PerceptionSnapshot;
import robotkit.runtime.EncoderMonitor;
import robotkit.simulation.Simulation;
import robotkit.simulation.SimulationTruthLocalization;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillRunner;
import robotkit.skill.SkillStatus;
import robotkit.spatial.SpatialOps;
import robotkit.spatial.Wrench3;
import spatialkit.Pose2;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;
import std.Observable;

/** A box held where it stands: centre, half extents and heading, in metres and radians. */
typedef FloorObstacle = robotkit.navigation.FloorMap.FloorBox;

private typedef RegisteredWorkEvidence = {
  var world:Transform3;
  var rootWork:Transform3;
  var envelope:ContactPoseEnvelope;
  var measurements:Array<ContactMeasurement>;
}

/**
 * What a view of the running mission draws, all in the map frame and metres: the route being followed,
 * the costmap it plans on (with the obstacles the lidar adds to it), the pose the wheel odometry
 * believes, and what the safety guard is doing.
 */
typedef MissionOverlay = {
  var route:Array<Pose2>;
  var costmap:Null<Costmap2>;
  var obstacles:Array<Obstacle>;
  /** Where wheel odometry puts the robot, and the outline of its footprint, counter-clockwise. */
  var odometry:Null<Pose2>;
  var outline:Array<Pose2>;
  var guard:MotionGuardState;
}

/** Sets one already-validated robot-owned wire without writing controller internals. */
private class MissionSignalSkill implements Skill {
  final name:String;
  final value:Bool;
  final write:String->Bool->Void;
  final lifecycle = new SkillLifecycle();

  public function new(name:String, value:Bool, write:String->Bool->Void) {
    this.name = name;
    this.value = value;
    this.write = write;
  }

  public function start():Void {
    lifecycle.begin();
    write(name, value);
    lifecycle.succeed('set $name to $value');
  }

  public function update(_snapshot:RobotSnapshot, _durationSeconds:Float):SkillStatus return lifecycle.status();
  public function cancel():Void lifecycle.cancel();
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}

/** Waits on a typed cell input using simulation time, not polling count or wall time. */
private class MissionWaitSkill implements Skill {
  final name:String;
  final expected:Bool;
  final timeout:Float;
  final read:String->Null<EventValue>;
  final lifecycle = new SkillLifecycle();
  var elapsed = 0.0;

  public function new(name:String, expected:Bool, timeout:Float, read:String->Null<EventValue>) {
    this.name = name;
    this.expected = expected;
    this.timeout = timeout;
    this.read = read;
  }

  public function start():Void {
    elapsed = 0.0;
    lifecycle.begin();
  }

  public function update(_snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    switch read(name) {
      case Digital(value) if (value == expected):
        lifecycle.succeed('input $name became $expected');
      case Digital(_):
      case null:
      case _:
        lifecycle.fail('input $name is not digital');
    }
    if (!lifecycle.isRunning()) return lifecycle.status();
    elapsed += durationSeconds;
    if (elapsed >= timeout) lifecycle.fail('timed out waiting for $name to become $expected after $timeout s');
    return lifecycle.status();
  }

  public function cancel():Void lifecycle.cancel();
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}

/** Applies a simulation-time deadline to one asynchronous handling or motion skill. */
private class MissionTimedSkill implements robotkit.skill.ResumableSkill {
  final inner:Skill;
  final label:String;
  final timeout:Float;
  final lifecycle = new SkillLifecycle();
  var elapsed = 0.0;

  public function new(inner:Skill, label:String, timeout:Float) {
    this.inner = inner;
    this.label = label;
    this.timeout = timeout;
  }

  public function canResume():Bool return (switch lifecycle.status() {
    case Cancelled:
      true;
    case _:
      false;
  }) && (inner is robotkit.skill.ResumableSkill) && cast(inner, robotkit.skill.ResumableSkill).canResume();

  public function start():Void {
    elapsed = 0.0;
    lifecycle.begin();
    inner.start();
    accept(inner.status());
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    accept(inner.update(snapshot, durationSeconds));
    if (!lifecycle.isRunning()) return lifecycle.status();
    elapsed += durationSeconds;
    if (elapsed >= timeout) {
      inner.cancel();
      lifecycle.fail('$label timed out after $timeout s');
    }
    return lifecycle.status();
  }

  function accept(status:SkillStatus):Void switch status {
    case Succeeded:
      lifecycle.succeed('$label completed');
    case Failed(message):
      lifecycle.fail('$label: $message');
    case Cancelled:
      lifecycle.cancel();
    case Idle:
      lifecycle.fail('$label returned to idle');
    case Running:
  }

  public function cancel():Void {
    if (lifecycle.isRunning()) inner.cancel();
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}

private typedef JointMotionContext = {
  var motion:ManipulatorMotion;
  var arm:Manipulator;
  var indices:Array<Int>;
}

private typedef CachedJointMotion = {
  var motion:ManipulatorMotion;
  var space:Null<ManipulatorPlannerSpace>;
}

typedef MissionProgress = {
  var phase:String;
  var stepIndex:Int;
  var completedInLoop:Int;
  var loop:Int;
  var failure:Null<String>;
}

/**
 * The project's mission, run by its assembly robot when the simulation runs: each step becomes a
 * RobotKit skill, advanced one tick at a time by a `SkillRunner`, and the next starts when it
 * succeeds; the round starts over after its last step when it loops, and from its first step when
 * the session resets. `goTo` is RobotKit's `GoTo`: `Navigator` plans on a map drawn from the
 * robot's surroundings (the boxes it collides with as held objects, so nothing is drawn by hand)
 * and follows the route with pure pursuit, the robot's place coming from the simulation. `pick` and
 * `place` are RobotKit's `HandlePart`: the arm runs a MotionKit program down onto the selected grasp,
 * or onto its seat with the held part, read where they are when the step starts. Physical jaws hold
 * gripper-picked parts by contact; suction tools use the simulated cup. Each handling tool reports its grasp
 * sensor. `weld` is RobotKit's `WeldSeam` with the robot's
 * torch: the arm runs a process run's MotionKit program along the seam the step carries, the program switches the torch's
 * channels on the robot, the simulated welder strikes and holds the arc, and the skill reads the outcome on the torch's
 * weld sensor (`WeldBeads` lays the metal beside it). A mission that does not loop stops after its last step.
 *
 * A robot with a lidar sees what the map lacks: RobotKit's `LidarObstaclePerception` reads each scan with
 * the returns the map explains removed (`LidarMapFilter`), the obstacles it finds join the costmap's
 * dynamic layer, so `Navigator` replans round them, and `MotionGuard` slows the base for them and stops it
 * short, whatever the route says.
 */
@:access(processkit.session.MissionHandling)
class MissionPlayer implements SessionMember implements SessionRetry implements SessionVirtualDeviceWait implements Observable {
  public function failedRobot():Null<String> return failure == null ? null : robot.robot.id();

  /** Map cells, in metres: fine enough that a wall a tenth of a metre thick covers whole cells. */
  public static inline var RESOLUTION:Float = robotkit.navigation.FloorMap.DEFAULT_RESOLUTION;
  /** Room left round the obstacles' extent so the robot's own place is always on the map. */
  public static inline var MARGIN:Float = robotkit.navigation.FloorMap.DEFAULT_MARGIN;
  /** Boxes this far above the floor or higher pass over the robot. */
  public static inline var CLEARANCE:Float = robotkit.navigation.FloorMap.DEFAULT_CLEARANCE;
  public static inline var FRAME:String = "map";
  /** How close a `goTo` stands to its pose, in metres and radians. */
  public static inline var POSITION_TOLERANCE:Float = 0.05;
  public static inline var HEADING_TOLERANCE:Float = 0.05;
  /** Assumed acceleration only for arm joints whose drive model supplies no cap, rad/s². */
  public static inline var ARM_ACCELERATION:Float = 2.0;
  /** A lidar return this close (m) to a mapped cell belongs to the map: it is the room, not an obstacle. */
  public static inline var MAP_TOLERANCE:Float = 0.1;
  /** Radius (m) of the disk a lidar return stands for: a scan samples the face of what it sees. */
  public static inline var SCAN_RADIUS:Float = 0.08;
  /** The guard's reaction time (s), the clearance (m) it stops at, and the further distance (m) over which it slows. */
  public static inline var GUARD_REACTION:Float = 0.2;
  public static inline var GUARD_MARGIN:Float = 0.1;
  public static inline var GUARD_SLOWDOWN:Float = 0.5;
  /** An obstacle the lidar has lost sight of stays on the map this long (s), unless a scan sees through its place. */
  public static inline var MEMORY_SECONDS:Float = 20.0;

  public final mission:SceneArtifactMission;
  /** The navigation map, when the mission drives. */
  public final costmap:Null<Costmap2>;
  public final assemblyParts:SimulationAssemblyParts;
  /** The boxes the map was drawn from: those standing in the robot's way. */
  public final obstacles:Array<FloorObstacle>;
  /** The software guard that slows and stops the base for what the lidar sees, when the robot has a lidar. */
  public final guard:Null<MotionGuard>;
  /** What the lidar found beyond the map in its latest scan, in the map frame. */
  public var sensed(default, null):PerceptionSnapshot = new PerceptionSnapshot();
  /** The step running now. */
  public var stepIndex(default, null):Int = 0;
  /** Steps finished since the session started. */
  public var completed(default, null):Int = 0;
  /** Measured results from the named fastenings, including a failed pickup. */
  public final screwResults:Array<TighteningResult> = [];
  public final screwRuns:Array<FasteningRunReport> = [];
  var screwRun:Null<FasteningExecution> = null;
  var recordedScrewRun:Null<FasteningExecution> = null;
  final screwdrivers:Array<SimulatedScrewdriver>;
  final screwFeeders:Array<SimulatedScrewFeeder>;
  final blowFeeds:Array<SimulatedBlowFeed>;
  var screwArm:Null<Manipulator> = null;
  var screwing:Null<ScrewdrivingRunner> = null;
  var interruptedScrewSkill:Null<robotkit.skill.ResumableSkill> = null;
  var recordedScrew:Null<ScrewdrivingRunner> = null;
  /** Why the mission stopped, or null while it runs. */
  public var failure(default, null):Null<String> = null;
  /** Stable alarm code for the operator panel and recovery decision. */
  public var alarmCode(default, null):Null<RobotCellAlarm> = null;
  /** The pick or place skill of the current step, which knows whether a grasp went unconfirmed. */
  var activeHandle:Null<HandlePart> = null;
  /** The running camera step, whose failure names its alarm. */
  var activeLook:Null<Skill> = null;
  /** Every step is done and the mission does not loop: nothing more to run until a reset. */
  public var finished(default, null):Bool = false;

  final robot:AssemblyRobot;
  var homing:Null<MotionSystem> = null;
  var homingStarted:Bool = false;
  var homingComplete:Bool = false;
  public var homingSeconds(default, null):Float = 0.0;
  var homingEncoders:Null<EncoderMonitor> = null;
  var homingSlip:Null<StepperSlip> = null;
  final cellRobots:Array<AssemblyRobot>;
  var runner = new SkillRunner();
  var jointMotions = new Map<String, CachedJointMotion>();
  /** The robot's handling tools and what they carry. */
  public final handling:MissionHandling;
  /** The robot's press-brake bending and sheet regrip state. */
  public final bending:MissionBending;
  /** Latest physical bend operation, retained for measured process diagnostics. */
  public var lastBend(get, never):Null<MissionBending.BendOperation>;
  /** Latest physical regrip operation, retained for release ownership checks. */
  public var lastRegrip(get, never):Null<processkit.skill.Regrip>;
  function get_lastBend():Null<MissionBending.BendOperation> return bending.lastBend;
  function get_lastRegrip():Null<processkit.skill.Regrip> return bending.lastRegrip;
  /** What the robot's cameras have seen and how they are calibrated. */
  public final perception:MissionPerception;
  /** The welding torch's channel and where its contact sits, when the mission welds. */
  var torchKinematics:Null<{channel:String, kinematics:HandlingToolKinematics}> = null;
  /** The robot's welding torch, when the mission welds. */
  public final welding:Null<MissionWelding>;
  var registrationClearance:Null<CollisionClearance> = null;
  var registrationJoints:Array<Int> = [];
  final newRegistration:Null<SceneContactWork->processkit.ContactRegistrationRunner>;
  /** Accepted pose, remaining bounds and source observations retained across dock excursions. */
  var registeredWork = new Map<String, RegisteredWorkEvidence>();
  /** Runtime weld metal in world coordinates, read before each pass is planned. */
  public var depositedWeldHulls:Void->Array<{name:String, vertices:Array<Float>}> = () -> [];
  final robotIndex:Int;
  final simulation:Simulation;
  final weldAcceleration:Float;
  final objects:Array<GripObject>;
  final project:SessionBuildContext;
  final services:MissionCellServices;
  /** The tools this program's controller carries; other controllers' tools belong to their own programs. */
  final ownTools:Array<SceneArtifactRobotTool>;
  final assembly:Null<AssemblyDefinition>;
  final placement:Null<SessionAssemblyPlacement>;
  final metres:Float;
  final navigator:Null<Navigator>;
  /** Map localization shared by navigation and accepted work frames. */
  final localization:Localization;
  /** The lidar's perception, in the map frame, and the sensor it reads. */
  final scanning:Null<FrameAwarePerception>;
  final scanner:Null<String>;
  /** Sequence of the scan `sensed` was made from, to read each scan once. */
  var scanned:Null<Int64> = null;
  /** The robot's wheel odometry, run beside the truth for comparison; seeded from the truth when the mission starts. */
  final wheels:Null<WheelOdometryLocalization>;
  var wheelsSeeded:Bool = false;
  final timestep:Float;
  /** The cell's wires as this robot sees them. */
  final signals:MissionCellSignals;
  var failedStepIndex:Int = -1;
  var recoveryPending:Bool = false;
  var operatorStopPending:Bool = false;
  var recoveryPulsePending:Bool = false;
  var recoveryOutputPending:Bool = false;
  var recoveryElapsed:Float = 0.0;
  var recoveryStep:Int = -1;
  final jointMotionPolicy:JointMotionPolicy;
  final idle = new PerceptionSnapshot();
  /** A mobile welder's dock trips, when the robot has a battery model. */
  public final energy:Null<MissionEnergyTransfer>;

  public function new(mission:SceneArtifactMission,
      robot:AssemblyRobot,
      simulation:Simulation,
      robotIndex:Int,
      timestep:Float,
      obstacles:Array<FloorObstacle>,
      objects:Array<GripObject>,
      project:SessionBuildContext,
      cellRobots:Array<AssemblyRobot>,
      services:MissionCellServices,
      ?cellInput:String->Null<EventValue>,
      ?cellOutput:String->Bool->Void,
      ?jointMotionPolicy:JointMotionPolicy,
      weldAcceleration:Float = ARM_ACCELERATION,
      ?energyPower:MissionPower,
      ?screwdrivers:Array<SimulatedScrewdriver>,
      ?screwFeeders:Array<SimulatedScrewFeeder>,
      ?blowFeeds:Array<SimulatedBlowFeed>,
      ?partCarriers:Map<String, SimulationAssemblyParts.SimulationPartCarrier>,
      ?cellValueOutput:String->EventValue->Void,
      ?bendingAdapter:MissionBending.MissionBendingAdapter) {
    if (!Math.isFinite(weldAcceleration)
      || weldAcceleration <= 0.0 || weldAcceleration > ARM_ACCELERATION) throw "Invalid welding planning acceleration";
    if (mission.steps.length == 0) throw "A mission needs steps";
    this.mission = mission;
    this.robot = robot;
    this.cellRobots = cellRobots.copy();
    if (this.cellRobots.indexOf(robot) < 0) this.cellRobots.push(robot);
    this.timestep = timestep;
    signals = new MissionCellSignals(robot, cellInput, cellOutput, cellValueOutput);
    this.jointMotionPolicy = jointMotionPolicy == null ? JointMotionPolicy.mission() : jointMotionPolicy;
    this.obstacles = standing(obstacles);
    this.simulation = simulation;
    this.weldAcceleration = weldAcceleration;
    this.objects = objects;
    this.robotIndex = robotIndex;
    this.project = project;
    this.services = services;
    ownTools = [for (tool in project.robotTools()) if (tool.controller == mission.controllerId) tool];
    this.screwdrivers = screwdrivers == null ? new Array<SimulatedScrewdriver>() : screwdrivers.copy();
    this.screwFeeders = screwFeeders == null ? new Array<SimulatedScrewFeeder>() : screwFeeders.copy();
    this.blowFeeds = blowFeeds == null ? new Array<SimulatedBlowFeed>() : blowFeeds.copy();
    var workSteps = [for (step in mission.steps) if (step.kind == "screw" || step.kind == "findWork") step];
    var needsScrewArm = false;
    for (step in workSteps) {
      if (step.kind == "screw") needsScrewArm = true;
      else {
        var at = step.at;
        if (at != null) for (tool in ownTools) if (tool.kind == "screwdriver"
          && tool.contact.occurrence == at.occurrence && tool.contact.connector == at.connector) {
          needsScrewArm = true;
          break;
        }
      }
      if (needsScrewArm) break;
    }
    if (needsScrewArm) {
      var tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
      if (tools.length != 1) throw "Screw mission needs exactly one screwdriver";
      var tool = tools[0], capacity = tool.screwdriver, tcp = robot.toolFrames.get(tool.contact.occurrence);
      if (capacity == null || tcp == null) throw "Screw mission lost its declared tool joints or TCP";
      screwArm = ScrewdriverArmKinematics.create(robot.model,
        robot.rootLink,
        tcp.id,
        capacity.feedJoint,
        capacity.spindleJoint);
    }
    assemblyParts = new SimulationAssemblyParts(simulation, this.cellRobots, objects, project, partCarriers);
    var physical = project.physical();
    metres = physical == null ? 1.0 : physical.metresPerUnit;
    var definition = project.assemblyDefinition();
    assembly = definition == null ? null : AssemblyDefinitionFlattener.flatten(definition);
    placement = project.placement();
    localization = new SimulationTruthLocalization(simulation, robotIndex, FRAME, robot.rootLink);
    var drives = [for (step in mission.steps) if (step.kind == "goTo") step];
    var base = robot.mobile;
    if (drives.length == 0) {
      costmap = null;
      navigator = null;
      guard = null;
      scanning = null;
      scanner = null;
      wheels = null;
    } else {
      if (base == null) throw "A mission that drives needs the project's wheeled assembly";
      var footprint = base.footprint;
      if (footprint == null) throw "A mission that drives needs the robot's footprint";
      var poses = [for (step in drives) floorPose(step)];
      var initial = simulation.linkPose(robotIndex, 0);
      poses.push(SpatialOps.toPose2(Transform3.from(new Vec3(initial.position[0], initial.position[1],
        initial.position[2]),
        new Quat(initial.rotation[0], initial.rotation[1], initial.rotation[2], initial.rotation[3]).normalized())));
      var margin = robotkit.navigation.FloorMap.navigationMargin(footprint.radius, 0.3, RESOLUTION);
      var map = new Costmap2(floorPlan(obstacles, poses, margin), footprint.radius, true, 0.3, 1.5, MEMORY_SECONDS);
      costmap = map;
      var lidars = [for (sensor in project.robotSensors()) if (sensor.kind == "lidar") sensor];
      if (lidars.length > 1) throw 'A mission reads one lidar, the robot has ${lidars.length}';
      // SceneArtifact lidar sensors scan the full circle. That coverage permits a guarded
      // reverse correction at a path end; without it the mission remains forward-only.
      var navigation = new Navigation(base, localization, 0.35, 0.5, 1.2, lidars.length == 1);
      if (lidars.length == 0) {
        scanner = null;
        scanning = null;
        guard = null;
      } else {
        var sensor = robot.blueprint.sensorById(lidars[0].id);
        if (sensor == null) throw 'The robot has no sensor "${lidars[0].id}"';
        scanner = sensor.id;
        scanning = new FrameAwarePerception(LidarObstaclePerception.fromSensor(sensor, SCAN_RADIUS),
          localization,
          null,
          LidarMapFilter.fromSensor(map.grid, sensor, MAP_TOLERANCE),
          LidarFreeSpace.fromSensor(sensor));
        guard = new MotionGuard(navigation,
          footprint,
          GUARD_REACTION,
          base.motionLimits.maxLinearAcceleration,
          GUARD_MARGIN,
          GUARD_SLOWDOWN,
          map);
      }
      navigator = new Navigator(navigation, new AStarPlanner(map), map, 0.5, guard);
      wheels = new WheelOdometryLocalization(base, FRAME, robot.rootLink);
    }
    var handles = [
      for (step in mission.steps) if (step.kind == "pick" || step.kind == "place" || step.kind == "bend"
        || step.kind == "regrip") step
    ].length > 0;
    var welds = [for (step in mission.steps) if (step.kind == "weld" || step.kind == "stow") step].length > 0;
    var registrations = [for (step in mission.steps) if (step.kind == "findWork") step].length > 0;
    if (handles && (welds || registrations))
      throw "A mission picks and places, or it probes or welds: the robot works with one tool on its arm";
    var suctions = [for (tool in ownTools) if (tool.kind == "suction") tool];
    var grippers = [for (tool in ownTools) if (tool.kind == "gripper") tool];
    var torches = [for (tool in ownTools) if (tool.kind == "torch") tool];
    handling = new MissionHandling(handles ? suctions.concat(grippers) : [],
      robot,
      simulation,
      robotIndex,
      project,
      assembly,
      metres,
      assemblyParts,
      localization,
      tool -> toolArmOf(robot, tool),
      ARM_ACCELERATION,
      channel -> orientedHandlingTool(channel));
    bending = new MissionBending({
      mission: mission,
      robot: robot,
      robotIndex: robotIndex,
      cellRobots: this.cellRobots,
      simulation: simulation,
      timestep: timestep,
      project: project,
      handling: handling,
      localization: localization,
      signals: signals,
      viaMove: step -> viaMove(step),
      configurationFor: step -> configurationFor(step)
    }, bendingAdapter);
    if (handles && suctions.length + grippers.length == 0)
      throw "A handling mission needs a suction tool or physical gripper";
    var machine = project.machineMotion();
    var printed = machine == null || machine.printedPatterns == null ? [] : machine.printedPatterns;
    perception = new MissionPerception(robot, link -> {
      var pose = simulation.linkPose(robotIndex, link);
      Transform3.fromArrays(pose.position, pose.rotation);
    }, handling.designFrame, handling.connectorFrame, handling.partBounds, metres, printed);
    handling.perception = perception;
    var registrationFactory:Null<SceneContactWork->processkit.ContactRegistrationRunner> = null;
    if (!welds) welding = null else {
      if (torches.length != 1) throw 'A mission that welds needs one torch, the robot has ${torches.length}';
      var tool = torches[0];
      var carrier = robot.part("project:" + tool.contact.occurrence);
      var tip = robot.toolFrames.get(tool.contact.occurrence);
      if (tip == null) throw 'The robot has no frame for torch "${tool.channel}"';
      var weldKinematics:HandlingToolKinematics = {
        link: carrier.linkIndex,
        tip: {
          x: tip.position[0],
          y: tip.position[1],
          z: tip.position[2],
          qx: tip.rotation[0],
          qy: tip.rotation[1],
          qz: tip.rotation[2],
          qw: tip.rotation[3]
        }
      };
      torchKinematics = {channel: tool.channel, kinematics: weldKinematics};
      welding = new MissionWelding(tool,
        mission,
        robot,
        toolArm(tool),
        weldKinematics,
        weldAcceleration,
        localization,
        wheels,
        assemblyParts,
        project,
        trackingRootEstimate,
        services,
        collisionScene);
      registrationFactory = job -> torch().registration(job);
    }
    if (registrations && registrationFactory == null) {
      var steps = [for (step in mission.steps) if (step.kind == "findWork") step];
      var first:SceneArtifactMissionStep = steps[0], at = first.at;
      if (at == null) throw "Contact registration needs its selected tool connector";
      for (step in steps) if (step.at == null || step.at.occurrence != at.occurrence || step.at.connector
        != at.connector) throw "One contact-registration mission must use one consistently mounted probe tool";
      var selected = [for (tool in ownTools) if ((tool.kind == "torch" || tool.kind == "screwdriver")
        && tool.contact.occurrence == at.occurrence && tool.contact.connector == at.connector) tool];
      if (selected.length
        != 1) throw "Contact registration needs one declared torch or screwdriver at its selected connector";
      var tool:SceneArtifactRobotTool = selected[0];
      var sensorId:String = "", sensorKind:String = "";
      var channels:Null<processkit.WelderProcessDevice.WelderChannels> = null;
      var safeOutputs:Array<MotionOp> = [];
      if (tool.kind == "torch") {
        if (tool.sensor == null || tool.torch == null) throw "Contact registration lost its torch sensor or capability";
        sensorId = tool.sensor;
        sensorKind = processkit.tool.WeldSensor.KIND;
        channels = {arc: tool.channel, wireSpeed: tool.torch.wireSpeedChannel, voltage: tool.torch.voltageChannel};
      } else {
        var capability = tool.screwdriver;
        if (capability == null) throw "Contact registration lost its screwdriver capability";
        var contacts = [for (sensor in project.robotSensors()) if (sensor.kind == "tool_contact"
          && sensor.mount.occurrence == at.occurrence && sensor.mount.connector == at.connector) sensor];
        if (contacts.length
          != 1) throw "Contact registration needs one fresh digital contact sensor at the screwdriver TCP";
        sensorId = contacts[0].id;
        sensorKind = "tool_contact";
        safeOutputs = [
          MotionOp.SetOutput(tool.channel, EventValue.Digital(false)),
          MotionOp.SetOutput(capability.directionChannel, EventValue.Digital(false)),
          MotionOp.SetOutput(capability.programChannel, EventValue.Analog(0.0)),
          MotionOp.SetOutput(capability.vacuumChannel, EventValue.Digital(false))
        ];
      }
      if (sensorId.length == 0
        || sensorKind.length == 0) throw "Contact registration did not select a typed probe sensor";
      var arm = toolArm(tool),
        carrier = robot.part("project:" + tool.contact.occurrence),
        tip = robot.toolFrames.get(tool.contact.occurrence);
      if (tip == null) throw "Contact registration lost its selected probe TCP";
      var probeTip:Frame = tip;
      var toolKinematicsEntry = handling.kinematics.get(tool.channel);
      if (toolKinematicsEntry == null) handling.kinematics.set(tool.channel,
        {
          link: carrier.linkIndex,
          tip: {
            x: tip.position[0],
            y: tip.position[1],
            z: tip.position[2],
            qx: tip.rotation[0],
            qy: tip.rotation[1],
            qz: tip.rotation[2],
            qw: tip.rotation[3]
          }
        });
      var selectedKinematics = handling.kinematics.get(tool.channel);
      if (selectedKinematics == null) throw "Contact registration lost the selected tool's link and TCP";
      if (tool.kind == "screwdriver") {
        var capability = tool.screwdriver;
        if (capability == null) throw "Contact registration lost its screwdriver capability";
        var activeDrivers = screwdrivers;
        if (activeDrivers == null) throw "Contact registration needs mounted screwdriver observers";
        var drivers = [for (driver in activeDrivers) if (driver.runtime == robot.runtime
          && driver.sensorId == tool.sensor && driver.channels.start == tool.channel) driver];
        if (drivers.length != 1) throw "Contact registration needs one mounted screwdriver observer";
        arm = ScrewdriverArmKinematics.atSpindle(robot.model,
          robot.rootLink,
          tip.id,
          capability.feedJoint,
          capability.spindleJoint,
          drivers[0].spindlePosition());
        screwArm = arm;
      }
      var selectedTool = tool, selectedSensor = sensorId, selectedKind = sensorKind, selectedArm = arm;
      var selectedScrewdriver = tool.screwdriver;
      var selectedChannels = channels, selectedSafe = safeOutputs.copy();
      var contactMember:Null<String> = null;
      if (selectedTool.kind == "screwdriver") {
        if (selectedScrewdriver == null) throw "Contact registration lost its screwdriver bit occurrence";
        contactMember = selectedScrewdriver.bitMember;
      }
      var selectedContactMember = contactMember;
      registrationFactory = (job) -> {
        var observed = localization.state();
        if (observed == null) throw "Contact registration requires an initialized map pose estimate";
        var nominal = job.nominal;
        var rootWork = SpatialOps.fromPose2(observed.pose).inverse()
          .compose(Transform3.from(new Vec3(nominal.x, nominal.y, nominal.z),
          new Quat(nominal.qx, nominal.qy, nominal.qz, nominal.qw)));
        var planningArm = selectedArm;
        if (selectedTool.kind == "screwdriver") {
          var capability = selectedScrewdriver;
          if (capability == null) throw "Contact registration lost its screwdriver capability";
          var activeDrivers = screwdrivers;
          if (activeDrivers == null) throw "Contact registration lost its mounted screwdriver observers";
          var drivers = [for (driver in activeDrivers) if (driver.runtime == robot.runtime
            && driver.sensorId == selectedTool.sensor && driver.channels.start == selectedTool.channel) driver];
          if (drivers.length != 1) throw "Contact registration lost its mounted screwdriver observer";
          planningArm = ScrewdriverArmKinematics.atSpindle(robot.model,
            robot.rootLink,
            probeTip.id,
            capability.feedJoint,
            capability.spindleJoint,
            drivers[0].spindlePosition());
          screwArm = planningArm;
        }
        // Capture the post-probe-axis arm separately: haxeon has retained the
        // initial value when a reassigned local is captured by a closure.
        var probeArm:Manipulator = planningArm;
        var scene = collisionScene(probeArm, []);
        var wire:Null<processkit.ProbeWire> = null;
        if (selectedTool.kind == "torch") {
          var capability = selectedTool.torch;
          if (capability == null) throw "Contact registration lost its torch probe dimensions";
          var kinematics = selectedKinematics;
          if (kinematics == null) throw "Contact registration lost the torch TCP collision link";
          var tcp = kinematics.tip;
          wire = processkit.ProbeWire.describe(scene,
            probeArm,
            robot.model.links[kinematics.link].id,
            Transform3.from(new Vec3(tcp.x, tcp.y, tcp.z), new Quat(tcp.qx, tcp.qy, tcp.qz, tcp.qw)),
            capability.wireDiameterMm * 0.001,
            capability.stickoutMm * 0.001,
            scene.memberObjects(selectedTool.members),
            scene.memberObjects(MissionWelding.members(mission)));
        }
        var planned = scene.clearance(() -> new NativeCollisionWorld());
        registrationClearance = planned;
        registrationJoints = probeArm.jointIndices();
        var planning = WeldingPlanRunner.planning(probeArm, weldAcceleration, planned);
        var indices = probeArm.jointIndices();
        var motion = new ManipulatorMotion(robot.robot,
          planning.compiler,
          (_) -> null,
          () -> robot.runtime.pollEvents(),
          indices);
        var probes = new processkit.ProbeMotionPlanner(probeArm, planning.compiler, planned, wire);
        var selection = new MissionContactSelection(services, job,
          probes, () -> {
            var snapshot = robot.robot.snapshot();
            return [for (index in indices) snapshot.positions.get(index)];
          }, selectedTool.contact.occurrence, selectedContactMember);
        var probe = new processkit.ContactProbeRunner(motion,
          probes,
          selectedChannels,
          selectedSensor,
          () -> new motionkit.robot.ServoSession(robot.robot, probeArm),
          null,
          selectedKind,
          robot.rootLink,
          selectedSafe);
        return new processkit.ContactRegistrationRunner(probe, selection.sequence(rootWork));
      };
    }
    newRegistration = registrationFactory;
    configureHoming();
    bending.initializePressMission();
    energy = energyPower == null ? null : new MissionEnergyTransfer(energyPower,
      project,
      ownTools,
      robot,
      navigator,
      localization,
      wheels,
      timestep,
      () -> torch().stow(),
      observe,
      frame -> welding != null && welding.workRegistered(frame));
  }

  /**
   * The cell's collision bodies for `arm` where it is now, without `ignored`, with the welding policy for the mission's
   * work: the torch and seam faces may come as close as the contact margin.
   */
  function collisionScene(arm:Manipulator, ignored:Array<String>):CollisionSceneBuilder {
    var positions = robot.robot.snapshot().positions;
    var scene = cellCollisionSnapshot(ignored).describe(arm,
      [for (index in arm.jointIndices()) positions.get(index)],
      CollisionClearance.MARGIN);
    processkit.WeldCollisionPolicy.apply(scene,
      scene.memberObjects(MissionWelding.members(mission)),
      processkit.WeldPathPlanner.AIR_MARGIN,
      CollisionClearance.CONTACT_MARGIN);
    return scene;
  }

  /** The welding torch, which a weld, registration or stow step needs. */
  function torch():MissionWelding {
    var active = welding;
    if (active == null) throw "This mission has no welding torch";
    return active;
  }

  /** Read live poses and carrier facts; CadBridge owns the collision geometry collection. */
  function cellCollisionSnapshot(ignored:Array<String>, ?forcedCarriers:Map<String, String>):CellCollisionCapture {
    function linkPose(index:Int, link:Int):Transform3 {
      var pose = simulation.linkPose(index, link);
      return Transform3.fromArrays(pose.position, pose.rotation);
    }
    var captured = services.cellCollision(robot.robot.id(), linkPose(robotIndex, 0), ignored);
    var toolMembers:Array<String> = [];
    for (tool in ownTools) for (member in tool.members) if (toolMembers.indexOf(member) < 0) toolMembers.push(member);
    captured.mechanism(robot.robot.id(),
      robot.model,
      robot.shapes,
      [for (index in 0...robot.model.links.length) linkPose(robotIndex, index)],
      toolMembers,
      robotkit.kinematics.RobotKinematics.observedState(robot.model, robot.robot.snapshot().positions.toArray()));
    var heldCarriers = handling.carriers();
    var objectsByBody = new Map<Int, GripObject>();
    for (entry in objects) objectsByBody.set(simulation.objectBody(entry.object).rawValue, entry);
    function carrier(entry:GripObject):Null<String> {
      var current:Null<GripObject> = entry;
      // A fastened housing and its screws follow the plate, including while a planned pickup
      // forces only the plate's future carrier. Preserve each descendant's own measured geometry.
      for (_ in 0...(objects.length + 1)) {
        if (current == null) return null;
        var name = current.id.startsWith("project:") ? current.id.substr(8) : current.id;
        var forcedMap = forcedCarriers;
        var forced = forcedMap == null ? null : forcedMap.get(name);
        if (forced != null) return forced;
        var confirmed = heldCarriers.get(name);
        if (confirmed != null) return confirmed;
        var body = simulation.objectCarrier(current.object);
        for (index in 0...robot.model.links.length) if (simulation.linkBody(robotIndex,
          index) == body) return robot.model.links[index].id;
        current = objectsByBody.get(body.rawValue);
      }
      throw "Collision capture found a cycle in the physical object carrier graph";
    }
    for (other in cellRobots) if (other != robot && other.parts.length > 0) {
      var index = other.parts[0].robotIndex;
      captured.mechanism(other.robot.id(),
        other.model,
        other.shapes,
        [for (link in 0...other.model.links.length) linkPose(index, link)]);
      var doorChannels = [
        for (channel in other.blueprint.channels) if (channel.id == RobotInterfaceChannels.DOOR_CLOSED) channel
      ];
      if (doorChannels.length > 0) {
        // A partly open jammed door still permits a checked retreat. Its actual
        // hull remains geometry; the protected zone applies when closed or cutting.
        var protectedZone = false;
        for (channel in other.blueprint.channels)
          if (channel.id == RobotInterfaceChannels.DOOR_CLOSED || channel.id == RobotInterfaceChannels.IN_CYCLE)
            switch other.runtime.channelValue(channel.id) {
              case Digital(value):
                if (value) protectedZone = true;
              case _:
                protectedZone = true;
            }
        if (protectedZone) for (sensor in other.blueprint.externalSensorLayout()) {
          var boxes = sensor.zoneBoxes;
          if (sensor.kind != "zone_input" || boxes == null) continue;
          var mount = linkPose(index, sensor.link)
            .compose(new Transform3(sensor.position.get(0), sensor.position.get(1), sensor.position.get(2),
            sensor.rotation.get(0), sensor.rotation.get(1), sensor.rotation.get(2),
            sensor.rotation.get(3)));
          for (box in 0...(boxes.length / 6).toInt()) {
            var shape = collisionkit.CollisionGeometry.Box(boxes.get(6 * box + 3),
              boxes.get(6 * box + 4),
              boxes.get(6 * box + 5));
            var vertices = collisionkit.CollisionBounds.of(shape, spatialkit.Transform3.identity()).corners();
            captured.fixture('robot-zone/${other.robot.id()}/${sensor.id}/$box',
              vertices,
              mount.compose(Transform3.fromTranslation(boxes.get(6 * box), boxes.get(6 * box + 1),
              boxes.get(6 * box + 2))));
          }
        }
      }
    }
    for (entry in objects) if (entry.id.startsWith("project:")) {
      if (captured.includes(entry.id.substr(8))) continue;
      var part = assemblyParts.get(entry.id);
      if (part == null || part.pieces.length == 0) continue;
      var pose = part.pose();
      captured.object(entry.id.substr(8),
        part.pieces,
        Transform3.fromArrays(pose.position, pose.rotation),
        carrier(entry),
        entry.object.motion == nativekit.sim.MotionType.Static ? CollisionOwner.Fixture : CollisionOwner.Loose);
    }
    for (entry in objects) {
      var name = entry.id.startsWith("project:") ? entry.id.substr(8) : entry.id;
      if (captured.includes(name) || ignored.indexOf(name) >= 0) continue;
      var vertices = entry.object.shape.convexVertices();
      if (vertices.length == 0) {
        var half = entry.object.shape.boundingHalfExtents();
        if (half == null) throw 'Joint clearance needs finite geometry for "${entry.id}"';
        vertices = collisionkit.CollisionBounds.of(collisionkit.CollisionGeometry.Box(half.x, half.y, half.z),
          Transform3.identity()).corners();
      }
      var pose = simulation.objectPose(entry.object);
      captured.object(name,
        [vertices],
        Transform3.from(new Vec3(pose.x, pose.y, pose.z), new Quat(pose.qx, pose.qy, pose.qz, pose.qw)),
        carrier(entry),
        entry.object.motion == nativekit.sim.MotionType.Static ? CollisionOwner.Fixture : CollisionOwner.Loose);
    }
    for (hull in depositedWeldHulls()) captured.fixture(hull.name, hull.vertices, Transform3.identity());
    return captured;
  }

  /**
   * The first pair of bodies closer than a weld is planned to keep them with the arm where it is now, or null (also when
   * the mission does not weld). With `contact` the torch is where it works, and may come as close as the contact margin.
   */
  public function clearanceViolation(contact:Bool):Null<ClearanceViolation> {
    var checked = registrationClearance;
    if (stepIndex >= 0 && stepIndex < mission.steps.length && mission.steps[stepIndex].kind == "findWork"
      && checked != null) {
      var positions = robot.robot.snapshot().positions;
      return checked.violation([for (index in registrationJoints) positions.get(index)], contact);
    }
    return welding == null ? null : welding.clearanceViolation(contact);
  }

  /** The arm that works the tool: its tool frame is the tool's contact connector, on the link that carries it. */
  static function toolArmOf(robot:AssemblyRobot, tool:SceneArtifactRobotTool):Manipulator {
    // The arm's tool frame: the tool's contact connector on the link that carries it, made with the robot.
    var tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (tcp == null) throw 'The robot has no frame for tool "${tool.contact.occurrence}"';
    var model = robot.model;
    return new Manipulator(model, model.links[0].id, tcp.id);
  }

  function toolArm(tool:SceneArtifactRobotTool):Manipulator return toolArmOf(robot, tool);

  /** The boxes that stand in the robot's way: above the floor and below its height; the floor itself and overhead boxes are not. */
  public static function standing(boxes:Array<FloorObstacle>):Array<FloorObstacle>
    return robotkit.navigation.FloorMap.standing(boxes, CLEARANCE);

  /**
   * An occupancy grid covering the obstacles and `poses` with a margin: a cell is occupied when its
   * square overlaps a box that stands within the robot's height.
   */
  public static function floorPlan(obstacles:Array<FloorObstacle>,
      poses:Array<Pose2>,
      margin:Float = MARGIN):OccupancyGrid2
    return robotkit.navigation.FloorMap.rasterize(obstacles, poses, RESOLUTION, margin, CLEARANCE, FRAME);

  function configureHoming():Void {
    var axes:Array<MotionAxisBlueprint> = [], axisJoints = new Map<String, Int>();
    var names = robot.robot.description().joints;
    for (joint in 0...robot.blueprint.jointCount) {
      var required = false;
      for (contact in robot.blueprint.switches) if (contact.role == "home"
        && contact.joint == names[joint]) required = true;
      if (!required) continue;
      var physical = robot.blueprint.joints[joint];
      if (physical.maxRate == null
        || physical.maxAcceleration == null) throw "Mission home axis requires physical drive limits";
      axes.push(new MotionAxisBlueprint(names[joint],
        [names[joint]],
        physical.lowerLimit,
        physical.upperLimit,
        physical.maxRate,
        physical.maxAcceleration,
        Math.max(physical.lowerLimit, Math.min(physical.upperLimit, 0.0)),
        [1.0],
        [0.0]));
      axisJoints.set(names[joint], joint);
    }
    homingStarted = false;
    homingSeconds = 0.0;
    if (axes.length == 0) {
      homing = null;
      homingComplete = true;
      return;
    }
    var encoders = new EncoderMonitor(robot.model, robot.runtime.snapshot().q.toArray());
    var slip = new StepperSlip(robot.robot.description().couplings,
      axisJoints,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    homingEncoders = encoders;
    homingSlip = slip;
    var view = new MotionSystem(robot.robot, new MotionSystemBlueprint(robot.model, robot.blueprint, axes, timestep));
    view.configureRuntimeHoming(robot.runtime, () -> {
      slip.rebaseAfterHoming();
      encoders.reset(robot.runtime.snapshot().q.toArray());
    }, simulation.homingSides(robotIndex));
    homing = view;
    homingComplete = false;
  }

  /** User-facing progress, including the startup sequence before the first mission step. */
  public function statusLabel(detailed:Bool = false):String {
    if (failure != null) return detailed ? "Mission failed: " + failure : "Mission failed";
    if (finished) return "Mission complete";
    var homeView = homing;
    if (!homingComplete && homeView != null) {
      if (!homingStarted) return "Waiting for home switches";
      var axis = homeView.homingAxis();
      var tail = axis == null ? null : axis.split("/").pop();
      var label = "Homing" + (tail == null ? "" : " " + tail.toUpperCase());
      if (!detailed) return label;
      var phase = switch homeView.homingStatus() {
        case "Seek":
          "finding switch";
        case "Backoff":
          "backing off switch";
        case "Approach":
          "locating switch edge";
        case "Return":
          "returning to home";
        default:
          "waiting for drive confirmation";
      };
      return label + " · " + phase;
    }
    return "Step " + (stepIndex + 1) + " / " + mission.steps.length + " · " + mission.steps[stepIndex].kind;
  }

  /** Allocation-free presentation inputs, shared by progress snapshots and retained views. */
  public function progressPhase():String return failure != null ? "failed" : finished ? "complete"
    : !homingComplete && homing != null ? "startup" : "executing";

  public function startupAxis():Null<String> return !homingComplete && homing != null ? homing.homingAxis() : null;

  public function startupPhase():Null<String> return homingComplete || homing == null ? null
    : !homingStarted ? "waiting" : homing.homingStatus();

  /** Structured presentation state; startup is separate from the first authored step. */
  public function progress():MissionProgress {
    return {
      phase: progressPhase(),
      stepIndex: stepIndex,
      completedInLoop: finished ? mission.steps.length : stepIndex,
      loop: mission.loop == true ? (completed / mission.steps.length).toInt() + 1 : 1,
      failure: failure
    };
  }

  public function feed():Void {
    if (recoveryPending) {
      advanceRecovery();
      return;
    }
    if (failure != null || finished) return;
    var runtimeState = robot.runtime.snapshot();
    if (runtimeState.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || runtimeState.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || runtimeState.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT) {
      failMission("Robot safety stop or runtime fault", RobotCellAlarm.EmergencyStop);
      return;
    }
    // A submitted stop reaches the runtime on its next tick. Do not submit a
    // fresh plan between that command and the observation that confirms it.
    if (operatorStopPending) return;
    var machineAlarm = signals.machineAlarm();
    if (machineAlarm != null) {
      failMission('CNC controller alarm ${machineAlarm.name}', machineAlarm.alarm);
      return;
    }
    var homeView = homing;
    if (!homingComplete && homeView != null) {
      try {
        if (!homingStarted) {
          var available = new Map<String, Bool>();
          for (frame in robot.robot.snapshot().sensors.toArray()) available.set(frame.sensorId, true);
          for (contact in robot.blueprint.switches) if (contact.role == "home" && !available.exists(contact.id)) return;
          homeView.home();
          homingStarted = true;
          return;
        }
        homingSeconds += timestep;
        homeView.update(timestep);
        if (homeView.homingStatus() != "Complete") return;
        homingComplete = true;
        handling.refreshRunners();
        if (welding != null) welding.refresh();
      } catch (error:Exception) {
        failMission('Mission homing: $error', RobotCellAlarm.MotionFailure);
        return;
      }
    }
    var snapshot = robot.robot.snapshot();
    var activeStep = mission.steps[stepIndex];
    var releasing = activeStep.kind == "place" ? handling.channelFor(activeStep) : bending.releasingChannel(activeStep);
    var dropped = handling.dropped(snapshot, releasing);
    if (dropped != null) {
      var held = handling.heldParts.get(dropped);
      failMission('Grasp sensor for "$dropped" opened while carrying ${held == null ? "a part" : held.occurrence}',
        RobotCellAlarm.PartDropped);
      return;
    }
    localization.update(snapshot);
    trackWheels(snapshot);
    var trips = energy;
    if (trips != null && trips.active()) {
      trips.advance(snapshot, mission, stepIndex, message -> failure = message);
      return;
    }
    if (trips != null && !isRunning(runner.status())
      && trips.begin(mission, stepIndex, message -> failure = message)) return;
    switch runner.status() {
      case Running:
      case _:
        var nextStep = mission.steps[stepIndex];
        var skill:Skill;
        try {
          skill = skillFor(nextStep);
        } catch (error:Exception) {
          var message = '$error';
          failMission('step $stepIndex (${nextStep.kind}) could not be planned: $message',
            alarmForFailure(nextStep));
          return;
        }
        if (!isRunning(runner.start(skill))) {
          settle();
          return;
        }
    }
    runner.update(snapshot, timestep);
    settle();
  }

  static function isRunning(status:SkillStatus):Bool return switch status {
    case Running: true;
    case _: false;
  };

  /** Retiring stops what runs, as before a reset. */
  public function dispose(?releases:Array<Void->Void>):Void beforeReset();

  /** Supplies the rendered laser profiler host to the mission's welding torch. */
  public function setLaserHost(host:Null<MissionLaserHost>):Void if (welding != null) welding.laserHost = host;

  /** Capture context uses the synchronized wheel estimate, never workpiece plant truth. */
  public function trackingRootEstimate(snapshot:RobotSnapshot):Null<Transform3> {
    var estimate = wheels == null ? null : wheels.state();
    if (estimate == null || estimate.sourceTimestampNs != snapshot.sourceTimestampNs
      || estimate.sourceClockId != snapshot.sourceClockId) return null;
    return SpatialOps.fromPose2(estimate.pose);
  }

  /** The step that was running stops through the robot's runtime, which still answers until the session resets. */
  public function beforeReset():Void {
    runner.cancel();
    var trips = energy;
    if (trips != null) trips.cancel();
    signals.deenergize();
    var activeHoming = homing;
    if (activeHoming != null && activeHoming.isMoving()) activeHoming.abort();
    clearJointMotions();
    if (welding != null) welding.releaseTracked();
  }

  /** Back to the first step; the next tick starts it from wherever the reset put the robot. */
  public function reset():Void {
    signals.deenergize();
    runner = new SkillRunner();
    clearJointMotions();
    // A reset starts the mission over, its camera calibration included.
    perception.reset();
    registeredWork = new Map<String, RegisteredWorkEvidence>();
    stepIndex = 0;
    completed = 0;
    screwResults.truncate(0);
    screwRuns.truncate(0);
    screwing = null;
    interruptedScrewSkill = null;
    recordedScrew = null;
    screwRun = null;
    recordedScrewRun = null;
    failure = null;
    alarmCode = null;
    failedStepIndex = -1;
    operatorStopPending = false;
    recoveryPending = false;
    recoveryPulsePending = false;
    recoveryOutputPending = false;
    recoveryElapsed = 0.0;
    recoveryStep = -1;
    finished = false;
    handling.reset();
    var trips = energy;
    if (trips != null) trips.reset();
    wheelsSeeded = false;
    scanned = null;
    sensed = new PerceptionSnapshot();
    configureHoming();
    bending.reset();
    if (welding != null) welding.reset();
  }

  public function robotId():robotkit.core.RobotId return robot.robot.id();

  /** The controlled assembly supplies the mission's measured runtime and mounted tool frames. */
  public function assemblyRobot():AssemblyRobot return robot;

  /** The index of the weld step the robot is welding now, or -1 when it is not welding. */
  public function weldingStep():Int {
    if (failure != null || !isRunning(runner.status()) || mission.steps[stepIndex].kind != "weld") return -1;
    return stepIndex;
  }

  /** The last weld planned: how long it took, and how the torch comes in. */
  public function planReport():String return welding == null ? "" : welding.planReport();

  /** How many times the arc was lost and the weld restarted, in the weld running or last run. */
  public function weldRestarts():Int return welding == null ? 0 : welding.restarts();

  /** Controller pulses are timed in feed(), never on render-frame presentation. */
  public function present():Void {}

  /** An accepted operator stop prevents planning before the runtime's next observation. */
  public function emergencyStopped():Void {
    if (!finished) operatorStopPending = true;
  }

  function failMission(message:String, code:RobotCellAlarm):Void {
    if (failure != null) return;
    failure = message;
    alarmCode = code;
    failedStepIndex = stepIndex;
    operatorStopPending = false;
    recoveryPending = false;
    recoveryPulsePending = false;
    recoveryOutputPending = false;
    // A latched mission fault must also abort the active motion or handling
    // plan; otherwise the robot would keep executing while the operator sees
    // a stopped mission.
    var activeSkill = runner.activeSkill();
    runner.cancel();
    interruptedScrewSkill = code == RobotCellAlarm.EmergencyStop
      && mission.steps[stepIndex].kind == "screw" && (activeSkill is robotkit.skill.ResumableSkill) && cast(activeSkill,
      robotkit.skill.ResumableSkill).canResume() ? cast(activeSkill, robotkit.skill.ResumableSkill) : null;
    signals.deenergize();
    if (welding != null) welding.releaseLaser();
  }

  function alarmForFailure(step:SceneArtifactMissionStep):RobotCellAlarm {
    var state = robot.runtime.snapshot();
    var emergencyStopped = state.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || state.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT;
    var picking = activeHandle;
    var looking = activeLook;
    var lookFailure:Null<PerceptionFailure> = null;
    if (looking != null && (looking is LookSkill)) lookFailure = (cast looking:LookSkill).failure;
    if (looking != null && (looking is SolveCameraSkill))
      lookFailure = (cast looking:SolveCameraSkill).failure;
    return MissionAlarmClassifier.classify(step,
      picking != null && picking.missedGrasp,
      emergencyStopped,
      lookFailure);
  }

  /**
   * Clear an operator-corrected fault and continue at its owning command. A failed
   * wait can point to the command it protects; the finished-step count and object
   * state are deliberately retained.
   */
  public function retryFailedStep():Bool {
    if (failure == null || failedStepIndex < 0 || recoveryPending) return false;
    var step = mission.steps[failedStepIndex];
    var resume = failedStepIndex;
    if (step.kind == "waitFor"
      && step.waitFor != null && step.waitFor.retryStep != null) resume = step.waitFor.retryStep;
    if (resume < 0 || resume > failedStepIndex) return false;
    // The safety-reset command is asynchronous. Writing an energised controller
    // output in this call can race the runtime while it still reports the stop.
    // Defer the machine reset pulse until a later tick observes a ready robot.
    // A robot-only assembly cell has no CNC fault-reset wire. Reset a machine only when this
    // controller actually owns its declared reset output; local robot safety is reset by the caller.
    recoveryOutputPending = [for (wire in project.signals()) if (wire.name == RobotInterfaceChannels.FAULT_RESET
      && wire.from.controller == mission.controllerId) wire].length > 0;
    recoveryPulsePending = false;
    recoveryElapsed = 0.0;
    recoveryStep = resume;
    recoveryPending = true;
    return true;
  }

  function advanceRecovery():Void {
    recoveryElapsed += timestep;
    var activeAlarm = signals.machineAlarmed();
    // CellSignals samples cabinet outputs before this member runs. Keep reset high
    // until the following controller image has carried it to the CNC cabinet.
    if (recoveryPulsePending) {
      recoveryPulsePending = false;
      try signals.write(RobotInterfaceChannels.FAULT_RESET, false) catch (_:Exception) {
        // Best-effort lowering of the reset pulse after the controller image has carried it.
      }
    }
    var state = robot.runtime.snapshot();
    var safetyStopped = state.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || state.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT;
    var safetyReady = !safetyStopped && state.safety == RobotKitRuntimeConstants.RK_SAFETY_READY;
    if (safetyReady) handling.holdCarriedGrips();
    if (recoveryOutputPending && safetyReady) {
      try signals.write(RobotInterfaceChannels.FAULT_RESET, true) catch (error:Exception) {
        recoveryPending = false;
        recoveryOutputPending = false;
        recoveryStep = -1;
        failure = 'Could not request machine fault reset: $error';
        alarmCode = RobotCellAlarm.RecoveryTimeout;
        return;
      }
      recoveryOutputPending = false;
      recoveryPulsePending = true;
      return;
    }
    if (!activeAlarm && safetyReady && !recoveryPulsePending) {
      // An operator may have reseated a dropped part. Keep its identity but
      // derive the placement and payload frame from the confirmed live grasp.
      if (handling.regrasp(robot.robot.snapshot())) {
        failure = null;
        alarmCode = null;
        failedStepIndex = -1;
        stepIndex = recoveryStep;
        recoveryStep = -1;
        recoveryPending = false;
        recoveryOutputPending = false;
        runner = new SkillRunner();
        var continuation = interruptedScrewSkill;
        interruptedScrewSkill = null;
        if (continuation != null && continuation.canResume()) {
          if (!isRunning(runner.start(continuation))) settle();
        } else clearJointMotions();
        return;
      }
    }
    if (recoveryElapsed >= 5.0) {
      recoveryPending = false;
      recoveryOutputPending = false;
      recoveryStep = -1;
      failure = activeAlarm ? "Fault reset did not clear the machine alarm; remove the cause and retry"
        : !safetyReady ? "The robot did not become ready for recovery; correct its safety state and retry"
        : "A carried gripper has no confirmed grasp; reseat the part and retry";
      alarmCode = RobotCellAlarm.RecoveryTimeout;
    }
  }

  /** After a tick: a finished step hands over to the next, a failed one stops the mission. */
  function settle():Void switch runner.status() {
    case Succeeded:
      recordScrewResult();
      var completedStep = mission.steps[stepIndex];
      if (completedStep.kind == "weld" && welding != null) welding.releaseLaser();
      if (completedStep.kind == "screw" && completedStep.screw != null) switch completedStep.screw {
        case Required(job):
          var report = screwRun == null ? null : screwRun.runReport();
          var result = screwing == null ? null : screwing.tighteningResult;
          var accepted = report != null ? report.finished && !report.failed
            && report.installed() != null : result != null && result.outcome == robotkit.tool.ScrewdriverContract.OK;
          if (!accepted) {
            failMission('Required fastening "${job.fastening}" failed after its qualified recovery attempts',
              RobotCellAlarm.FasteningFailure);
            return;
          }
        case _:
          {}
      }
      if (completedStep.kind == "pick" || completedStep.kind == "place") handling.finished(completedStep);
      // Different motion runners own their last commanded coordinates. A joint
      // move changes the handling station; a handling/process step invalidates
      // cached joint-move anchors before another controller takes over.
      if (mission.steps[stepIndex].kind == "moveJoints" || mission.steps[stepIndex].kind == "moveVia") {
        handling.refreshRunners();
      } else {
        clearJointMotions();
      }
      completed++;
      if (stepIndex + 1 < mission.steps.length
        || mission.loop == true) stepIndex = (stepIndex + 1) % mission.steps.length;
      else {
        finished = true;
        signals.deenergize();
      }
    case Failed(message):
      recordScrewResult();
      var code = alarmForFailure(mission.steps[stepIndex]);
      failMission('step $stepIndex (${mission.steps[stepIndex].kind}): $message', code);
    case _:
  }

  /** Disposes the native collision worlds owned by cached joint-motion planners. */
  function clearJointMotions():Void {
    for (name in jointMotions.keys()) {
      var cached = jointMotions.get(name);
      if (cached == null) continue;
      if (cached.motion.shutdownPlanning()
        != 0) throw 'Joint-motion planner "$name" did not stop before collision-world teardown';
      if (cached.space != null) cached.space.dispose();
    }
    jointMotions = new Map<String, CachedJointMotion>();
  }

  function configurationFor(step:SceneArtifactMissionStep):Null<motionkit.kinematics.SixAxisConfiguration> {
    var pin = step.configuration;
    if (pin == null) return null;
    return new motionkit.kinematics.SixAxisConfiguration(pin.shoulder, pin.elbow, pin.wrist, pin.turns);
  }

  function skillFor(step:SceneArtifactMissionStep):Skill {
    activeHandle = null;
    activeLook = null;
    switch step.kind {
      case "moveJoints":
        return withTimeout(step, jointMove(step));
      case "moveVia":
        return withTimeout(step, viaMove(step));
      case "signal":
        var command = step.signal;
        if (command == null) throw "Signal mission step has no command";
        return new MissionSignalSkill(command.name, command.value, signals.write);
      case "waitFor":
        var condition = step.waitFor;
        if (condition == null) throw "Wait mission step has no input condition";
        return new MissionWaitSkill(condition.name, condition.value, condition.timeout, signals.read);
      case "stow":
        return torch().stow();
      case "goTo":
        if (welding != null) welding.leaveStation();
        registeredWork = new Map<String, RegisteredWorkEvidence>();
        var activeNavigator = navigator;
        if (activeNavigator == null) throw "GoTo mission step has no navigator";
        var contact:Null<SceneContactWork> = null;
        if (stepIndex + 1 < mission.steps.length) {
          var next = mission.steps[stepIndex + 1];
          var nextContact = next.contactWork;
          if (next.kind == "findWork" && nextContact != null) contact = nextContact;
        }
        var tolerances = contactNavigationTolerances(contact);
        return new GoTo(activeNavigator,
          new NavigationGoal(floorPose(step), FRAME, tolerances[0], tolerances[1]),
          observe);
      case "pick":
        var picking = handling.pick(step, configurationFor(step));
        activeHandle = picking;
        return withTimeout(step, picking);
      case "place":
        return withTimeout(step, handling.place(step, configurationFor(step)));
      case "bend":
        return withTimeout(step, bending.bendSkill(step));
      case "regrip":
        return withTimeout(step, bending.regripSkill(step));
      case "weld":
        var weld = step.weld;
        if (weld == null) throw "Weld mission step has no weld definition";
        final activeWeld = weld;
        var welder = torch();
        return new processkit.skill.WeldPasses([
          for (pass in activeWeld.passes)() -> welder.pass(activeWeld, pass, configurationFor(step))
        ], [for (pass in activeWeld.passes) pass.interpassDwell]);
      case "screw":
        var job = step.screw;
        if (job == null) throw "Screw mission step has no fastening definition";
        return withTimeout(step, screwSkill(job, configurationFor(step)));
      case "findWork":
        var job = step.contactWork;
        if (job == null) throw "Contact mission step has no work definition";
        final activeJob = job;
        registeredWork.remove(activeJob.frame);
        var factory = newRegistration;
        if (factory == null) throw "Contact mission has no registration runner";
        final activeFactory = factory;
        return new processkit.skill.FindContactWork(() -> activeFactory(activeJob),
          (registration) -> acceptRegisteredWork(activeJob, registration));
      case "look" | "solveCamera":
        var looking = perception.look(step);
        activeLook = looking;
        return looking;
      default:
        throw 'Mission step kind "${step.kind}" is not supported';
    }
  }

  function withTimeout(step:SceneArtifactMissionStep, skill:Skill):Skill {
    var seconds = step.timeoutSeconds;
    return seconds == null ? skill : new MissionTimedSkill(skill, step.kind, seconds);
  }

  function recordScrewResult():Void {
    var run = screwRun;
    if (mission.steps[stepIndex].kind == "screw" && run != null) {
      if (run == recordedScrewRun) return;
      var report = run.runReport();
      for (attempt in report.attempts) if (attempt.disposition
        == processkit.screwdriving.FasteningRunReport.ScrewDisposition.Rejected) for (feeder in blowFeeds)
        if (feeder.model.transport.delivered == attempt.screw) feeder.confirmRejected(attempt.screw);
      screwRuns.push(report);
      for (attempt in report.attempts) screwResults.push(attempt.result);
      recordedScrewRun = run;
      return;
    }
    var active = screwing;
    if (mission.steps[stepIndex].kind != "screw" || active == null || active == recordedScrew) return;
    var result = active.tighteningResult;
    if (result == null) return;
    screwResults.push({
      fastening: result.fastening,
      torqueNm: result.torqueNm,
      angle: result.angle,
      outcome: result.outcome
    });
    recordedScrew = active;
  }

  static function livePart(part:SimulationAssemblyPart):Transform3 {
    var pose = part.pose();
    return Transform3.from(Vec3.fromArray(pose.position),
      new Quat(pose.rotation[0], pose.rotation[1], pose.rotation[2], pose.rotation[3]));
  }

  function screwSkill(invocation:ScrewInvocation, configuration:Null<motionkit.kinematics.SixAxisConfiguration>):Skill {
    screwRun = null;
    var job = materia.project.SceneScrewInvocation.job(invocation, mission.steps);
    if (job == null) throw "Screw invocation lost its qualified CAD job";
    var pass:FasteningPass = switch invocation {
      case Single(_), Required(_):
        SinglePass;
      case Snug(_, _):
        SnugPass;
      case Final(_):
        FinalPass;
    };
    var stopAtSeat = pass == SnugPass;
    var slot = switch invocation {
      case Snug(_, slot):
        slot;
      case _:
        job.slot;
    };
    var prior:Null<FasteningRunReport> = null;
    if (pass == FinalPass) {
      var matches = [for (report in screwRuns) if (report.fastening == job.fastening
        && report.pass == SnugPass) report];
      if (matches.length != 1 || !matches[0].finished
        || matches[0].fault != null) throw 'Final fastening "${job.fastening}" needs its exact completed snug report';
      prior = matches[0];
      if (prior.failed) {
        var skipped = new processkit.skill.SkippedFinalFastening(prior);
        screwRun = skipped;
        return skipped;
      }
    }
    var previous = prior;
    var recovery = job.recovery;
    if (recovery == null) {
      if (pass
        != SinglePass) throw 'Staged fastening "${job.fastening}" needs an explicit replacement and reject policy';
      return screwAttempt(job, configuration);
    }
    var installed = previous == null ? job.screw : previous.installed();
    if (installed == null || (installed != job.screw && installed
      != recovery.replacement.screw)) throw 'Final fastening "${job.fastening}" has no declared installed supply';
    var firstJob = installed == job.screw ? job : SceneScrewDefinition.replacement(job);
    var attemptLimit = previous == null ? 2 : 3 - previous.attempts.length;
    if (previous != null && (previous.attempts.length < 1
      || previous.attempts.length > 2 || (previous.attempts.length == 2 && installed != recovery.replacement.screw)))
      throw 'Final fastening "${job.fastening}" has an inconsistent snug supply history';
    var tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
    var sensor = tools.length == 1 ? tools[0].sensor : null;
    if (sensor == null) throw "Fastening recovery lost its screwdriver sensor";
    final activeSensor = sensor;
    var bin = assemblyParts.get("project:" + recovery.rejectMember);
    final activeJob = job;
    final activeRecovery = recovery;
    var sequence = new DriveFastening(activeJob.fastening,
      (index) -> {
        var selected = index == 0 ? firstJob : SceneScrewDefinition.replacement(activeJob);
        var skill = screwAttempt(selected, configuration, true, pass == FinalPass && index == 0, stopAtSeat, slot);
        return {screw: selected.screw, runner: skill.runner, skill: skill};
      }, (failed) -> new processkit.skill.RecoverScrew(failed,
        localization,
        () -> livePart(bin).compose(ScrewScenePlan.frame(activeRecovery.reject)),
        activeSensor), attemptLimit, pass);
    screwRun = sequence;
    return sequence;
  }

  function screwEntrySearchFactory(job:SceneScrew,
      arm:Manipulator, tool:SceneArtifactRobotTool):Null<ScrewPlan->Null<ScrewEntrySearch>> {
        var profile:Null<SceneArtifactScrewEntrySearch> = mission.screwEntrySearch;
        if (profile == null) return null;
        if (project.robotSensors() == null)
          throw 'Fastening "${job.fastening}" force search has no declared robot sensors';
        var declarations = [for (sensor in project.robotSensors()) if (sensor.id == profile.sensor
          && sensor.kind == "force_torque") sensor];
        if (declarations.length != 1 || declarations[0].mount.occurrence != tool.contact
          .occurrence)
          throw 'Fastening "${job.fastening}" force search sensor "${profile.sensor}" is not mounted on its screwdriver';
        var runtimeSensors = [for (sensor in robot.model.sensors) if (sensor.id == profile.sensor) sensor];
        if (runtimeSensors.length != 1 || runtimeSensors[0].kind != "force_torque" || runtimeSensors[0].frame
          == null)
          throw 'Fastening "${job.fastening}" has no mounted force/torque frame for sensor "${profile.sensor}"';
        var mountedSensorFrame:Null<Frame> = runtimeSensors[0].frame;
        var tcp:Null<Frame> = robot.toolFrames.get(tool.contact.occurrence);
        if (mountedSensorFrame == null || tcp == null || mountedSensorFrame.link
          != tcp.link) throw 'Fastening "${job.fastening}" force/torque sensor must share the screwdriver TCP link';
        var sensorFrame:Frame = mountedSensorFrame;
        var sensorPose = Transform3.from(new Vec3(sensorFrame.position[0], sensorFrame.position[1],
          sensorFrame.position[2]),
          new Quat(sensorFrame.rotation[0], sensorFrame.rotation[1], sensorFrame.rotation[2], sensorFrame.rotation[3]));
        var tcpPose = Transform3.from(new Vec3(tcp.position[0], tcp.position[1], tcp.position[2]),
          new Quat(tcp.rotation[0], tcp.rotation[1], tcp.rotation[2], tcp.rotation[3]));
        var tcpFromSensor = ForceGuidedScrewEntry.sensorTransformAtTcp(sensorPose, tcpPose);
        // The feed slide is a spring while the arm searches; the controller measures the tip through it.
        var capacity = tool.screwdriver;
        if (capacity == null) throw 'Fastening "${job.fastening}" force search lost its screwdriver capability';
        var feedJoint = -1;
        for (index in 0...robot.model.joints.length) if (robot.model.joints[index].id
          == capacity.feedJoint) feedJoint = index;
        if (feedJoint < 0) throw 'Fastening "${job.fastening}" force search lost its feed slide';
        var feed = {
          joint: feedJoint,
          axisAtTcp: processkit.screwdriving.ScrewdriverArmKinematics.feedAxisAtTip(robot.model, tcp.id,
            capacity.feedJoint)
        };
        final activeProfile = profile;
        return (plan:ScrewPlan) -> {
          if (plan == null
            || plan.fastening != job.fastening) throw "Force search received a different CAD fastening plan";
          var requiredTravel = materia.project.ScrewEntrySearchBounds.requiredTravelMeters(plan.approach,
            activeProfile.entryAdvanceMeters,
            activeProfile.regionHalfUMeters,
            activeProfile.regionHalfVMeters,
            activeProfile.maximumLinearSpeed * activeProfile.maximumStepSeconds);
          var minimumRunSeconds = materia.project.ScrewEntrySearchBounds.minimumRunSeconds(plan.approach,
            activeProfile.entryAdvanceMeters,
            activeProfile.approachSpeed,
            activeProfile.spiralRadiusMeters,
            activeProfile.spiralPitchMeters,
            activeProfile.spiralSpeed);
          if (activeProfile.maximumTravelMeters < requiredTravel || activeProfile.maximumRunSeconds
            < minimumRunSeconds)
            throw 'Fastening "${job.fastening}" force-search bounds cannot cover its CAD approach and spiral';
          var nominalEntry = ScrewScenePlan.frame(job.entry);
          var halfU = activeProfile.regionHalfUMeters, halfV = activeProfile.regionHalfVMeters;
          // How far the measured depth can sit from the true one: the motion within one sample and step.
          var depthTolerance = activeProfile.maximumLinearSpeed * (activeProfile.maximumAgeSeconds
            + activeProfile.maximumStepSeconds);
          var evidence = registeredWork.get(job.frame);
          if (evidence != null) {
            var nominalNormal = nominalEntry.transformVectorVec(new Vec3(0, 0, 1)).normalized();
            var nominalU = nominalEntry.transformVectorVec(new Vec3(1, 0, 0)).normalized();
            var nominalV = nominalEntry.transformVectorVec(new Vec3(0, 1, 0)).normalized();
            var registered = evidence.envelope.region(nominalEntry.translation(),
              nominalNormal,
              nominalU,
              nominalV,
              evidence.rootWork);
            halfU = Math.min(halfU, registered.halfU);
            halfV = Math.min(halfV, registered.halfV);
            depthTolerance += registered.normalTravel;
          }
          var limits = new ScrewEntryLimits(activeProfile.contactForceN,
            activeProfile.contactThresholdN,
            activeProfile.confirmationSamples,
            activeProfile.approachSpeed,
            activeProfile.maximumLinearSpeed,
            activeProfile.spiralRadiusMeters,
            activeProfile.spiralPitchMeters,
            activeProfile.spiralSpeed,
            activeProfile.spiralTrackingGainPerSecond,
            activeProfile.spiralTrackingToleranceMeters,
            activeProfile.entryAdvanceMeters,
            activeProfile.stallSeconds);
          var admittance = new CartesianAdmittance(new Wrench3(new Vec3(0, 0, -activeProfile.contactForceN),
            Vec3.zero()),
            activeProfile.virtualMass,
            activeProfile.damping,
            activeProfile.maximumLinearSpeed,
            activeProfile.maximumAngularSpeed,
            activeProfile.maximumStepSeconds);
          // The search streams short planned chunks, as a force-controlled cell streams positions: the drives' position
          // loops track them, so an arm held back by contact builds force up to its ratings instead of yielding like a
          // bare velocity loop. The lead covers one missed control step.
          var revisions = robot.runtime.snapshot();
          var motionLimits = PlanningLimits.ofGroup(arm,
            new SteadyLoads(),
            ARM_ACCELERATION,
            null,
            revisions.modelRevision,
            revisions.calibrationRevision);
          var servo = new ServoSession(robot.robot,
            arm,
            activeProfile.maximumStepSeconds,
            1e-3,
            1e-4,
            new motionkit.robot.ServoPlan.ServoPlanOptions(revisions.modelRevision,
            revisions.calibrationRevision,
            2 * activeProfile.maximumStepSeconds,
            motionLimits.acceleration));
          return new ForceGuidedScrewEntry(servo,
            limits,
            admittance,
            plan.entry,
            depthTolerance,
            activeProfile.sensor,
            sensorFrame.id,
            tcpFromSensor,
            Int64.fromFloat(activeProfile.maximumAgeSeconds * 1e9),
            activeProfile.maximumForceN,
            activeProfile.maximumTorqueNm,
            activeProfile.maximumTravelMeters,
            activeProfile.maximumTravelRadians,
            activeProfile.maximumRunSeconds,
            halfU,
            halfV,
            null,
            feed);
        };
      }

  function screwAttempt(job:SceneScrew,
      configuration:Null<motionkit.kinematics.SixAxisConfiguration>,
      plannedTravel:Bool = false,
      retightening:Bool = false,
      stopAtSeat:Bool = false,
      slot:Int = 0):processkit.skill.DriveScrew {
    var tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
    var arm = screwArm;
    if (tools.length != 1 || arm == null) throw 'Fastening "${job.fastening}" has no configured screwdriver arm';
    var tool = tools[0], capacity = tool.screwdriver, sensor = tool.sensor;
    if (capacity == null || sensor == null) throw 'Fastening "${job.fastening}" lost its screwdriver capability';
    var found = [for (driver in screwdrivers) if (driver.runtime == robot.runtime
      && driver.sensorId == sensor && driver.channels.start == tool.channel) driver];
    if (found.length != 1) throw 'Fastening "${job.fastening}" has no unique mounted screwdriver observer';
    var driver = found[0], screw = assemblyParts.get("project:" + job.screw);
    var tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (tcp == null) throw "Screwdriver lost its physical TCP";
    arm = ScrewdriverArmKinematics.atSpindle(robot.model,
      robot.rootLink,
      tcp.id,
      capacity.feedJoint,
      capacity.spindleJoint,
      driver.spindlePosition());
    screwArm = arm;
    var work = assemblyParts.get("project:" + job.frame),
      presenter = (switch (job.delivery) {
        case Presented: true;
        default: false;
      }) ? assemblyParts.get("project:" + job.presenter) : null;
    var clamped = assemblyParts.get("project:" + job.clamped);
    var clampedBody = clamped.freeObject ? clamped.freeBody() : null;
    if (clampedBody != null && clampedBody.motion != nativekit.sim.MotionType.Dynamic) clampedBody = null;
    var registeredFrame = requiresScrewRegistration(job);
    var workPose = () -> {
      if (registeredFrame) {
        var evidence = registeredWork.get(job.frame);
        if (evidence
          == null)
          throw 'Fastening "${job.fastening}" has no accepted measured placement for work frame "${job.frame}"';
        return evidence.world;
      }
      return livePart(work);
    };
    var qualifiedSlot = slot == 0 ? job.slot : slot;
    var screwJoint = ScrewScenePlan.joint(job, capacity.springRate);
    var threadEngagement = mission.screwEngagement;
    var physicalThread = threadEngagement != null
      && threadEngagement.mode == materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread;
    var finalContact = driver.configure(qualifiedSlot, {program: new TighteningProgram(job.program,
      stopAtSeat), joint: screwJoint, screw: screw.freeBody(), hand: job.hand, fixture: work,
      retightening: retightening, clamped: clampedBody, physicalThread: physicalThread, threadLeadMm: job.leadMm,
      physicalThreadMaxForceN: threadEngagement == null ? null : threadEngagement.maximumAxialForceN,
      physicalThreadStiffnessNPerM: threadEngagement == null ? null : threadEngagement.threadStiffnessNPerM,
      armOwnsAxialMotion: () -> {
        var currentRunner = screwing;
        return currentRunner != null && currentRunner.forceSearchOwnsAxialMotion();
      }, connection: {fastening: job.fastening, member: job.frame, face: job.threadFace},
        // The simulated device's thread is where the part physically is; only the plan uses the measured estimate.
        work: () -> ScrewScenePlan.work(job, livePart(work), screw.center)});
    if (retightening && finalContact == null) throw "Final setup lost its measured installed socket";
    var state = robot.runtime.snapshot();
    var planning = PlanningLimits.ofGroup(arm,
      new SteadyLoads(),
      ARM_ACCELERATION,
      null,
      state.modelRevision,
      state.calibrationRevision);
    var solver = new ManipulatorKinematics(arm, 1e-8);
    solver.preferTargetOrientation = true;
    var compiler = new ProgramCompiler(solver,
      planning.validation(),
      FRAME,
      planning.velocity,
      planning.acceleration,
      planning.jerk,
      planning.jerkProvenance,
      planning.startTolerances(0.005),
      null,
      0.002,
      0.2,
      0.00005,
      0.02,
      new IkTolerance(0.00005, 0.001, 300, 0.03));
    compiler.planningAssumptions = planning.assumptions.copy();
    compiler.planCheck = planning.check();
    var executing = new ManipulatorMotion(robot.robot,
      compiler,
      (_) -> null,
      () -> robot.runtime.pollEvents(),
      arm.jointIndices());
    var planningArm = arm;
    var cached:CachedJointMotion = {motion: executing, space: null};
    var prepareTravel:Null<Void->Null<String>> = null;
    if (plannedTravel) {
      jointMotions.set("screw:" + job.screw, cached);
      prepareTravel = () -> {
        if (executing.shutdownPlanning()
          != 0) throw "Screw transfer planner did not stop before replacing its collision world";
        if (cached.space != null) cached.space.dispose();
        cached.space = null;
        executing.reset();
        var reference = startingJointPositions(executing, planningArm.jointIndices());
        var escape:Null<{screw:String, link:String, contacts:Array<String>}> = null;
        var current = screwing;
        if (current != null && current.tighteningResult != null
          && current.tighteningResult.outcome == robotkit.tool.ScrewdriverContract.SCREW_LOST) {
          var activeCapacity = capacity;
          if (activeCapacity == null) throw "Lost-screw escape needs screwdriver capability";
          var spindle = [for (joint in robot.model.joints) if (joint.id == activeCapacity.spindleJoint) joint];
          if (spindle.length != 1) throw "Lost-screw escape needs its identified spindle joint";
          var jobPresenter = job.presenter;
          escape = {screw: job.screw,
            link: spindle[0].child.id,
            contacts: (switch (job.delivery) {
              case Presented: jobPresenter != null ? [jobPresenter, job.frame] : [job.frame];
              default: [job.frame];
            })};
        }
        var physicalThreadAttached = driver.physicalThreadAttached();
        var forcedCarriers:Null<Map<String, String>> = null;
        if (physicalThreadAttached) {
          var threadLink = robot.part("project:" + tool.contact.occurrence).linkIndex;
          if (threadLink < 0
            || threadLink >= robot.model.links.length)
            throw 'Physical thread has invalid tool carrier link $threadLink';
          forcedCarriers = new Map<String, String>();
          forcedCarriers.set(job.screw, robot.model.links[threadLink].id);
        }
        var planned = missionMotionPlanner(planningArm,
          reference,
          cellCollisionSnapshot([], forcedCarriers),
          escape,
          job.screw);
        cached.space = planned.space;
        compiler.motionPlanner = planned.planner;
        return null;
      };
    }
    var motion = new ScrewdrivingArmMotion(executing, 0.08, 0.01, prepareTravel);
    motion.configuration = configuration;
    var blowing:Null<SimulatedBlowFeed> = null;
    switch job.delivery {
      case BlowFeed(id):
        var candidates = [for (feeder in blowFeeds) if (feeder.definition.id == id) feeder];
        if (candidates.length != 1) throw 'Fastening "${job.fastening}" lost its explicit blow-feed device "$id"';
        blowing = candidates[0];
      case Presented:
        {}
    }
    var deliveryDevice = blowing;
    var outputs = new ChannelScrewdriverOutputs(robot.runtime, driver.channels);
    var searchFactory = screwEntrySearchFactory(job, arm, tool);
    var active = new ScrewdrivingRunner(motion, outputs, () -> {
      var device = deliveryDevice;
      if (device != null) {
        var receipt = device.reading();
        return receipt != null && receipt.present;
      }
      var sensorName = job.presentSensor;
      if (sensorName == null) return false;
      var present = missionInput(sensorName);
      return present == null ? false : switch present {
        case Digital(value):
          value;
        case _:
          false;
      };
    }, searchFactory);
    screwing = active;
    var supplies = [for (feeder in screwFeeders) if (feeder.definition.presenter == job.presenter
      && feeder.definition.inventory.indexOf(job.screw) >= 0) feeder];
    if (supplies.length > 1) throw "Screw attempt has ambiguous feeder ownership";
    var preparation:Null<robotkit.skill.Skill> = supplies.length == 0
      || retightening ? null : new processkit.skill.WaitForScrewFeeder(supplies[0].select(job.screw),
      supplies[0].definition.deliveryTimeout + supplies[0].definition.trackDelay);
    if (deliveryDevice != null
      && !retightening) preparation = new processkit.skill.ReceiveBlownScrew(deliveryDevice.select(job),
      deliveryDevice.definition.deliveryTimeout + deliveryDevice.definition.trackDelay,
      outputs,
      qualifiedSlot);
    final presenterPart = presenter;
    return new processkit.skill.DriveScrew(active,
      localization,
      () -> {
        var resolvedPresenter = presenterPart;
        return ScrewScenePlan.plan(job,
          resolvedPresenter == null ? null : livePart(resolvedPresenter),
          workPose(),
          finalContact,
          stopAtSeat,
          qualifiedSlot);
      },
        sensor,
        preparation);
  }

  function handlingToolChannel(step:SceneArtifactMissionStep):String return handling.channelFor(step);

  static function graspThreshold(tool:SceneArtifactRobotTool):Float return tool.kind == "gripper" ? 0.5 : 40.0;

  function handlingRunner(step:SceneArtifactMissionStep, channel:String):HandlingPlanRunner {
    var active = handling.runners.get(channel);
    if (active == null) throw 'Handling tool "$channel" has no arm runner';
    var approachDistance = step.approachDistance;
    return approachDistance == null ? active : active.withApproachDistance(approachDistance);
  }

  function acceptRegisteredWork(job:SceneContactWork, registration:processkit.ContactRegistrationRunner):Void {
    if (registration == null || registration.sequence == null || registration.sequence.result
      == null) throw "Contact registration completed without its accepted pose and source evidence";
    var measured = registration.workFrame;
    if (measured == null) throw "Contact registration completed without its accepted pose and source evidence";
    var envelope = registration.sequence.envelope;
    var measurements = registration.sequence.measurements;
    if (!envelope.containsWorkFrame(measured) || measurements.length
      != 6)
      throw "Contact registration pose or six typed source observations fall outside the saved uncertainty contract";
    var snapshot = robot.robot.snapshot();
    var worldFromRoot:Transform3;
    if (wheels != null) {
      var estimate = wheels.state();
      if (estimate == null
        || estimate.referenceFrame != FRAME || estimate.bodyFrame != robot.rootLink
        || estimate.sequence != snapshot.sourceSequence
        || estimate.sourceTimestampNs != snapshot.sourceTimestampNs
        || estimate.sourceClockId != snapshot.sourceClockId)
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      if (switch estimate.quality {
        case robotkit.localization.LocalizationQuality.Invalid:
          true;
        case _:
          false;
      }) throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      // ContactRegistrationSequence bounds and validates the measured arm-root
      // fit. The wheel map's global gauge is shared with welding; its absolute
      // covariance is not the local contact-search envelope.
      worldFromRoot = SpatialOps.fromPose2(estimate.pose);
    } else {
      var estimate = localization.state();
      if (estimate == null
        || estimate.referenceFrame != FRAME || estimate.bodyFrame != robot.rootLink
        || estimate.sequence != snapshot.sourceSequence)
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      if (switch estimate.quality {
        case robotkit.localization.LocalizationQuality.Invalid:
          true;
        case _:
          false;
      }) throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      var covariance = estimate.covariance;
      var planarTrace = covariance.xx + covariance.yy;
      var planarSpread = Math.sqrt(Math.max(0.0,
        (covariance.xx - covariance.yy) * (covariance.xx - covariance.yy) + 4.0 * covariance.xy * covariance.xy));
      var positionThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, 0.5 * (planarTrace + planarSpread)));
      var headingThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, covariance.yawYaw));
      var positionEnvelope = job.translation.length < 2 ? 0.0 : Math.min(job.translation[0], job.translation[1]);
      var headingEnvelope = job.rotation.length < 3 ? 0.0 : job.rotation[2];
      if (positionThreeSigma > positionEnvelope || headingThreeSigma
        > headingEnvelope) throw 'Contact registration map uncertainty exceeds the saved contact envelope: '
        + '3σ position=${positionThreeSigma} m / ${positionEnvelope} m, '
        + 'heading=${headingThreeSigma} rad / ${headingEnvelope} rad';
      worldFromRoot = SpatialOps.fromPose2(estimate.pose);
    }
    if (welding != null) welding.acceptMapFrame(job.frame, worldFromRoot.compose(measured));
    registeredWork.set(job.frame,
      {world: worldFromRoot.compose(measured), rootWork: measured, envelope: envelope, measurements: measurements});
  }

  /** Plans absolute mechanical coordinates on the chain ending at the named connector. */
  function jointMove(step:SceneArtifactMissionStep):Skill {
    var at = step.at;
    var targets = step.joints;
    if (at == null || targets == null) throw "Joint motion needs a mission frame and joint targets";
    var context = jointMotionContext(at);
    var q = startingJointPositions(context.motion, context.indices);
    setJointTargets(q, targets, context);
    return new MotionProgramSkill(context.motion,
      new MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(q), new MotionOptions(0, 0, 0, true),
      Blend.ExactStop)]));
  }

  /** A sequence of exact-stop Cartesian or joint points certified as timed arm motion. */
  function viaMove(step:SceneArtifactMissionStep):Skill {
    var at = step.at;
    var waypoints = step.poses;
    if (at == null || waypoints == null || waypoints.length == 0) throw "Via motion needs a frame and waypoints";
    var context = jointMotionContext(at);
    var q = startingJointPositions(context.motion, context.indices);
    var ops:Array<MotionOp> = [];
    for (waypointIndex in 0...waypoints.length) {
      var waypoint = waypoints[waypointIndex];
      if (waypoint.joints != null) {
        var goal = q.copy();
        setJointTargets(goal, waypoint.joints, context);
        // Pass intermediate joint waypoints without stopping where the compiler certifies the curve.
        var next = waypointIndex + 1 < waypoints.length ? waypoints[waypointIndex + 1] : null;
        var blend = next != null && next.joints != null ? Blend.FlyBy : Blend.ExactStop;
        ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(goal), new MotionOptions(0, 0, 0, true), blend));
        q = goal;
      } else {
        var pose = waypoint.pose;
        if (pose == null) throw "Via waypoint has no target";
        ops.push(MotionOp.MoveJ(MoveTarget.PoseTarget(Transform3.fromArrays(pose.position, pose.rotation),
          FRAME, null),
          new MotionOptions(0, 0, 0, true),
          Blend.ExactStop));
      }
    }
    return new MotionProgramSkill(context.motion, new MotionProgram(ops));
  }

  function jointMotionContext(at:SceneArtifactPlace):JointMotionContext {
    var name = AssemblyRobot.missionFrameName(at);
    var frame = robot.missionFrames.get(name);
    if (frame == null) throw 'The robot has no mission frame "$name"';
    var arm = new Manipulator(robot.model, robot.model.links[0].id, frame.id);
    var count = arm.group.count();
    var indices = [for (target in arm.toJointTargets([for (_ in 0...count) 0.0])) target.joint];
    var revision = robot.runtime.snapshot();
    var cached = jointMotions.get(name);
    if (cached != null && (Int64.compare(cached.motion.compiler.limits.modelRevision,
      revision.modelRevision) != 0 || Int64.compare(cached.motion.compiler.limits.calibrationRevision,
      revision.calibrationRevision) != 0)) {
      if (cached.motion.shutdownPlanning()
        != 0) throw 'Joint-motion planner "$name" did not stop before updating its reference';
      cached.motion.reset();
      if (cached.space != null) cached.space.dispose();
      jointMotions.remove(name);
      cached = null;
    }
    var motion = cached == null ? null : cached.motion;
    if (motion == null) {
      var limits = new ValidationLimits(count, revision.modelRevision, revision.calibrationRevision);
      var velocities:Array<Float> = [];
      var accelerations:Array<Float> = [];
      var jerks:Array<Float> = [];
      for (i in 0...count) {
        var bound = arm.group.limitsOf(i);
        if (bound.lower < bound.upper) limits.position(i, bound.lower, bound.upper);
        var rates = jointMotionPolicy.rates(robot.model.joints[indices[i]].type, bound);
        velocities.push(rates.velocity);
        accelerations.push(rates.acceleration);
        jerks.push(rates.jerk);
        limits.velocity(i, rates.velocity);
        limits.acceleration(i, rates.acceleration);
        limits.jerk(i, rates.jerk);
      }
      // moveVia compiles planned MoveJ operations. The CL7 collisionkit motion
      // planner certifies each joint-space edge and the timed rest-to-rest
      // trajectory follows those same edges; do not re-check it with the
      // process-clearance world, whose adjacent-link policy is different.
      var compiler = new ProgramCompiler(new ManipulatorKinematics(arm, 1e-8),
        limits,
        FRAME,
        velocities,
        accelerations,
        jerks,
        [for (_ in jerks) "MissionPlayer configured joint-motion policy jerk input"],
        StartTolerances.uniform(count, 0.005, 0.02, 0.2));
      motion = new ManipulatorMotion(robot.robot,
        compiler,
        signals.wired,
        () -> robot.runtime.pollEvents(),
        indices);
      cached = {motion: motion, space: null};
      jointMotions.set(name, cached);
    }
    if (cached == null) throw "Joint-motion cache was not created";
    if (motion.shutdownPlanning()
      != 0) throw 'Joint-motion planner "$name" did not stop before replacing its collision world';
    if (cached.space != null) cached.space.dispose();
    cached.space = null;
    motion.reset();
    var reference = startingJointPositions(motion, indices);
    // The controller and its limits are reusable; the door, loose inventory
    // and confirmed payload attachments belong to this move's live scene.
    var planned = missionMotionPlanner(arm, reference, cellCollisionSnapshot([]));
    cached.space = planned.space;
    motion.compiler.motionPlanner = planned.planner;
    motion.compiler.flyByCertificate = planned.space;
    return {motion: motion, arm: arm, indices: indices};
  }

  function startingJointPositions(motion:ManipulatorMotion, indices:Array<Int>):Array<Float> {
    var q = motion.commandedPositions();
    if (q == null) {
      // MotionProgramSkill compiles its first move from commanded setpoints.
      // The clearance partition must use that same start state; measured
      // positions can lag by a small tracking error and describe a different path.
      var positions = robot.robot.snapshot().setpointPositions;
      q = [for (index in indices) positions.get(index)];
    }
    return q;
  }

  function setJointTargets(q:Array<Float>,
      targets:Array<materia.project.SceneArtifact.SceneArtifactJointTarget>,
      context:JointMotionContext):Void {
    if (targets == null) throw "Joint motion has no targets";
    for (target in targets) {
      var found = false;
      for (i in 0...context.indices.length) {
        var joint = robot.model.joints[context.indices[i]];
        if (joint.name != target.joint) continue;
        if (placement == null || assembly == null) throw "Joint motion needs an assembly placement";
        var authored = [for (item in assembly.joints) if (item.id == target.joint) item];
        if (authored.length != 1) throw 'No mechanical joint "${target.joint}"';
        var scale = '${authored[0].type}' == "prismatic" ? metres : 1.0;
        var requested = target.position - placement.joint(target.joint) * scale;
        var limits = context.arm.group.limitsOf(i);
        if (limits.lower < limits.upper) {
          // Converting an authored absolute coordinate through its assembly
          // offset can put an exact stop target one ULP outside the model range.
          // Snap only that floating-point residue; reject any real overtravel.
          var tolerance = 1e-12 * Math.max(1.0, Math.max(Math.abs(limits.lower), Math.abs(limits.upper)));
          if (requested < limits.lower) {
            if (limits.lower - requested
              > tolerance) throw 'Joint "${target.joint}" target $requested is below its limit ${limits.lower}';
            requested = limits.lower;
          } else if (requested > limits.upper) {
            if (requested - limits.upper
              > tolerance) throw 'Joint "${target.joint}" target $requested is above its limit ${limits.upper}';
            requested = limits.upper;
          }
        }
        q[i] = requested;
        found = true;
      }
      if (!found) throw 'Joint "${target.joint}" is outside the selected mission chain';
    }
  }

  function missionMotionPlanner(arm:Manipulator,
      reference:Array<Float>,
      snapshot:CellCollisionCapture,
      ?escape:{screw:String, link:String, contacts:Array<String>},
      ?contactScrew:String):{
        planner:MotionPlanner,
        space:ManipulatorPlannerSpace
      } {
    var scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    var members = MissionWelding.members(mission);
    if (members.length > 0) processkit.ToolWorkCollisionPolicy.apply(scene,
      scene.memberObjects(members),
      processkit.WeldPathPlanner.AIR_MARGIN,
      processkit.WeldPathPlanner.AIR_MARGIN,
      CollisionClearance.CONTACT_MARGIN);
    var screwConnections = fasteningCollisionConnections();
    if (screwConnections.length > 0 || contactScrew != null) {
      var bitMember:Null<String> = null;
      if (contactScrew != null) {
        var driverTools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
        if (driverTools.length != 1 || driverTools[0].screwdriver
          == null) throw 'Fastening collision for "$contactScrew" needs exactly one screwdriver with CAD bit identity';
        bitMember = driverTools[0].screwdriver.bitMember;
      }
      processkit.screwdriving.ScrewCollisionPolicy.apply(scene,
        screwConnections,
        contactScrew,
        bitMember,
        CollisionClearance.MARGIN);
    }
    for (channel in handling.carrying.keys()) if (handling.carrying.get(channel) == true) {
      var held = handling.heldParts.get(channel), tool = handling.tools.get(channel);
      if (held == null || tool == null) throw "Confirmed payload lost its named tool or workpiece";
      var gripper = tool.gripper;
      if (tool.kind == "gripper" && gripper == null) throw "Held stock lost its typed gripper contact members";
      var cups = tool.suctionContacts;
      if (tool.kind == "suction" && (cups == null || cups.length == 0))
        throw "Held stock lost its typed suction contacts";
      var contacts = gripper == null ? (cups == null ? [tool.contact.occurrence] : [for (cup in cups) cup.occurrence])
        : gripper.padMembers;
      var pads = scene.contacts(contacts);
      for (name in scene.contacts([held.occurrence])) scene.payload(name,
        pads,
        CollisionPairRule.Allow,
        CollisionPairStatus.ProcessContact,
        0.0);
    }
    var world = new NativeCollisionWorld();
    var build = scene.build(world);
    var collisionSpace = new CollisionPlannerSpace(scene.description, build, scene.bodies, scene.margins());
    // The CAD-seated spindle envelope can start close to the active screw;
    // refine its remaining checked contacts to prove approach and retreat.
    if (contactScrew != null) collisionSpace.depthLimit = 16;
    var space = new ManipulatorPlannerSpace(collisionSpace, arm, reference, scene.bodies.reference.q);
    var planner:MotionPlanner = new RrtConnect(space, 17);
    if (escape != null) {
      var modelLink = scene.bodies.model.bodyIndex(escape.link);
      if (modelLink < 0) throw 'Lost-screw escape has no spindle link "${escape.link}"';
      // Each physical member on the link is its own described body following it.
      var spindleObjects = [for (i in 0...scene.description.objects.length) if (scene.description.objects[i].body >= 0
        && scene.bodies.carrier(scene.description.objects[i].body) == modelLink) i];
      var screwObjects = [for (name in scene.contacts([escape.screw])) scene.object(name)];
      if (spindleObjects.length
        == 0) throw 'Lost-screw escape has no collision geometry on spindle link "${escape.link}"';
      if (screwObjects.length == 0) throw 'Lost-screw escape has no observed geometry for screw "${escape.screw}"';

      // The transition may start with the loose screw inside the usual margin.
      // Measure only the identified screw/spindle pairs and retain half of each
      // positive gap, capped at the normal contact margin.
      var pairs:Array<collisionkit.CollisionPair> = [];
      var pairIndices:Array<{first:Int, second:Int}> = [];
      var pairKeys = new Map<String, Bool>();
      function addPairs(objects:Array<Int>):Void {
        for (first in spindleObjects) for (second in objects) {
          if (first == second
            || scene.description.objects[first].body == scene.description.objects[second].body) continue;
          var a = first, b = second;
          if (a > b) {
            var swap = a;
            a = b;
            b = swap;
          }
          var key = '$a\n$b';
          if (pairKeys.exists(key)) continue;
          pairKeys.set(key, true);
          pairIndices.push({first: a, second: b});
          var firstObject = scene.description.objects[a], secondObject = scene.description.objects[b];
          pairs.push(new collisionkit.CollisionPair(build.objects[a],
            build.objects[b],
            build.bodies[firstObject.body],
            build.bodies[secondObject.body]));
        }
      }
      addPairs(screwObjects);
      var screwPairCount = pairs.length;
      var fixtureObjects = [for (name in scene.contacts(escape.contacts)) scene.object(name)];
      if (fixtureObjects.length == 0) throw "Lost-screw escape has no observed contact fixtures";
      addPairs(fixtureObjects);
      if (pairs.length == 0) throw "Lost-screw escape has no identified spindle contact pairs";

      // Pose the model at the measured start before querying the exact pairs.
      var _ = space.violation(reference);
      var distances = build.world.pairDistances(pairs);
      if (distances.length != pairs.length) throw "Lost-screw escape could not measure every named contact pair";
      var escapeMargins:Array<{first:Int, second:Int, margin:Float, air:Float, contact:Float}> = [];
      for (i in 0...pairIndices.length) {
        var pair = pairIndices[i], margin = CollisionClearance.CONTACT_MARGIN;
        if (i < screwPairCount && distances[i].distance > 0) margin = Math.min(margin, distances[i].distance / 2);
        escapeMargins.push({
          first: build.objects[pair.first],
          second: build.objects[pair.second],
          margin: margin,
          air: scene.description.marginBetweenObjects(pair.first, pair.second),
          contact: scene.description.marginBetweenObjects(pair.first, pair.second, true)
        });
      }
      collisionSpace.depthLimit = 20;
      planner = new ScrewEscapePlanner(space, space, new ManipulatorKinematics(arm, 1e-8), world, escapeMargins);
    }
    return {planner: planner, space: space};
  }

  /** Rebuild exact screw/clamp and screw/thread pairs carried by CAD-derived fastening jobs. */
  function fasteningCollisionConnections():Array<{screw:String, member:String}> {
    var result:Array<{screw:String, member:String}> = [];
    var keys = new Map<String, Bool>();
    function add(screw:String, member:String):Void {
      var key = '${screw.length}:$screw${member.length}:$member';
      if (keys.exists(key)) return;
      keys.set(key, true);
      result.push({screw: screw, member: member});
    }
    var jobs:Array<SceneScrew> = [], seenJobs = new Map<String, Bool>();
    for (step in mission.steps) if (step.screw != null) {
      var job = materia.project.SceneScrewInvocation.job(step.screw, mission.steps);
      if (job != null && !seenJobs.exists(job.fastening)) {
        seenJobs.set(job.fastening, true);
        jobs.push(job);
      }
    }
    if (jobs.length == 0) return result;
    for (job in jobs) {
      var replacement = job.recovery == null ? null : job.recovery.replacement.screw;
      for (screw in [job.screw, replacement]) if (screw != null) {
        add(screw, job.clamped);
        add(screw, job.frame);
      }
    }
    return result;
  }

  function writeMissionOutput(name:String, value:Bool):Void signals.write(name, value);

  /** Read a controller-to-controller wire first, then this robot's local field sensors. */
  function missionInput(name:String):Null<EventValue> return signals.read(name);

  function deenergizeMissionOutputs():Void signals.deenergize();

  /** Plan the mobile welding stow from measured joints against the live work and deposited bead geometry. */
  function stow():Skill return torch().stow();

  /** Builds one weld pass using the shared welding runner. */
  function weldPassSkill(weld:SceneArtifactWeld,
      pass:materia.project.SceneArtifact.SceneArtifactWeldPass,
      ?configuration:motionkit.kinematics.SixAxisConfiguration):Skill return torch().pass(weld, pass, configuration);

  function requiresRegistration(weld:SceneArtifactWeld):Bool {
    for (step in mission.steps) if (step.kind == "findWork"
      && step.contactWork != null && step.contactWork.frame == weld.frame) return true;
    return false;
  }

  function requiresScrewRegistration(job:SceneScrew):Bool {
    for (step in mission.steps) if (step.kind == "findWork"
      && step.contactWork != null && step.contactWork.frame == job.frame) return true;
    return false;
  }

  /** The world pose of a weld's reference member now, or the world's own when the weld names none. */
  function referenceFrame(weld:SceneArtifactWeld):Transform3 {
    var frameName = weld.frame;
    if (frameName == null || frameName == "") return Transform3.identity();
    if (requiresRegistration(weld)) {
      var evidence = registeredWork.get(frameName);
      if (evidence == null) throw "Weld work has no accepted map-frame registration at this station";
      return evidence.world;
    }
    var live = assemblyParts.get("project:" + frameName).pose();
    return Transform3.from(new Vec3(live.position[0], live.position[1], live.position[2]),
      new Quat(live.rotation[0], live.rotation[1], live.rotation[2], live.rotation[3]));
  }

  /**
   * The weld a mission step describes, as a plan in the map frame (the world). Its path is given relative to the
   * workpiece's reference member, and that member is found where it stands when the step starts, as a pick finds its part,
   * so the weld follows a workpiece that is not where it was designed. A weld with no frame is in the assembly as designed.
   */
  function weldPlan(weld:SceneArtifactWeld,
      pass:materia.project.SceneArtifact.SceneArtifactWeldPass):WeldPlan
    return processkit.WeldScenePlan.pass(weld, pass, referenceFrame(weld));

  /**
   * What the lidar sees beyond the map, in the map frame, read once per scan: a scan's obstacles stay where
   * they were seen until the next one, however far the robot moves meanwhile.
   */
  function observe(snapshot:RobotSnapshot):PerceptionSnapshot {
    var reading = scanning;
    var name = scanner;
    if (reading == null || name == null) return idle;
    var sequence:Null<Int64> = null;
    for (frame in snapshot.streamSequences) if (frame.streamId == name) sequence = frame.sequence;
    if (sequence == null) return idle;
    var latest:Int64 = sequence;
    var before = scanned;
    if (before != null && Int64.compare(before, latest) == 0) return sensed;
    scanned = latest;
    sensed = reading.observeRobotSnapshot(snapshot,
      robot.model,
      robot.blueprint,
      robot.rootLink,
      robot.robot.streams().latestFrames());
    return sensed;
  }

  /** Runs wheel odometry beside the truth, starting from where the truth stands. */
  function trackWheels(snapshot:RobotSnapshot):Void {
    var odometry = wheels;
    var truth = localization.state();
    if (odometry == null || truth == null) return;
    if (!wheelsSeeded) {
      odometry.reset(truth.pose);
      wheelsSeeded = true;
    }
    odometry.update(snapshot);
  }

  /** The route, map, sensed obstacles, odometry and guard as a view draws them; null when the mission does not drive. */
  public function overlay():Null<MissionOverlay> {
    var map = costmap;
    var driver = navigator;
    var base = robot.mobile;
    var footprint = base == null ? null : base.footprint;
    if (map == null || driver == null || base == null || footprint == null) return null;
    var path = driver.activePath;
    var estimate = wheels == null ? null : wheels.state();
    var outline:Array<Pose2> = [];
    if (estimate != null) {
      outline = [for (corner in footprint.vertices()) estimate.pose.compose(new Pose2(corner.x, corner.y))];
    }
    return {
      route: path == null ? [] : path.poses(),
      costmap: map,
      obstacles: map.dynamicLayer(),
      odometry: estimate == null ? null : estimate.pose,
      outline: outline,
      guard: guard == null ? MotionGuardState.Clear : guard.state
    };
  }

  /** What the navigator is doing about the current goal. */
  public function navigating():String return navigator == null ? "idle" : '${navigator.status}';

  /** How many times the navigator has replanned the current goal. */
  public function replans():Int return navigator == null ? 0 : navigator.replanCount;

  /** The current energy-transfer phase, for the mission view and bounded execution diagnostics. */
  public function energyTransferPhase():String {
    var trips = energy;
    return trips == null ? "idle" : trips.phase();
  }

  /**
   * A station approach precedes touch registration. Spend at most half of its
   * declared translation/heading envelope on base parking error so probing
   * retains clearance and reach margin for the actual part displacement.
   */
  public static function contactNavigationTolerances(contact:Null<SceneContactWork>):Array<Float> {
    var position = POSITION_TOLERANCE, heading = HEADING_TOLERANCE;
    if (contact != null) {
      if (contact.translation.length >= 2) {
        var planar = Math.min(contact.translation[0], contact.translation[1]);
        if (Math.isFinite(planar) && planar > 0.0) position = Math.min(position, planar * 0.5);
      }
      if (contact.rotation.length >= 3
        && Math.isFinite(contact.rotation[2]) && contact.rotation[2] > 0.0) heading = Math.min(heading,
        contact.rotation[2] * 0.5);
    }
    return [position, heading];
  }

  /** Explicit tool rotations need accurate seating, including on thin stock. */
  function orientedHandlingTool(channel:String):Bool {
    for (step in mission.steps) if ((step.toolRotation != null || step.kind == "regrip") && (step.tool == null
      || step.tool == channel)) return true;
    return false;
  }

  /** Where a tool's contact is now, in metres: a handling tool's or the torch's. */
  public function toolContact(channel:String):Vec3 {
    var torch = torchKinematics;
    var tool = torch != null && torch.channel == channel ? torch.kinematics : handling.kinematics.get(channel);
    if (tool == null) throw 'The mission has no tool frame for "$channel"';
    var tip = tool.tip;
    var link = simulation.linkPose(robotIndex, tool.link);
    var at:AssemblyFrame = {
      x: link.position[0],
      y: link.position[1],
      z: link.position[2],
      qx: link.rotation[0],
      qy: link.rotation[1],
      qz: link.rotation[2],
      qw: link.rotation[3]
    };
    var point = AssemblyFrames.transformPoint(at, tip.x, tip.y, tip.z);
    return new Vec3(point.x, point.y, point.z);
  }

  public static function floorPose(step:SceneArtifactMissionStep):Pose2 {
    var pose = step.pose;
    if (pose == null) throw 'Mission step "${step.kind}" needs a pose';
    return new Pose2(pose.x, pose.y, pose.yaw);
  }
}

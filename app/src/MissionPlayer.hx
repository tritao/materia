package app;

import robotkit.collision.CollisionSceneBuilder;
import cadbridge.CellCollisionSnapshot;
import robotkit.collision.CollisionSceneBuilder.CollisionOwner;

import collisionkit.native.NativeCollisionWorld;
import cadkit.sheetmetal.Point2;
import cadkit.sheetmetal.SheetDefinitionCodec;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.process.ProcessTooling;
import machinekit.pressbrake.PressCarrier;
import machinekit.pressbrake.SimulatedSheetStroke;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.PressStationGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import processkit.skill.BendRunner;
import processkit.skill.BendRunner.BendRunnerSettings;
import processkit.tool.PressBrakeDevice;
import processkit.pressbrake.PressBrakeChannels;
import motionkit.robot.ServoPlan.ServoPlanOptions;
import motionkit.robot.CollisionPlannerSpace;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import motionkit.robot.ManipulatorPlannerSpace;
import motionkit.planner.MotionPlanner;
import motionkit.planner.PlannerSpace;
import motionkit.planner.RrtConnect;
import app.SimulatedTools.GripObject;
import cadkit.modeling.AssemblyState;
import haxe.Int64;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactMobileEnergy;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifact.SceneArtifactScrewEntrySearch;
import materia.project.SceneArtifact.SceneArtifactTorch;
import materia.project.SceneArtifact.SceneArtifactTorchPose;
import materia.project.SceneArtifact.SceneArtifactMissionWaypoint;
import materia.project.SceneArtifact.SceneArtifactWeld;
import materia.project.SceneContactRegistration.SceneContactWork;
import processkit.perception.ContactPoseEnvelope;
import processkit.perception.ContactMeasurement;
import processkit.screwdriving.ForceGuidedScrewEntry;
import processkit.screwdriving.ScrewEntryController.ScrewEntryLimits;
import motionkit.robot.HandlingPlanRunner;
import motionkit.kinematics.IkTolerance;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.CartesianAdmittance;
import motionkit.robot.ServoSession;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.robot.MotionProgramSkill;
import motionkit.event.EventValue;
import motionkit.trajectory.ValidationLimits;
import motionkit.program.MotionProgram;
import motionkit.program.MotionOp;
import motionkit.program.MoveTarget;
import motionkit.program.Blend;
import motionkit.kinematics.Pose3;
import motionkit.MotionOptions;
import motionkit.robot.MotionSystem;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.JointMotionPolicy;
import motionkit.axis.MotionAxisBlueprint;
import motionkit.robot.StepperSlip;
import robotkit.runtime.EncoderMonitor;
import motionkit.robot.PlanningLimits;
import processkit.WeldingPlanRunner;
import processkit.screwdriving.ScrewScenePlan;
import processkit.screwdriving.ScrewdrivingRunner;
import processkit.screwdriving.ScrewPlan;
import processkit.screwdriving.ScrewEntrySearch;
import processkit.screwdriving.ScrewdrivingArmMotion;
import processkit.screwdriving.ScrewdriverArmKinematics;
import processkit.screwdriving.ChannelScrewdriverOutputs;
import processkit.screwdriving.TighteningProgram;
import processkit.screwdriving.ScrewdrivingRunner.TighteningResult;
import processkit.simulation.SimulatedScrewdriver;
import materia.project.SceneScrewDefinition.SceneScrew;
import materia.project.SceneScrewDefinition;
import processkit.skill.DriveFastening;
import processkit.skill.FasteningExecution;
import processkit.screwdriving.FasteningRunReport.FasteningPass;
import materia.project.SceneScrewInvocation.ScrewInvocation;
import processkit.screwdriving.FasteningRunReport;
import processkit.WeldStowPlanner;
import processkit.skill.WeldPlan;
import processkit.skill.WeldSeam;
import processkit.tool.WeldArcModel;
import robotkit.spatial.Quat;
import robotkit.spatial.Transform3;
import robotkit.collision.CollisionClearance;
import robotkit.manipulation.ClearanceViolation;
import robotkit.manipulation.Manipulator;
import robotkit.manipulation.Grasp;
import robotkit.manipulation.Grasp.GraspFrame;
import robotkit.manipulation.Grasp.GraspPlane;
import robotkit.model.Frame;
import robotkit.model.SteadyLoads;
import robotkit.skill.HandlePart;
import robotkit.spatial.Vec3;
import robotkit.spatial.Wrench3;
import robotkit.localization.SimulationTruthLocalization;
import robotkit.localization.Localization;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.mobile.Pose2;
import robotkit.navigation.AStarPlanner;
import robotkit.navigation.Costmap2;
import robotkit.navigation.MotionGuard;
import robotkit.navigation.MotionGuardState;
import robotkit.navigation.Navigation;
import robotkit.navigation.NavigationGoal;
import robotkit.navigation.Navigator;
import robotkit.navigation.OccupancyCell;
import robotkit.navigation.OccupancyGrid2;
import robotkit.perception.FrameAwarePerception;
import robotkit.perception.LidarFreeSpace;
import robotkit.perception.LidarMapFilter;
import robotkit.perception.LidarObstaclePerception;
import robotkit.perception.Obstacle;
import robotkit.perception.PerceptionSnapshot;
import robotkit.runtime.Simulation;
import robotkit.skill.GoTo;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillRunner;
import robotkit.skill.SkillStatus;
import robotkit.skill.SkillResult;
import robotkit.core.RobotSnapshot;
import cnckit.controller.RobotInterfaceAlarm;
import cnckit.controller.RobotInterfaceChannels;

/** A box held where it stands: centre, half extents and heading, in metres and radians. */
typedef FloorObstacle = robotkit.navigation.FloorMap.FloorBox;

private typedef InterfaceAlarmRead = {
  var valid:Bool;
  var code:RobotInterfaceAlarm;
}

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
    this.name = name; this.value = value; this.write = write;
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
    this.name = name; this.expected = expected; this.timeout = timeout; this.read = read;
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
private class MissionTimedSkill implements Skill {
  final inner:Skill;
  final label:String;
  final timeout:Float;
  final lifecycle = new SkillLifecycle();
  var elapsed = 0.0;

  public function new(inner:Skill, label:String, timeout:Float) {
    this.inner = inner; this.label = label; this.timeout = timeout;
  }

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
    case Succeeded: lifecycle.succeed('$label completed');
    case Failed(message): lifecycle.fail('$label: $message');
    case Cancelled: lifecycle.cancel();
    case Idle: lifecycle.fail('$label returned to idle');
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

private typedef HandlingToolKinematics = {var link:Int; var tip:AssemblyFrame;}

typedef MissionProgress = {
  var phase:String;
  var stepIndex:Int;
  var completedInLoop:Int;
  var loop:Int;
  var failure:Null<String>;
}

private enum EnergyTransferStage {
  NoEnergyTransfer;
  StowingForDock;
  ToChargingDock;
  SettlingAtDock;
  ChargingAtDock;
  ReturningFromDock;
  SettlingAtStation;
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
class MissionPlayer implements SessionMember {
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
  var recordedScrew:Null<ScrewdrivingRunner> = null;
  /** Why the mission stopped, or null while it runs. */
  public var failure(default, null):Null<String> = null;
  /** Stable alarm code for the operator panel and recovery decision. */
  public var alarmCode(default, null):Null<MissionAlarmCode> = null;

  /**
   * The process channels a robot cabinet's mission works its devices through: the press handshake when it bends.
   * Every other wired channel takes its value type from its terminal.
   */
  public static function processChannels(mission:Null<SceneArtifactMission>,
      control:materia.project.SceneArtifact.SceneArtifactCellController):Null<Array<robotkit.execution.ProcessChannelDeclaration>> {
    if (mission == null || mission.controllerId != control.id || [for (step in mission.steps) if (step.kind == "bend") step].length == 0)
      return null;
    var requests = processkit.pressbrake.PressBrakeChannels.requestDeclarations();
    for (channel in requests) if (control.channels.indexOf(channel.id) < 0)
      throw 'Bending robot cabinet "${control.id}" has no wired output "${channel.id}"';
    return requests;
  }
  /** Every step is done and the mission does not loop: nothing more to run until a reset. */
  public var finished(default, null):Bool = false;
  /** Latest physical bend operation, retained for measured process diagnostics. */
  public var lastBend(default, null):Null<BendMissionSkill> = null;
  public var lastRegrip(default, null):Null<processkit.skill.Regrip> = null;

  final robot:AssemblyRobot;
  var homing:Null<MotionSystem> = null;
  var homingStarted:Bool = false;
  var homingComplete:Bool = false;
  public var homingSeconds(default, null):Float = 0.0;
  var homingEncoders:Null<EncoderMonitor> = null;
  var homingSlip:Null<StepperSlip> = null;
  final cellRobots:Array<AssemblyRobot>;
  final sheetStocks:Array<SimulatedSheetStock>;
  var runner = new SkillRunner();
  var jointMotions = new Map<String, CachedJointMotion>();
  /** Handling tool definitions, planning contexts and physical contacts, keyed by their logical channel. */
  final handlingTools:Map<String, SceneArtifactRobotTool> = new Map();
  final gripperTools:Map<String, SceneArtifactRobotTool> = new Map();
  final handlingRunners:Map<String, HandlingPlanRunner> = new Map();
  final newHandlingByChannel:Map<String, Void->HandlingPlanRunner> = new Map();
  final toolKinematics:Map<String, HandlingToolKinematics> = new Map();
  /** The arm and its torch, when the mission welds; and the torch's weld sensor. */
  var welding:Null<WeldingPlanRunner>;
  final newWelding:Null<Void->WeldingPlanRunner>;
  final weldSensor:Null<String>;
  final newRegistration:Null<SceneContactWork->processkit.ContactRegistrationRunner>;
  /** Accepted pose, remaining bounds and source observations retained across dock excursions. */
  var registeredWork = new Map<String, RegisteredWorkEvidence>();
  /** What welds are planned clear of, and where the arm's joints are among the robot's. */
  var clearance:Null<CollisionClearance> = null;
  var clearanceJoints:Array<Int> = [];
  /** Runtime weld metal in world coordinates, read before each pass is planned. */
  public var depositedWeldHulls:Void -> Array<{name:String, vertices:Array<Float>}> = () -> [];
  final robotIndex:Int;
  final simulation:Simulation;
  final weldAcceleration:Float;
  final objects:Array<GripObject>;
  final project:ProjectDocumentSession;
  /** The tools this program's controller carries; other controllers' tools belong to their own programs. */
  final ownTools:Array<SceneArtifactRobotTool>;
  final assembly:Null<AssemblyDefinition>;
  final placement:Null<AssemblyState>;
  final metres:Float;
  /** Each jaw keeps its own workpiece and measured pickup transform during overlap. */
  final heldParts:Map<String, SceneArtifactPlace> = new Map();
  final currentGrasps:Map<String, GraspFrame> = new Map();
  final heldToolOffsets:Map<String, Vec3> = new Map();
  final heldToolRotations:Map<String, Quat> = new Map();
  final heldToolYaws:Map<String, Float> = new Map();
  final heldApproaches:Map<String, Vec3> = new Map();
  final carryingTools:Map<String, Bool> = new Map();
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
  final cellInput:Null<String->Null<EventValue>>;
  final cellOutput:Null<String->Bool->Void>;
  final cellValueOutput:Null<String->EventValue->Void>;
  var missionOutputs = new Map<String, Bool>();
  var failedStepIndex:Int = -1;
  var recoveryPending:Bool = false;
  var recoveryPulsePending:Bool = false;
  var recoveryOutputPending:Bool = false;
  var recoveryElapsed:Float = 0.0;
  var recoveryStep:Int = -1;
  final jointMotionPolicy:JointMotionPolicy;
  final idle = new PerceptionSnapshot();
  final energyPower:Null<SimulatedMobilePower>;
  var energyStage:EnergyTransferStage = NoEnergyTransfer;
  var energyRunner:Null<SkillRunner> = null;
  var energyReturnPose:Null<Pose2> = null;
  var energyHandoffAt:Int64 = Int64.ofInt(0);
  var energyTargetWattHours:Float = 0.0;
  var energyChargeStartWattHours:Float = 0.0;
  var energyReadyStep:Int = -1;
  public var energyDockTrips(default, null):Int = 0;
  public var energyChargedWattHours(default, null):Float = 0.0;
  public var energyChargeSeconds(default, null):Float = 0.0;

  public function new(mission:SceneArtifactMission, robot:AssemblyRobot, simulation:Simulation, robotIndex:Int,
      timestep:Float, obstacles:Array<FloorObstacle>, objects:Array<GripObject>, project:ProjectDocumentSession, cellRobots:Array<AssemblyRobot>, ?cellInput:String->Null<EventValue>, ?cellOutput:String->Bool->Void, ?jointMotionPolicy:JointMotionPolicy, weldAcceleration:Float = ARM_ACCELERATION, ?energyPower:SimulatedMobilePower, ?screwdrivers:Array<SimulatedScrewdriver>, ?screwFeeders:Array<SimulatedScrewFeeder>, ?blowFeeds:Array<SimulatedBlowFeed>, ?sheetStocks:Array<SimulatedSheetStock>, ?cellValueOutput:String->EventValue->Void) {
    if (!Math.isFinite(weldAcceleration) || weldAcceleration <= 0.0 || weldAcceleration > ARM_ACCELERATION)
      throw "Invalid welding planning acceleration";
    if (mission.steps.length == 0) throw "A mission needs steps";
    this.mission = mission;
    this.robot = robot;
    this.cellRobots = cellRobots.copy();
    this.sheetStocks = sheetStocks == null ? [] : sheetStocks.copy();
    if (this.cellRobots.indexOf(robot) < 0) this.cellRobots.push(robot);
    this.timestep = timestep;
    this.cellInput = cellInput;
    this.cellOutput = cellOutput;
    this.cellValueOutput = cellValueOutput;
    this.jointMotionPolicy = jointMotionPolicy == null ? JointMotionPolicy.mission() : jointMotionPolicy;
    this.obstacles = standing(obstacles);
    this.simulation = simulation;
    this.weldAcceleration = weldAcceleration;
    this.energyPower = energyPower;
    this.objects = objects;
    this.robotIndex = robotIndex;
    this.project = project;
    ownTools = [for (tool in project.robotTools) if (tool.controller == mission.controllerId) tool];
    this.screwdrivers = screwdrivers == null ? new Array<SimulatedScrewdriver>() : screwdrivers.copy();
    this.screwFeeders = screwFeeders == null ? new Array<SimulatedScrewFeeder>() : screwFeeders.copy();
    this.blowFeeds = blowFeeds == null ? new Array<SimulatedBlowFeed>() : blowFeeds.copy();
    var workSteps = [for (step in mission.steps) if (step.kind == "screw" || step.kind == "findWork") step];
    var needsScrewArm = false;
    for (step in workSteps) {
      if (step.kind == "screw") needsScrewArm = true;
      else {
        var at = step.at;
        if (at != null) for (tool in ownTools) if (tool.kind == "screwdriver" &&
            tool.contact.occurrence == at.occurrence && tool.contact.connector == at.connector) {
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
      screwArm = ScrewdriverArmKinematics.create(robot.model,robot.rootLink,tcp.id,capacity.feedJoint,capacity.spindleJoint);
    }
    assemblyParts = new SimulationAssemblyParts(simulation, this.cellRobots, objects, project, sheetStocks);
    var physical = project.projectPhysical;
    metres = physical == null ? 1.0 : physical.metresPerUnit;
    var definition = project.projectAssemblyDefinition;
    assembly = definition == null ? null : AssemblyDefinitionFlattener.flatten(definition);
    placement = definition == null ? null : new AssemblyState(definition, project.projectAssemblyState);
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
      poses.push(new Transform3(new Vec3(initial.position[0], initial.position[1], initial.position[2]),
        new Quat(initial.rotation[0], initial.rotation[1], initial.rotation[2], initial.rotation[3])).toPose2());
      var margin = robotkit.navigation.FloorMap.navigationMargin(footprint.radius, 0.3, RESOLUTION);
      var map = new Costmap2(floorPlan(obstacles, poses, margin), footprint.radius, true, 0.3, 1.5, MEMORY_SECONDS);
      costmap = map;
      var lidars = [for (sensor in project.robotSensors) if (sensor.kind == "lidar") sensor];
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
        scanning = new FrameAwarePerception(LidarObstaclePerception.fromSensor(sensor, SCAN_RADIUS), localization, null,
          LidarMapFilter.fromSensor(map.grid, sensor, MAP_TOLERANCE), LidarFreeSpace.fromSensor(sensor));
        guard = new MotionGuard(navigation, footprint, GUARD_REACTION, base.motionLimits.maxLinearAcceleration, GUARD_MARGIN,
          GUARD_SLOWDOWN, map);
      }
      navigator = new Navigator(navigation, new AStarPlanner(map), map, 0.5, guard);
      wheels = new WheelOdometryLocalization(base, FRAME, robot.rootLink);
    }
    var handles = [for (step in mission.steps) if (step.kind == "pick" || step.kind == "place") step].length > 0;
    var welds = [for (step in mission.steps) if (step.kind == "weld" || step.kind == "stow") step].length > 0;
    var registrations = [for (step in mission.steps) if (step.kind == "findWork") step].length > 0;
    if (handles && (welds || registrations)) throw "A mission picks and places, or it probes or welds: the robot works with one tool on its arm";
    var suctions = [for (tool in ownTools) if (tool.kind == "suction") tool];
    var grippers = [for (tool in ownTools) if (tool.kind == "gripper") tool];
    var torches = [for (tool in ownTools) if (tool.kind == "torch") tool];
    if (handles) {
      if (suctions.length > 0 && grippers.length > 0)
        throw "A handling mission cannot mix suction and physical gripper tools";
      var definitions = suctions.concat(grippers);
      if (definitions.length == 0) throw "A handling mission needs a suction tool or physical gripper";
      for (tool in definitions) {
        if (tool.channel == null || tool.channel.length == 0 || handlingTools.exists(tool.channel))
          throw 'Handling tool channel "${tool.channel}" is missing or duplicated';
        if (tool.sensor == null || tool.sensor.length == 0)
          throw 'Handling tool "${tool.channel}" has no grasp sensor';
        var selectedTool = tool;
        var isGripper = selectedTool.kind == "gripper";
        if (isGripper && selectedTool.gripper == null)
          throw 'Physical gripper "${selectedTool.channel}" has no jaw limits';
        var arm = toolArm(selectedTool);
        var carrier = robot.part("project:" + selectedTool.contact.occurrence);
        var tip = robot.toolFrames.get(selectedTool.contact.occurrence);
        if (tip == null) throw 'The robot has no frame for handling tool "${selectedTool.channel}"';
        toolKinematics.set(selectedTool.channel, {link: carrier.linkIndex, tip: {
          x: tip.position[0], y: tip.position[1], z: tip.position[2], qx: tip.rotation[0],
          qy: tip.rotation[1], qz: tip.rotation[2], qw: tip.rotation[3]}});
        var selectedArm = arm;
        var makeRunner:Void->HandlingPlanRunner = () -> {
          var state = robot.runtime.snapshot();
          return HandlingPlanRunner.create(robot.robot, selectedArm, () -> robot.runtime.pollEvents(),
            selectedTool.channel,
            PlanningLimits.ofGroup(selectedArm, new SteadyLoads(), ARM_ACCELERATION, null,
              state.modelRevision, state.calibrationRevision),
            HandlingPlanRunner.DEFAULT_APPROACH_HEIGHT, 0.3, 0.08, 0.4, isGripper ? 0.0 : suctionPickupDepth(selectedTool), isGripper,
            isGripper || orientedHandlingTool(selectedTool.channel) ? HandlingPlanRunner.gripperTolerance() : null);
        };
        handlingTools.set(selectedTool.channel, selectedTool);
        if (isGripper) gripperTools.set(selectedTool.channel, selectedTool);
        newHandlingByChannel.set(selectedTool.channel, makeRunner);
        handlingRunners.set(selectedTool.channel, makeRunner());
      }
    }
    var registrationFactory:Null<SceneContactWork->processkit.ContactRegistrationRunner> = null;
    if (!welds) {
      welding = null;
      newWelding = null;
      weldSensor = null;
    } else {
      if (torches.length != 1) throw 'A mission that welds needs one torch, the robot has ${torches.length}';
      var tool = torches[0];
      var torch = tool.torch;
      if (torch == null || tool.sensor == null) throw "The robot's torch needs its welder and weld sensor";
      var sensorId:String = tool.sensor;
      weldSensor = sensorId;
      var arm = toolArm(tool);
      var carrier = robot.part("project:" + tool.contact.occurrence);
      var tip = robot.toolFrames.get(tool.contact.occurrence);
      if (tip == null) throw 'The robot has no frame for torch "${tool.channel}"';
      toolKinematics.set(tool.channel, {link: carrier.linkIndex, tip: {
        x: tip.position[0], y: tip.position[1], z: tip.position[2], qx: tip.rotation[0],
        qy: tip.rotation[1], qz: tip.rotation[2], qw: tip.rotation[3]}});
      var weldKinematics = toolKinematics.get(tool.channel);
      if (weldKinematics == null) throw 'The robot has no kinematics for torch "${tool.channel}"';
      var channels = {arc: tool.channel, wireSpeed: torch.wireSpeedChannel, voltage: torch.voltageChannel};
      // Welds are planned clear of everything the simulation collides with except the weld metal, which is the bead.
      var metal = [for (step in mission.steps) if (step.kind == "weld") cast(step.weld, SceneArtifactWeld).metal];
      newWelding = () -> {
        var state = robot.runtime.snapshot();
        var planned = weldClearance(arm, tool.contact.occurrence, metal);
        clearance = planned;
        return WeldingPlanRunner.create(robot.robot, arm, () -> robot.runtime.pollEvents(), channels,
          PlanningLimits.ofGroup(arm, new SteadyLoads(), weldAcceleration, null, state.modelRevision, state.calibrationRevision), 3, planned);
      };
      welding = newWelding();
      registrationFactory = (job) -> {
        var observed = localization.state();
        if (observed == null) throw "Contact registration requires an initialized map pose estimate";
        var nominal = job.nominal;
        var rootWork = Transform3.fromPose2(observed.pose).inverse().compose(new Transform3(
          new Vec3(nominal.x, nominal.y, nominal.z), new Quat(nominal.qx, nominal.qy, nominal.qz, nominal.qw)));
        var scene = weldCollisionScene(arm, tool.contact.occurrence, metal);
        var tip = weldKinematics.tip;
        var wire = processkit.ProbeWire.describe(scene, arm, robot.model.links[weldKinematics.link].id,
          new Transform3(new Vec3(tip.x, tip.y, tip.z), new Quat(tip.qx, tip.qy, tip.qz, tip.qw)),
          torch.wireDiameterMm * 0.001, torch.stickoutMm * 0.001,
          scene.memberObjects(tool.members), scene.memberObjects(weldingMembers()));
        var planned = scene.clearance(() -> new NativeCollisionWorld());
        clearance = planned;
        var planning = WeldingPlanRunner.planning(arm, weldAcceleration, planned);
        var indices = arm.jointIndices();
        var motion = new ManipulatorMotion(robot.robot, planning.compiler, (_) -> null, () -> robot.runtime.pollEvents(), indices);
        var probes = new processkit.ProbeMotionPlanner(arm, planning.compiler, planned, wire);
        var selection = new machinekit.welding.WeldContactSelection(job, probes, () -> {
          var snapshot = robot.robot.snapshot();
          return [for (index in indices) snapshot.positions.get(index)];
        }, tool.contact.occurrence);
        var probe = new processkit.ContactProbeRunner(motion, probes, channels, sensorId,
          () -> new motionkit.robot.ServoSession(robot.robot, arm), null, processkit.tool.WeldSensor.KIND, robot.rootLink);
        return new processkit.ContactRegistrationRunner(probe, selection.sequence(rootWork));
      };
    }
    if (registrations && registrationFactory == null) {
      var steps = [for (step in mission.steps) if (step.kind == "findWork") step];
      var first:SceneArtifactMissionStep = steps[0], at = first.at;
      if (at == null) throw "Contact registration needs its selected tool connector";
      for (step in steps) if (step.at == null || step.at.occurrence != at.occurrence || step.at.connector != at.connector)
        throw "One contact-registration mission must use one consistently mounted probe tool";
      var selected = [for (tool in ownTools) if ((tool.kind == "torch" || tool.kind == "screwdriver") &&
        tool.contact.occurrence == at.occurrence && tool.contact.connector == at.connector) tool];
      if (selected.length != 1) throw "Contact registration needs one declared torch or screwdriver at its selected connector";
      var tool:SceneArtifactRobotTool = selected[0];
      var sensorId:String = "", sensorKind:String = "";
      var channels:Null<processkit.WelderProcessDevice.WelderChannels> = null;
      var safeOutputs:Array<MotionOp> = [];
      if (tool.kind == "torch") {
        if (tool.sensor == null || tool.torch == null) throw "Contact registration lost its torch sensor or capability";
        sensorId = tool.sensor; sensorKind = processkit.tool.WeldSensor.KIND;
        channels = {arc: tool.channel, wireSpeed: tool.torch.wireSpeedChannel, voltage: tool.torch.voltageChannel};
      } else {
        var capability = tool.screwdriver;
        if (capability == null) throw "Contact registration lost its screwdriver capability";
        var contacts = [for (sensor in project.robotSensors) if (sensor.kind == "tool_contact" &&
          sensor.mount.occurrence == at.occurrence && sensor.mount.connector == at.connector) sensor];
        if (contacts.length != 1) throw "Contact registration needs one fresh digital contact sensor at the screwdriver TCP";
        sensorId = contacts[0].id; sensorKind = "tool_contact";
        safeOutputs = [MotionOp.SetOutput(tool.channel, EventValue.Digital(false)),
          MotionOp.SetOutput(capability.directionChannel, EventValue.Digital(false)),
          MotionOp.SetOutput(capability.programChannel, EventValue.Analog(0.0)),
          MotionOp.SetOutput(capability.vacuumChannel, EventValue.Digital(false))];
      }
      if (sensorId.length == 0 || sensorKind.length == 0)
        throw "Contact registration did not select a typed probe sensor";
      var arm = toolArm(tool), carrier = robot.part("project:" + tool.contact.occurrence), tip = robot.toolFrames.get(tool.contact.occurrence);
      if (tip == null) throw "Contact registration lost its selected probe TCP";
      var probeTip:Frame = cast tip;
      var toolKinematicsEntry = toolKinematics.get(tool.channel);
      if (toolKinematicsEntry == null) toolKinematics.set(tool.channel, {link: carrier.linkIndex, tip: {
        x: tip.position[0], y: tip.position[1], z: tip.position[2], qx: tip.rotation[0],
        qy: tip.rotation[1], qz: tip.rotation[2], qw: tip.rotation[3]}});
      var selectedKinematics = toolKinematics.get(tool.channel);
      if (selectedKinematics == null) throw "Contact registration lost the selected tool's link and TCP";
      if (tool.kind == "screwdriver") {
        var capability = tool.screwdriver;
        if (capability == null) throw "Contact registration lost its screwdriver capability";
        var drivers = [for (driver in screwdrivers) if (driver.runtime == robot.runtime &&
          driver.sensorId == tool.sensor && driver.channels.start == tool.channel) driver];
        if (drivers.length != 1) throw "Contact registration needs one mounted screwdriver observer";
        arm = ScrewdriverArmKinematics.atSpindle(robot.model, robot.rootLink, tip.id,
          capability.feedJoint, capability.spindleJoint, drivers[0].spindlePosition());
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
        var rootWork = Transform3.fromPose2(observed.pose).inverse().compose(new Transform3(
          new Vec3(nominal.x, nominal.y, nominal.z), new Quat(nominal.qx, nominal.qy, nominal.qz, nominal.qw)));
        var planningArm = selectedArm;
        if (selectedTool.kind == "screwdriver") {
          var capability = selectedScrewdriver;
          if (capability == null) throw "Contact registration lost its screwdriver capability";
          var drivers = [for (driver in screwdrivers) if (driver.runtime == robot.runtime &&
            driver.sensorId == selectedTool.sensor && driver.channels.start == selectedTool.channel) driver];
          if (drivers.length != 1) throw "Contact registration lost its mounted screwdriver observer";
          planningArm = ScrewdriverArmKinematics.atSpindle(robot.model, robot.rootLink, probeTip.id,
            capability.feedJoint, capability.spindleJoint, drivers[0].spindlePosition());
          screwArm = planningArm;
        }
        // Capture the post-probe-axis arm separately: haxeon has retained the
        // initial value when a reassigned local is captured by a closure.
        var probeArm:Manipulator = planningArm;
        var scene = weldCollisionScene(probeArm, selectedTool.contact.occurrence, []);
        var wire:Null<processkit.ProbeWire> = null;
        if (selectedTool.kind == "torch") {
          var capability = selectedTool.torch;
          if (capability == null) throw "Contact registration lost its torch probe dimensions";
          var kinematics = selectedKinematics;
          if (kinematics == null) throw "Contact registration lost the torch TCP collision link";
          var tcp = kinematics.tip;
          wire = processkit.ProbeWire.describe(scene, probeArm, robot.model.links[kinematics.link].id,
            new Transform3(new Vec3(tcp.x, tcp.y, tcp.z), new Quat(tcp.qx, tcp.qy, tcp.qz, tcp.qw)),
            capability.wireDiameterMm * 0.001, capability.stickoutMm * 0.001,
            scene.memberObjects(selectedTool.members), scene.memberObjects(weldingMembers()));
        }
        var planned = scene.clearance(() -> new NativeCollisionWorld());
        clearance = planned;
        var planning = WeldingPlanRunner.planning(probeArm, weldAcceleration, planned);
        var indices = probeArm.jointIndices();
        var motion = new ManipulatorMotion(robot.robot, planning.compiler, (_) -> null,
          () -> robot.runtime.pollEvents(), indices);
        var probes = new processkit.ProbeMotionPlanner(probeArm, planning.compiler, planned, wire);
        var selection = new machinekit.welding.WeldContactSelection(job, probes, () -> {
          var snapshot = robot.robot.snapshot();
          return [for (index in indices) snapshot.positions.get(index)];
        }, selectedTool.contact.occurrence, selectedContactMember);
        var probe = new processkit.ContactProbeRunner(motion, probes, selectedChannels, selectedSensor,
          () -> new motionkit.robot.ServoSession(robot.robot, probeArm), null, selectedKind, robot.rootLink, selectedSafe);
        return new processkit.ContactRegistrationRunner(probe, selection.sequence(rootWork));
      };
    }
    newRegistration = registrationFactory;
    configureHoming();
    initializePressMission();
  }

  /** Seed the robot-owned request image before the first wire sample; safety comes from the actual runtime. */
  function initializePressMission():Void {
    var motion = project.machineMotion, configured = motion == null ? null : motion.pressBrake;
    if (configured == null || configured.bending == null) return;
    var programStep = 0, active = false;
    for (step in mission.steps) if (step.kind == "bend") {
      var job = step.bend;
      if (job == null) throw "Bending mission has no typed startup request image";
      programStep = job.programStep; active = true;
      break;
    }
    for (step in mission.steps) if (step.kind == "regrip") active = true;
    if (!active) return;
    var write = cellValueOutput;
    if (write == null) throw "Bending mission has no typed startup request writer";
    var snapshot = robot.robot.snapshot();
    var safe = snapshot.faultCode == 0 && snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_READY;
    var device = new PressBrakeDevice(missionInput, write);
    device.request(new processkit.pressbrake.PressBrakeRobotRequest(false, false, false, programStep, false, false, false, safe));
  }

  /**
   * The clearance a weld is planned with: the collision hulls the simulation uses, each on its link, the torch's marked as
   * the tool, and the arm's current pose. Welding keeps 3 mm between installed mechanism bodies,
   * 5 mm to unrelated cell obstacles and 0.5 mm between tool and named work at the seam.
   * The arm's installed gearheads have 4.5 mm designed clearance to the next tube. `ignored` are occurrences that
   * are no obstacle (the weld metal).
   */
  function weldClearance(arm:Manipulator, torch:String, ignored:Array<String>):CollisionClearance
    return weldCollisionScene(arm, torch, ignored).clearance(() -> new NativeCollisionWorld());

  function weldingMembers():Array<String> {
    var members:Array<String> = [];
    for (step in mission.steps) if (step.weld != null)
      for (segment in step.weld.path) for (face in segment.faces)
        if (members.indexOf(face.member) < 0) members.push(face.member);
    for (step in mission.steps) if (step.contactWork != null)
      for (face in step.contactWork.faces) if (members.indexOf(face.member) < 0) members.push(face.member);
    return members;
  }

  function weldCollisionScene(arm:Manipulator, torch:String, ignored:Array<String>):CollisionSceneBuilder {
    var scene = cellCollisionSnapshot(ignored).describe(arm, observedJoints(arm), CollisionClearance.MARGIN);
    processkit.WeldCollisionPolicy.apply(scene, scene.memberObjects(weldingMembers()), processkit.WeldPathPlanner.AIR_MARGIN, CollisionClearance.CONTACT_MARGIN);
    return scene;
  }

  /** Read live poses and carrier facts; CadBridge owns the collision geometry collection. */
  function cellCollisionSnapshot(ignored:Array<String>, ?forcedCarriers:Map<String, String>):CellCollisionSnapshot {
    function linkPose(index:Int, link:Int):Transform3 {
      var pose = simulation.linkPose(index, link);
      return Transform3.fromArrays(pose.position, pose.rotation);
    }
    var captured = new CellCollisionSnapshot(robot.robot.id(), linkPose(robotIndex, 0), ignored);
    var toolMembers:Array<String> = [];
    for (tool in ownTools) for (member in tool.members) if (toolMembers.indexOf(member) < 0) toolMembers.push(member);
    captured.mechanism(robot.robot.id(), robot.model, robot.shapes,
      [for (index in 0...robot.model.links.length) linkPose(robotIndex, index)], toolMembers,
      robotkit.kinematics.RobotKinematics.observedState(robot.model, robot.robot.snapshot().positions.toArray()));
    var heldCarriers = new Map<String, String>();
    for (channel in carryingTools.keys()) if (carryingTools.get(channel) == true) {
      var held = heldParts.get(channel), tool = toolKinematics.get(channel);
      if (held != null && tool != null) heldCarriers.set(held.occurrence, robot.model.links[tool.link].id);
    }
    function carrier(entry:GripObject):Null<String> {
      var name = StringTools.startsWith(entry.id, "project:") ? entry.id.substr(8) : entry.id;
      var forced = forcedCarriers == null ? null : forcedCarriers.get(name);
      if (forced != null) return forced;
      var confirmed = heldCarriers.get(name);
      if (confirmed != null) return confirmed;
      var body = simulation.objectCarrier(entry.object);
      for (index in 0...robot.model.links.length)
        if (simulation.linkBody(robotIndex, index) == body) return robot.model.links[index].id;
      return null;
    }
    for (other in cellRobots) if (other != robot && other.parts.length > 0) {
      var index = other.parts[0].robotIndex;
      captured.mechanism(other.robot.id(), other.model, other.shapes,
        [for (link in 0...other.model.links.length) linkPose(index, link)]);
    }
    for (entry in objects) if (StringTools.startsWith(entry.id, "project:")) {
      if (captured.includes(entry.id.substr(8))) continue;
      var part = assemblyParts.get(entry.id);
      if (part == null || part.pieces.length == 0) continue;
      var pose = part.pose();
      captured.object(entry.id.substr(8), part.pieces, Transform3.fromArrays(pose.position, pose.rotation), carrier(entry),
        entry.object.motion == nativekit.sim.MotionType.Static ? CollisionOwner.Fixture : CollisionOwner.Loose);
    }
    for (entry in objects) {
      var name = StringTools.startsWith(entry.id, "project:") ? entry.id.substr(8) : entry.id;
      if (captured.includes(name) || ignored.indexOf(name) >= 0) continue;
      var vertices = entry.object.shape.convexVertices();
      if (vertices.length == 0) {
        var half = entry.object.shape.boundingHalfExtents();
        if (half == null) throw 'Joint clearance needs finite geometry for "${entry.id}"';
        vertices = collisionkit.CollisionBounds.of(collisionkit.CollisionGeometry.Box(half.x, half.y, half.z), collisionkit.CollisionPose.identity()).corners();
      }
      var pose = simulation.objectPose(entry.object);
      captured.object(name, [vertices], new Transform3(new Vec3(pose.x, pose.y, pose.z),
        new Quat(pose.qx, pose.qy, pose.qz, pose.qw)), carrier(entry),
        entry.object.motion == nativekit.sim.MotionType.Static ? CollisionOwner.Fixture : CollisionOwner.Loose);
    }
    for (hull in depositedWeldHulls()) captured.fixture(hull.name, hull.vertices, Transform3.identity());
    return captured;
  }


  function observedJoints(arm:Manipulator):Array<Float> {
    var positions = robot.robot.snapshot().positions;
    var indices = arm.jointIndices();
    clearanceJoints = indices;
    return [for (index in indices) positions.get(index)];
  }

  /**
   * The first pair of bodies closer than a weld is planned to keep them with the arm where it is now, or null (also when
   * the mission does not weld). With `contact` the torch is where it works, and may come as close as the contact margin.
   */
  public function clearanceViolation(contact:Bool):Null<ClearanceViolation> {
    var checked = clearance;
    if (checked == null) return null;
    var positions = robot.robot.snapshot().positions;
    return checked.violation([for (index in clearanceJoints) positions.get(index)], contact);
  }

  /** The arm that works the tool: its tool frame is the tool's contact connector, on the link that carries it. */
  function toolArm(tool:SceneArtifactRobotTool):Manipulator {
    // The arm's tool frame: the tool's contact connector on the link that carries it, made with the robot.
    var tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (tcp == null) throw 'The robot has no frame for tool "${tool.contact.occurrence}"';
    var model = robot.model;
    return new Manipulator(model, model.links[0].id, tcp.id);
  }

  /** The boxes that stand in the robot's way: above the floor and below its height; the floor itself and overhead boxes are not. */
  public static function standing(boxes:Array<FloorObstacle>):Array<FloorObstacle>
    return robotkit.navigation.FloorMap.standing(boxes, CLEARANCE);

  /**
   * An occupancy grid covering the obstacles and `poses` with a margin: a cell is occupied when its
   * square overlaps a box that stands within the robot's height.
   */
  public static function floorPlan(obstacles:Array<FloorObstacle>, poses:Array<Pose2>, margin:Float = MARGIN):OccupancyGrid2
    return robotkit.navigation.FloorMap.rasterize(obstacles, poses, RESOLUTION, margin, CLEARANCE, FRAME);

  function configureHoming():Void {
    var axes:Array<MotionAxisBlueprint> = [], axisJoints = new Map<String, Int>();
    var names = robot.robot.description().joints;
    for (joint in 0...robot.blueprint.jointCount) {
      var required = false;
      for (contact in robot.blueprint.switches)
        if (contact.role == "home" && contact.joint == names[joint]) required = true;
      if (!required) continue;
      var physical = robot.blueprint.joints[joint];
      if (physical.maxRate == null || physical.maxAcceleration == null)
        throw "Mission home axis requires physical drive limits";
      axes.push(new MotionAxisBlueprint(names[joint], [names[joint]],
        physical.lowerLimit, physical.upperLimit, physical.maxRate, physical.maxAcceleration,
        Math.max(physical.lowerLimit, Math.min(physical.upperLimit, 0.0)), [1.0], [0.0]));
      axisJoints.set(names[joint], joint);
    }
    homingStarted = false; homingSeconds = 0.0;
    if (axes.length == 0) { homing = null; homingComplete = true; return; }
    var encoders = new EncoderMonitor(robot.model, robot.runtime.snapshot().q.toArray());
    var slip = new StepperSlip(robot.robot.description().couplings, axisJoints,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    homingEncoders = encoders; homingSlip = slip;
    var view = new MotionSystem(robot.robot, new MotionSystemBlueprint(robot.model, robot.blueprint, axes, timestep));
    view.configureRuntimeHoming(robot.runtime, () -> {
      slip.rebaseAfterHoming();
      encoders.reset(robot.runtime.snapshot().q.toArray());
    }, simulation.homingSides(robotIndex));
    homing = view; homingComplete = false;
  }

  /** User-facing progress, including the startup sequence before the first mission step. */
  public function statusLabel(detailed:Bool = false):String {
    if (failure != null) return detailed ? "Mission failed: " + failure : "Mission failed";
    if (finished) return "Mission complete";
    var homeView = homing;
    if (!homingComplete && homeView != null) {
      if (!homingStarted) return "Waiting for home switches";
      var axis = homeView.homingAxis();
      var label = "Homing" + (axis == null ? "" : " " + axis.split("/").pop().toUpperCase());
      if (!detailed) return label;
      var phase = switch homeView.homingStatus() {
        case "Seek": "finding switch";
        case "Backoff": "backing off switch";
        case "Approach": "locating switch edge";
        case "Return": "returning to home";
        default: "waiting for drive confirmation";
      };
      return label + " · " + phase;
    }
    return "Step " + (stepIndex + 1) + " / " + mission.steps.length + " · " + mission.steps[stepIndex].kind;
  }

  /** Structured presentation state; startup is separate from the first authored step. */
  public function progress():MissionProgress {
    var phase = failure != null ? "failed" : finished ? "complete" :
      !homingComplete && homing != null ? "startup" : "executing";
    return {phase:phase, stepIndex:stepIndex, completedInLoop:finished ? mission.steps.length : stepIndex,
      loop:mission.loop == true ? Std.int(completed / mission.steps.length) + 1 : 1, failure:failure};
  }

  public function feed():Void {
    if (recoveryPending) {
      advanceRecovery();
      return;
    }
    if (failure != null || finished) return;
    var runtimeState = robot.runtime.snapshot();
    if (runtimeState.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT ||
        runtimeState.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP ||
        runtimeState.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT) {
      failMission("Robot safety stop or runtime fault", MissionAlarmCode.EmergencyStop);
      return;
    }
    var readCellInput = cellInput;
    if (readCellInput != null) switch readCellInput(RobotInterfaceChannels.ALARM) {
      case Digital(true):
        var alarm = readInterfaceAlarm(readCellInput);
        var partPresent = switch readCellInput(RobotInterfaceChannels.PART_PRESENT) {
          case Digital(value): value;
          case _: false;
        };
        var alarmName = alarm.valid ? Std.string(alarm.code) : "with an invalid code";
        var missionAlarm = alarm.valid ? MissionAlarmClassifier.fromInterfaceAlarm(alarm.code, partPresent)
          : MissionAlarmCode.CncAlarm;
        failMission('CNC controller alarm $alarmName', missionAlarm);
        return;
      case _:
    }
    var homeView = homing;
    if (!homingComplete && homeView != null) {
      try {
        if (!homingStarted) {
          var available = new Map<String, Bool>();
          for (frame in robot.robot.snapshot().sensors.toArray()) available.set(frame.sensorId, true);
          for (contact in robot.blueprint.switches)
            if (contact.role == "home" && !available.exists(contact.id)) return;
          homeView.home(); homingStarted = true;
          return;
        }
        homingSeconds += timestep;
        homeView.update(timestep);
        if (homeView.homingStatus() != "Complete") return;
        homingComplete = true;
        for (channel in newHandlingByChannel.keys()) {
          var make = newHandlingByChannel.get(channel);
          if (make != null) handlingRunners.set(channel, make());
        }
        var makeWelding = newWelding;
        if (makeWelding != null) welding = makeWelding();
      } catch (error:Dynamic) {
        failMission('Mission homing: $error', MissionAlarmCode.MotionFailure);
        return;
      }
    }
    var snapshot = robot.robot.snapshot();
    var activeStep = mission.steps[stepIndex];
    var releasing = activeStep.kind == "place" ? handlingToolChannel(activeStep) : null;
    var regrip = lastRegrip;
    if (activeStep.kind == "regrip" && regrip != null && regrip.placingStock()) {
      var channel = handlingToolChannel(activeStep);
      switch robot.runtime.channelValue(channel) {
        case Digital(false): releasing = channel;
        case _:
      }
    }
    if (activeStep.kind == "bend" && lastBend != null && lastBend.runner.regripping()) {
      var channel = handlingToolChannel(activeStep);
      switch robot.runtime.channelValue(channel) { case Digital(false): releasing = channel; case _: }
    }
    for (channel in carryingTools.keys()) if (carryingTools.get(channel) == true && channel != releasing) {
      var tool = handlingTools.get(channel);
      if (tool == null || !toolSensorActive(snapshot, tool)) {
        var held = heldParts.get(channel);
        failMission('Grasp sensor for "$channel" opened while carrying ${held == null ? "a part" : held.occurrence}',
          MissionAlarmCode.PartDropped);
        return;
      }
    }
    localization.update(snapshot);
    trackWheels(snapshot);
    if (energyStage != NoEnergyTransfer) {
      advanceEnergyTransfer(snapshot);
      return;
    }
    if (runner.status() != Running && beginEnergyTransfer(snapshot)) return;
    switch runner.status() {
      case Running:
        case _:
        var activeStep = mission.steps[stepIndex];
        var skill:Skill;
        try {
          skill = skillFor(activeStep);
        } catch (error:Dynamic) {
          var message = Std.string(error);
          failMission('step $stepIndex (${activeStep.kind}) could not be planned: $message',
            alarmForFailure(activeStep, message));
          return;
        }
        if (runner.start(skill) != Running) {
          settle();
          return;
        }
    }
    runner.update(snapshot, timestep);
    settle();
  }

  /** Read the four discrete CNC alarm-code outputs as one validated PLC alarm value. */
  function readInterfaceAlarm(read:String->Null<EventValue>):InterfaceAlarmRead {
    var code = 0;
    var bits = RobotInterfaceChannels.alarmCodeBits();
    for (index in 0...bits.length) switch read(bits[index]) {
      case Digital(on): if (on) code |= 1 << index;
      case _: return {valid: false, code: RobotInterfaceAlarm.None};
    }
    if (code < RobotInterfaceAlarm.ConflictingRequests || code > RobotInterfaceAlarm.ToolChangeRequired)
      return {valid: false, code: RobotInterfaceAlarm.None};
    var alarm:RobotInterfaceAlarm = code;
    return {valid: true, code: alarm};
  }

  /** Reserve one complete weld and the two navigation legs needed to dock, charge and resume. */
  function beginEnergyTransfer(snapshot:RobotSnapshot):Bool {
    var energy = energyPower;
    var mobile = project.mobileBase;
    if (energy == null || mobile == null || mobile.energy == null || mission.steps[stepIndex].kind != "weld")
      return false;
    if (energyReadyStep == stepIndex) return false;
    var energyProfile:SceneArtifactMobileEnergy = cast mobile.energy;
    var state = localization.state();
    if (state == null || navigator == null) {
      failure = "Energy reserve needs a localized mobile base and dock route planner";
      return true;
    }
    var dock = energyProfile.dockPose;
    var dockPose = new Pose2(dock.x, dock.y, dock.yaw);
    var resumePose = energyResumePose(state.pose);
    var outbound:Null<robotkit.navigation.Path> = null, inbound:Null<robotkit.navigation.Path> = null;
    try {
      outbound = navigator.planner.plan(state.pose, dockPose);
    } catch (error:Dynamic) {
      failure = 'Energy reserve route planning to dock (${poseText(dockPose)}) failed: ${Std.string(error)}';
      return true;
    }
    try {
      inbound = navigator.planner.plan(dockPose, resumePose);
    } catch (error:Dynamic) {
      failure = 'Energy reserve return route to station (${poseText(resumePose)}) failed: ${Std.string(error)}';
      return true;
    }
    if (outbound == null || inbound == null) {
      failure = "Energy reserve cannot plan a route between the seam station and charging dock";
      return true;
    }
    var outboundWh = routeEnergyWh(outbound.length, state.pose.yaw, dockPose.yaw, mobile);
    var inboundWh = routeEnergyWh(inbound.length, dockPose.yaw, resumePose.yaw, mobile);
    var weldWh:Float;
    try weldWh = weldEnergyWh(cast mission.steps[stepIndex].weld, energyProfile)
    catch (error:Dynamic) {
      failure = 'Energy reserve could not estimate seam $stepIndex: ${Std.string(error)}';
      return true;
    }
    var reserveWh = Math.max(5.0, energyProfile.capacityWh * 0.03);
    var voltageSupportWh = minimumVoltageSupportWh(cast mission.steps[stepIndex].weld, energyProfile);
    energyTargetWattHours = inboundWh + weldWh + outboundWh + reserveWh + voltageSupportWh;
    var beforeDockWh = outboundWh + energyTargetWattHours;
    var remaining = energy.batteryState();
    if (remaining == null) {
      failure = "Energy reserve has no battery observation";
      return true;
    }
    var remainingWh = remaining.remainingEnergyWattHours == null ? 0.0 :
      (cast remaining.remainingEnergyWattHours:Float);
    if (energyTargetWattHours > energyProfile.capacityWh) {
      failure = 'Seam ${stepIndex} requires ${roundWh(energyTargetWattHours)} Wh after docking, beyond pack capacity';
      return true;
    }
    if (remainingWh >= beforeDockWh) return false;
    if (remainingWh <= outboundWh + reserveWh) {
      failure = 'Pack has ${roundWh(remainingWh)} Wh and cannot reserve ${roundWh(outboundWh + reserveWh)} Wh to reach the dock';
      return true;
    }

    energyReturnPose = new Pose2(resumePose.x, resumePose.y, resumePose.yaw);
    energyDockTrips++;
    energyPower.requestCharging(false);
    energyStage = StowingForDock;
    energyRunner = new SkillRunner();
    energyRunner.start(stow());
    return true;
  }

  /** Advance the internal dock/charge/return transfer without consuming the mission's weld step. */
  function advanceEnergyTransfer(snapshot:RobotSnapshot):Bool {
    if (energyStage == NoEnergyTransfer) return false;
    var power = energyPower;
    if (power == null) {
      failure = "Energy transfer lost its battery model";
      energyStage = NoEnergyTransfer;
      return true;
    }
    if (energyStage == StowingForDock) {
      var stowing = energyRunner;
      if (stowing == null) {
        failure = "Energy transfer lost the clearance-checked torch stow";
        energyStage = NoEnergyTransfer;
        return true;
      }
      if (stowing.status() == Running) stowing.update(snapshot, timestep);
      switch stowing.status() {
        case Running: return true;
        case Succeeded:
          energyRunner = null;
          var mobile = project.mobileBase;
          var energy:SceneArtifactMobileEnergy = mobile == null || mobile.energy == null ? null : cast mobile.energy;
          if (energy == null) {
            failure = "Energy transfer lost the CAD charging dock profile after stow";
            energyStage = NoEnergyTransfer;
            return true;
          }
          var dock = energy.dockPose;
          energyStage = ToChargingDock;
          startEnergyNavigation(new Pose2(dock.x, dock.y, dock.yaw));
        case Failed(message):
          failure = 'Energy reserve could not clearance-check the torch stow: $message';
          energyRunner = null;
          energyStage = NoEnergyTransfer;
        case Cancelled:
          failure = "Energy reserve torch stow was cancelled";
          energyRunner = null;
          energyStage = NoEnergyTransfer;
        case Idle:
          failure = "Energy reserve torch stow returned to idle";
          energyRunner = null;
          energyStage = NoEnergyTransfer;
      }
      return true;
    }
    if (energyStage == SettlingAtDock || energyStage == SettlingAtStation) {
      if (snapshot.sourceTimestampNs <= energyHandoffAt) return true;
      if (snapshot.sourceTimestampNs - energyHandoffAt > Int64.fromFloat(5e9)) {
        failure = energyStage == SettlingAtDock
          ? "Mobile drive did not settle at the CAD charging dock"
          : "Mobile drive did not settle at the welding station after charging";
        energyStage = NoEnergyTransfer;
        return true;
      }
      if (!energyDriveStopped(snapshot)) return true;
      energyHandoffAt = Int64.ofInt(0);
      if (energyStage == SettlingAtDock) {
        if (!power.atDock()) {
          failure = "Mobile drive left the CAD charging dock while settling";
          energyStage = NoEnergyTransfer;
          return true;
        }
        var mobile = project.mobileBase;
        if (mobile == null || mobile.energy == null) {
          failure = "CAD charging dock lost its mobile energy profile";
          energyStage = NoEnergyTransfer;
          return true;
        }
        var state = power.batteryState();
        energyChargeStartWattHours = state == null || state.remainingEnergyWattHours == null
          ? 0.0 : cast state.remainingEnergyWattHours;
        energyStage = ChargingAtDock;
        power.requestCharging(true);
      } else finishPostDockReturn(snapshot);
      return true;
    }
    if (energyStage == ChargingAtDock) {
      if (!power.atDock()) {
        power.requestCharging(false);
        failure = "Charging stopped because the robot left its CAD dock pose";
        energyStage = NoEnergyTransfer;
        return true;
      }
      power.requestCharging(true);
      energyChargeSeconds += timestep;
      var state = power.batteryState();
      var remaining:Float = state == null || state.remainingEnergyWattHours == null
        ? 0.0 : cast state.remainingEnergyWattHours;
      if (remaining + 1e-6 >= energyTargetWattHours) {
        energyChargedWattHours += Math.max(0.0, remaining - energyChargeStartWattHours);
        power.requestCharging(false);
        energyStage = ReturningFromDock;
        var pose = energyReturnPose;
        if (pose == null) {
          failure = "Energy transfer lost the saved seam station pose";
          energyStage = NoEnergyTransfer;
          return true;
        }
        startEnergyNavigation(pose);
      }
      return true;
    }

    var active = energyRunner;
    if (active == null) {
      failure = "Energy transfer has no navigation runner";
      energyStage = NoEnergyTransfer;
      return true;
    }
    if (active.status() == Running) active.update(snapshot, timestep);
    if (active.status() == Running) return true;
    switch active.status() {
      case Running: return true;
      case Succeeded:
        if (energyStage == ToChargingDock) {
          if (!power.atDock()) {
            failure = "Navigation reported success outside the CAD charging dock tolerance";
            energyStage = NoEnergyTransfer;
            return true;
          }
          energyStage = SettlingAtDock;
          energyHandoffAt = snapshot.sourceTimestampNs;
        } else if (energyStage == ReturningFromDock) {
          power.requestCharging(false);
          energyStage = SettlingAtStation;
          energyHandoffAt = snapshot.sourceTimestampNs;
        }
      case Failed(message):
        power.requestCharging(false);
        failure = 'Energy dock navigation failed: $message';
        energyStage = NoEnergyTransfer;
      case Cancelled:
        power.requestCharging(false);
        failure = "Energy dock navigation was cancelled";
        energyStage = NoEnergyTransfer;
      case Idle:
        power.requestCharging(false);
        failure = "Energy dock navigation returned to idle";
        energyStage = NoEnergyTransfer;
    }
    return true;
  }

  function energyDriveStopped(snapshot:RobotSnapshot):Bool {
    var mobile = project.mobileBase;
    if (mobile == null) return false;
    var names = robot.robot.description().joints;
    var left = names.indexOf(mobile.leftWheel), right = names.indexOf(mobile.rightWheel);
    return left >= 0 && right >= 0 && Math.abs(snapshot.velocities.get(left)) <= 1e-5 &&
      Math.abs(snapshot.velocities.get(right)) <= 1e-5;
  }

  function finishPostDockReturn(snapshot:RobotSnapshot):Void {
    var job = energyContactWork(stepIndex);
    var odometry = wheels;
    var localized = localization.state();
    if (odometry == null || localized == null || localized.referenceFrame != FRAME ||
        localized.bodyFrame != robot.rootLink || localized.sequence != snapshot.sourceSequence) {
      failure = "Energy return needs a fresh map pose before resuming the saved work frame";
      energyStage = NoEnergyTransfer;
      return;
    }
    if (switch localized.quality { case robotkit.localization.LocalizationQuality.Invalid: true; case _: false; }) {
      failure = "Energy return localization is invalid";
      energyStage = NoEnergyTransfer;
      return;
    }
    if (job != null && !registeredWork.exists(job.frame)) {
      failure = "Energy return lost the map-anchored contact registration for the clamped workpiece";
      energyStage = NoEnergyTransfer;
      return;
    }
    if (job != null) {
      var covariance = localized.covariance;
      var planarTrace = covariance.xx + covariance.yy;
      var planarSpread = Math.sqrt(Math.max(0.0,
        (covariance.xx - covariance.yy) * (covariance.xx - covariance.yy) + 4.0 * covariance.xy * covariance.xy));
      var positionThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, 0.5 * (planarTrace + planarSpread)));
      var headingThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, covariance.yawYaw));
      var positionEnvelope = job.translation.length < 2 ? 0.0 : Math.min(job.translation[0], job.translation[1]);
      var headingEnvelope = job.rotation.length < 3 ? 0.0 : job.rotation[2];
      if (positionThreeSigma > positionEnvelope || headingThreeSigma > headingEnvelope) {
        failure = 'Energy return localization uncertainty exceeds the saved contact envelope: ' +
          '3σ position=${positionThreeSigma} m / ${positionEnvelope} m, ' +
          'heading=${headingThreeSigma} rad / ${headingEnvelope} rad';
        energyStage = NoEnergyTransfer;
        return;
      }
    }
    // The clamped workpiece stays fixed in the map while the robot charges. Dock
    // alignment is only an energy connection; fresh map localization re-anchors
    // wheel odometry, while the accepted contact frame remains map-anchored.
    odometry.rebase(localized, snapshot);
    energyReadyStep = stepIndex;
    finishEnergyTransfer();
  }

  function energyContactWork(weldStep:Int):Null<SceneContactWork> {
    if (weldStep < 0 || weldStep >= mission.steps.length || mission.steps[weldStep].kind != "weld") return null;
    var weld:SceneArtifactWeld = cast mission.steps[weldStep].weld;
    var index = weldStep - 1;
    while (index >= 0) {
      var step = mission.steps[index];
      if (step.kind == "findWork" && step.contactWork != null) {
        var job:SceneContactWork = cast step.contactWork;
        if (job.frame == weld.frame) return job;
      }
      index--;
    }
    return null;
  }

  function finishEnergyTransfer():Void {
    energyStage = NoEnergyTransfer;
    energyRunner = null;
    energyReturnPose = null;
    energyTargetWattHours = 0.0;
    energyHandoffAt = Int64.ofInt(0);
  }

  function startEnergyNavigation(pose:Pose2):Void {
    var activeNavigator = navigator;
    if (activeNavigator == null) throw "Energy docking requires a Navigator";
    var mobile = project.mobileBase;
    var energy:SceneArtifactMobileEnergy = mobile == null || mobile.energy == null ? null : cast mobile.energy;
    if (energy == null) throw "Energy docking requires the CAD dock alignment profile";
    var atDock = energyStage == ToChargingDock;
    var tolerances = atDock
      ? [energy.dockPositionToleranceMeters, energy.dockHeadingToleranceRadians]
      : contactNavigationTolerances(energyContactWork(stepIndex));
    energyRunner = new SkillRunner();
    energyRunner.start(new GoTo(activeNavigator,
      new NavigationGoal(pose, FRAME, tolerances[0], tolerances[1]), observe));
  }

  /**
   * A station approach precedes touch registration. Spend at most half of its
   * declared translation/heading envelope on base parking error so probing
   * retains clearance and reach margin for the actual part displacement.
   */
  function contactNavigationTolerances(contact:Null<SceneContactWork>):Array<Float> {
    var position = POSITION_TOLERANCE, heading = HEADING_TOLERANCE;
    if (contact != null) {
      if (contact.translation.length >= 2) {
        var planar = Math.min(contact.translation[0], contact.translation[1]);
        if (Math.isFinite(planar) && planar > 0.0)
          position = Math.min(position, planar * 0.5);
      }
      if (contact.rotation.length >= 3 && Math.isFinite(contact.rotation[2]) && contact.rotation[2] > 0.0)
        heading = Math.min(heading, contact.rotation[2] * 0.5);
    }
    return [position, heading];
  }

  /** Return to the authored station goal; measured arrival can sit in a blocked neighboring costmap cell. */
  function energyResumePose(fallback:Pose2):Pose2 {
    var index = stepIndex - 1;
    while (index >= 0) {
      var step = mission.steps[index];
      if (step.kind == "goTo") return floorPose(step);
      index--;
    }
    return new Pose2(fallback.x, fallback.y, fallback.yaw);
  }

  static function poseText(pose:Pose2):String return '(${pose.x},${pose.y},${pose.yaw})';

  /** Conservative energy for a full CAD seam, its passes, pauses and arm load envelope. */
  function weldEnergyWh(weld:SceneArtifactWeld, energy:materia.project.SceneArtifact.SceneArtifactMobileEnergy):Float {
    var tools = ownTools;
    var torches = [for (tool in tools) if (tool.kind == "torch") tool];
    if (torches.length != 1 || torches[0].torch == null) throw "Energy reservation needs the CAD torch process profile";
    var torch:SceneArtifactTorch = cast torches[0].torch;
    var arc = new WeldArcModel({maxCurrentA: torch.maxCurrentA, efficiency: torch.efficiency,
      wireDiameterMm: torch.wireDiameterMm, stickoutMm: torch.stickoutMm});
    var length = 0.0;
    for (segment in weld.path) {
      var a = segment.start.position, b = segment.stop.position;
      length += Math.sqrt(Math.pow(b[0] - a[0], 2) + Math.pow(b[1] - a[1], 2) + Math.pow(b[2] - a[2], 2));
    }
    var maxArmMechanicalWatts = maximumJointPower(false, project.mobileBase);
    var armBusWatts = maxArmMechanicalWatts / (energy.armDriveEfficiency * energy.armSupplyEfficiency);
    var computerWatts = energy.computerLoadWatts / energy.computerSupplyEfficiency;
    var wattHours = 0.0;
    for (pass in weld.passes) {
      var weaveFactor = pass.weave == null ? 1.0 : 1.0 + 2.0 * pass.weave.amplitude * pass.weave.cyclesPerMetre;
      var seconds = length * weaveFactor / pass.process.travelSpeed + pass.process.startDwell +
        pass.process.craterDwell + pass.process.burnback + WeldArcModel.IGNITION_DELAY;
      var current = arc.currentFor(pass.process.wireSpeed);
      var volts = WeldArcModel.arcVoltage(pass.process.voltage, WeldArcModel.NOMINAL_ARC_LENGTH);
      var mainsWatts = current * volts / torch.efficiency;
      var dcWatts = mainsWatts / energy.inverterEfficiency;
      wattHours += (dcWatts + armBusWatts + computerWatts) * seconds / 3600.0;
      wattHours += computerWatts * pass.interpassDwell / 3600.0;
    }
    return wattHours * 1.25;
  }

  /** Keep enough open-circuit voltage after the seam and return reserve to survive its peak load. */
  function minimumVoltageSupportWh(weld:SceneArtifactWeld,
      energy:SceneArtifactMobileEnergy):Float {
    var torch:SceneArtifactTorch = null;
    for (tool in ownTools) if (tool.kind == "torch" && tool.torch != null) torch = cast tool.torch;
    if (torch == null) throw "Voltage reserve needs the CAD torch process profile";
    var arc = new WeldArcModel({maxCurrentA: torch.maxCurrentA, efficiency: torch.efficiency,
      wireDiameterMm: torch.wireDiameterMm, stickoutMm: torch.stickoutMm});
    var peakPackWatts = 0.0;
    var armWatts = maximumJointPower(false, project.mobileBase) /
      (energy.armDriveEfficiency * energy.armSupplyEfficiency);
    var computerWatts = energy.computerLoadWatts / energy.computerSupplyEfficiency;
    for (pass in weld.passes) {
      var arcWatts = arc.currentFor(pass.process.wireSpeed) *
        WeldArcModel.arcVoltage(pass.process.voltage, WeldArcModel.NOMINAL_ARC_LENGTH) /
        (torch.efficiency * energy.inverterEfficiency);
      peakPackWatts = Math.max(peakPackWatts, arcWatts + armWatts + computerWatts);
    }
    var requiredOpenCircuit = energy.cutoffVoltage +
      peakPackWatts * energy.internalResistanceOhms / energy.cutoffVoltage;
    if (requiredOpenCircuit >= energy.fullVoltage) return energy.capacityWh + 1.0;
    var fraction = Math.max(0.0, (requiredOpenCircuit - energy.emptyVoltage) /
      (energy.fullVoltage - energy.emptyVoltage));
    return fraction * energy.capacityWh;
  }

  /** Rated joint power comes from the CAD-mapped runtime drive limits. */
  function maximumJointPower(wheelsOnly:Bool, mobile:Null<SceneArtifactMobileBase>):Float {
    var names = robot.robot.description().joints;
    var power = 0.0;
    for (index in 0...names.length) {
      var wheel = mobile != null && (names[index] == mobile.leftWheel || names[index] == mobile.rightWheel);
      if (wheel != wheelsOnly) continue;
      var joint = robot.blueprint.joints[index];
      if (joint.maxEffort != null && joint.maxRate != null)
        power += (cast joint.maxEffort:Float) * (cast joint.maxRate:Float);
    }
    return power;
  }

  function routeEnergyWh(distance:Float, startYaw:Float, endYaw:Float,
      mobile:SceneArtifactMobileBase):Float {
    var energy:SceneArtifactMobileEnergy = cast mobile.energy;
    if (energy == null) return 0.0;
    var driveMechanicalWatts = maximumJointPower(true, mobile);
    var driveBusWatts = driveMechanicalWatts / (energy.driveMotorEfficiency * energy.driveGearEfficiency *
      energy.driveSupplyEfficiency);
    var computerWatts = energy.computerLoadWatts / energy.computerSupplyEfficiency;
    var turn = Math.atan2(Math.sin(endYaw - startYaw), Math.cos(endYaw - startYaw));
    var travelSeconds = distance / mobile.maxLinearSpeed * 1.8 + Math.abs(turn) / mobile.maxAngularSpeed * 1.8 + 2.0;
    return (driveBusWatts + computerWatts) * travelSeconds / 3600.0 * 1.25;
  }

  static function roundWh(value:Float):Float return Math.round(value * 10.0) / 10.0;

  /** The step that was running stops through the robot's runtime, which still answers until the session resets. */
  public function beforeReset():Void {
    runner.cancel();
    if (energyRunner != null) energyRunner.cancel();
    var power = energyPower;
    if (power != null) power.requestCharging(false);
    deenergizeMissionOutputs();
    if (homing != null && homing.isMoving()) homing.abort();
    clearJointMotions();
  }

  /** Back to the first step; the next tick starts it from wherever the reset put the robot. */
  public function reset():Void {
    deenergizeMissionOutputs();
    runner = new SkillRunner();
    clearJointMotions();
    registeredWork = new Map<String, RegisteredWorkEvidence>();
    stepIndex = 0;
    completed = 0;
    screwResults.resize(0); screwRuns.resize(0); screwing = null; recordedScrew = null; screwRun = null; recordedScrewRun = null;
    lastBend = null;
    lastRegrip = null;
    failure = null;
    alarmCode = null;
    failedStepIndex = -1;
    carryingTools.clear();
    recoveryPending = false;
    recoveryPulsePending = false;
    recoveryOutputPending = false;
    recoveryElapsed = 0.0;
    recoveryStep = -1;
    finished = false;
    heldParts.clear();
    currentGrasps.clear();
    heldToolOffsets.clear();
    heldToolRotations.clear();
    heldToolYaws.clear();
    heldApproaches.clear();
    handlingRunners.clear();
    for (channel in newHandlingByChannel.keys()) {
      var make = newHandlingByChannel.get(channel);
      if (make != null) handlingRunners.set(channel, make());
    }
    energyStage = NoEnergyTransfer;
    energyRunner = null;
    energyReturnPose = null;
    energyHandoffAt = Int64.ofInt(0);
    energyTargetWattHours = 0.0;
    energyChargeStartWattHours = 0.0;
    energyReadyStep = -1;
    energyDockTrips = 0;
    energyChargedWattHours = 0.0;
    energyChargeSeconds = 0.0;
    wheelsSeeded = false;
    scanned = null;
    sensed = new PerceptionSnapshot();
    configureHoming();
    initializePressMission();
    var makeWelding = newWelding;
    if (makeWelding != null) welding = makeWelding();
  }

  public function robotId():robotkit.core.RobotId return robot.robot.id();

  /** The controlled assembly supplies the mission's measured runtime and mounted tool frames. */
  public function assemblyRobot():AssemblyRobot return robot;

  /** The index of the weld step the robot is welding now, or -1 when it is not welding. */
  public function weldingStep():Int {
    if (failure != null || runner.status() != Running || mission.steps[stepIndex].kind != "weld") return -1;
    return stepIndex;
  }

  /** The last weld planned: how long it took, and how the torch comes in. */
  public function planReport():String {
    if (welding == null) return "";
    var active = cast(welding, WeldingPlanRunner);
    var plan = active.lastPlan();
    if (plan == null) return "";
    if(plan.selected)return '${Math.round(active.planningSeconds * 100) / 100} s, ${plan.checked} poses, globally selected joint path';
    return '${Math.round(active.planningSeconds * 100) / 100} s, ${plan.checked} poses, rolls ${[for (roll in plan.rolls) Math.round(roll * 180 / Math.PI)].join("/")} deg, in ${plan.entry.name}, out ${plan.exitName}';
  }

  /** How many times the arc was lost and the weld restarted, in the weld running or last run. */
  public function weldRestarts():Int {
    var active = welding;
    return active == null ? 0 : active.restarts();
  }

  /** Controller pulses are timed in feed(), never on render-frame presentation. */
  public function present():Void {}

  function failMission(message:String, code:MissionAlarmCode):Void {
    if (failure != null) return;
    failure = message;
    alarmCode = code;
    failedStepIndex = stepIndex;
    recoveryPending = false;
    recoveryPulsePending = false;
    recoveryOutputPending = false;
    // A latched mission fault must also abort the active motion or handling
    // plan; otherwise the robot would keep executing while the operator sees
    // a stopped mission.
    runner.cancel();
    deenergizeMissionOutputs();
  }

  function alarmForFailure(step:SceneArtifactMissionStep, message:String):MissionAlarmCode {
    var state = robot.runtime.snapshot();
    var emergencyStopped = state.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT ||
        state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP ||
        state.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT;
    return MissionAlarmClassifier.classify(step, message, emergencyStopped);
  }

  function toolSensorActive(snapshot:RobotSnapshot, tool:SceneArtifactRobotTool):Bool {
    var sensor = tool.sensor;
    var threshold = graspThreshold(tool);
    if (sensor == null) return false;
    for (index in 0...snapshot.sensors.length) {
      var frame = snapshot.sensors.get(index);
      if (frame.sensorId == sensor) return frame.values.length > 0 && frame.values.get(0) >= threshold;
    }
    return false;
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
    if (step.kind == "waitFor" && step.waitFor != null && step.waitFor.retryStep != null)
      resume = step.waitFor.retryStep;
    if (resume < 0 || resume > failedStepIndex) return false;
    // The safety-reset command is asynchronous. Writing an energised controller
    // output in this call can race the runtime while it still reports the stop.
    // Defer the machine reset pulse until a later tick observes a ready robot.
    recoveryOutputPending = true;
    recoveryPulsePending = false;
    recoveryElapsed = 0.0;
    recoveryStep = resume;
    recoveryPending = true;
    return true;
  }

  function advanceRecovery():Void {
    recoveryElapsed += timestep;
    var read = cellInput;
    var activeAlarm = false;
    if (read != null) switch read(cnckit.controller.RobotInterfaceChannels.ALARM) {
      case Digital(value): activeAlarm = value;
      case _:
    }
    // CellSignals samples cabinet outputs before this member runs. Keep reset high
    // until the following controller image has carried it to the CNC cabinet.
    if (recoveryPulsePending) {
      recoveryPulsePending = false;
      try writeMissionOutput(cnckit.controller.RobotInterfaceChannels.FAULT_RESET, false) catch (_:Dynamic) {}
    }
    var state = robot.runtime.snapshot();
    var safetyStopped = state.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT ||
      state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP ||
      state.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT;
    var safetyReady = !safetyStopped && state.safety == RobotKitRuntimeConstants.RK_SAFETY_READY;
    if (safetyReady) for (channel in carryingTools.keys())
      if (carryingTools.get(channel) == true && gripperTools.exists(channel))
        robot.runtime.writeDigitalOutput(channel, true);
    if (recoveryOutputPending && safetyReady) {
      try writeMissionOutput(cnckit.controller.RobotInterfaceChannels.FAULT_RESET, true) catch (error:Dynamic) {
        recoveryPending = false;
        recoveryOutputPending = false;
        recoveryStep = -1;
        failure = 'Could not request machine fault reset: $error';
        alarmCode = MissionAlarmCode.RecoveryTimeout;
        return;
      }
      recoveryOutputPending = false;
      recoveryPulsePending = true;
      return;
    }
    if (!activeAlarm && safetyReady && !recoveryPulsePending) {
      // An operator may have reseated a dropped part. Keep its identity but
      // derive the placement and payload frame from the confirmed live grasp.
      var graspsConfirmed = true;
      var observed = robot.robot.snapshot();
      for (channel in carryingTools.keys()) if (carryingTools.get(channel) == true && gripperTools.exists(channel)) {
        var tool = handlingTools.get(channel);
        if (tool == null || !toolSensorActive(observed, tool)) graspsConfirmed = false;
      }
      if (graspsConfirmed) {
        for (channel in carryingTools.keys())
          if (carryingTools.get(channel) == true) captureHeldTransform(channel);
        failure = null;
        alarmCode = null;
        failedStepIndex = -1;
        stepIndex = recoveryStep;
        recoveryStep = -1;
        recoveryPending = false;
        recoveryOutputPending = false;
        runner = new SkillRunner();
        clearJointMotions();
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
      alarmCode = MissionAlarmCode.RecoveryTimeout;
    }
  }

  /** After a tick: a finished step hands over to the next, a failed one stops the mission. */
  function settle():Void switch runner.status() {
    case Succeeded:
      recordScrewResult();
      var completedStep = mission.steps[stepIndex];
      if (completedStep.kind == "pick" || completedStep.kind == "place") {
        var channel = handlingToolChannel(completedStep);
        if (completedStep.kind == "pick") {
          carryingTools.set(channel, true);
          captureHeldTransform(channel);
        } else {
          carryingTools.remove(channel);
          heldParts.remove(channel);
          currentGrasps.remove(channel);
          heldToolOffsets.remove(channel);
          heldToolRotations.remove(channel);
          heldToolYaws.remove(channel);
          heldApproaches.remove(channel);
        }
      }
      // Different motion runners own their last commanded coordinates. A joint
      // move changes the handling station; a handling/process step invalidates
      // cached joint-move anchors before another controller takes over.
      if (mission.steps[stepIndex].kind == "moveJoints" || mission.steps[stepIndex].kind == "moveVia") {
        for (channel in newHandlingByChannel.keys()) {
          var make = newHandlingByChannel.get(channel);
          if (make != null) handlingRunners.set(channel, make());
        }
      } else {
        clearJointMotions();
      }
      completed++;
      if (stepIndex + 1 < mission.steps.length || mission.loop == true)
        stepIndex = (stepIndex + 1) % mission.steps.length;
      else {
        finished = true;
        deenergizeMissionOutputs();
      }
    case Failed(message):
      recordScrewResult();
      var code = alarmForFailure(mission.steps[stepIndex], message);
      failMission('step $stepIndex (${mission.steps[stepIndex].kind}): $message', code);
    case _:
  }

  /** Disposes the native collision worlds owned by cached joint-motion planners. */
  function clearJointMotions():Void {
    for (name in jointMotions.keys()) {
      var cached = jointMotions.get(name);
      if (cached == null) continue;
      if (cached.motion.shutdownPlanning() != 0)
        throw 'Joint-motion planner "$name" did not stop before collision-world teardown';
      if (cached.space != null) cached.space.dispose();
    }
    jointMotions = new Map<String, CachedJointMotion>();
  }

  function configurationFor(step:SceneArtifactMissionStep):Null<motionkit.kinematics.SixAxisConfiguration> {
    if(step.configuration==null)return null;
    var pin:materia.project.SceneArtifact.SceneArtifactArmConfiguration=cast step.configuration;
    return new motionkit.kinematics.SixAxisConfiguration(pin.shoulder,pin.elbow,pin.wrist,pin.turns);
  }

  function skillFor(step:SceneArtifactMissionStep):Skill {
    switch step.kind {
      case "moveJoints":
        return withTimeout(step, jointMove(step));
      case "moveVia":
        return withTimeout(step, viaMove(step));
      case "signal":
        var command = step.signal;
        if (command == null) throw "Signal mission step has no command";
        return new MissionSignalSkill(command.name, command.value, writeMissionOutput);
      case "waitFor":
        var condition = step.waitFor;
        if (condition == null) throw "Wait mission step has no input condition";
        return new MissionWaitSkill(condition.name, condition.value, condition.timeout,
          missionInput);
      case "stow":
        return stow();
      case "goTo":
        registeredWork = new Map<String, RegisteredWorkEvidence>();
        var activeNavigator:Navigator = cast navigator;
        var contact:Null<SceneContactWork> = null;
        if (stepIndex + 1 < mission.steps.length) {
          var next = mission.steps[stepIndex + 1];
          if (next.kind == "findWork" && next.contactWork != null) contact = cast next.contactWork;
        }
        var tolerances = contactNavigationTolerances(contact);
        return new GoTo(activeNavigator, new NavigationGoal(floorPose(step), FRAME, tolerances[0], tolerances[1]), observe);
      case "pick":
        var at = step.at;
        if (at == null) throw "Pick needs a mission frame";
        var channel = handlingToolChannel(step), tool = handlingTools.get(channel);
        if (tool == null) throw 'Pick selects unknown handling tool "$channel"';
        heldParts.set(channel, at);
        var pickRunner = handlingRunner(step, channel);
        pickRunner.configuration = configurationFor(step);
        return withTimeout(step, HandlePart.pick(pickRunner, localization,
          () -> graspPoint(at, channel), tool.sensor, graspThreshold(tool),
          handlingOrientation(step, channel), handlingApproach(step, channel)));
      case "place":
        var at = step.at;
        if (at == null) throw "Place needs a mission frame";
        var channel = handlingToolChannel(step), tool = handlingTools.get(channel);
        if (tool == null) throw 'Place selects unknown handling tool "$channel"';
        // A contact grip can slip during transit. Placement uses the currently
        // observed part-to-tool transform, frozen for this handling program.
        captureHeldTransform(channel);
        var placeRunner = handlingRunner(step, channel);
        placeRunner.configuration = configurationFor(step);
        return withTimeout(step, HandlePart.place(placeRunner, localization,
          () -> placeContact(at, step.yaw, channel, step.toolRotation), tool.sensor, graspThreshold(tool),
          handlingOrientation(step, channel), handlingApproach(step, channel)));
      case "bend":
        return withTimeout(step, bendSkill(step));
      case "regrip":
        return withTimeout(step, regripSkill(step));
      case "weld":
        var weld = step.weld;
        if (weld == null) throw "Weld mission step has no weld definition";
        return new processkit.skill.WeldPasses([for (pass in weld.passes)
          () -> weldPassSkill(weld, pass,configurationFor(step))],
          [for (pass in weld.passes) pass.interpassDwell]);
      case "screw":
        var job = step.screw;
        if (job == null) throw "Screw mission step has no fastening definition";
        return withTimeout(step,screwSkill(job,configurationFor(step)));
      case "findWork":
        var job = step.contactWork;
        if (job == null) throw "Contact mission step has no work definition";
        registeredWork.remove(job.frame);
        var factory = newRegistration;
        if (factory == null) throw "Contact mission has no registration runner";
        return new processkit.skill.FindContactWork(() -> factory(job), (registration) -> acceptRegisteredWork(job, registration));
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
      for (attempt in report.attempts) if (attempt.disposition == processkit.screwdriving.FasteningRunReport.ScrewDisposition.Rejected)
        for (feeder in blowFeeds) if (feeder.model.transport.delivered == attempt.screw) feeder.confirmRejected(attempt.screw);
      screwRuns.push(report);
      for (attempt in report.attempts) screwResults.push(attempt.result);
      recordedScrewRun = run; return;
    }
    var active = screwing;
    if (mission.steps[stepIndex].kind != "screw" || active == null || active == recordedScrew) return;
    var result = active.tighteningResult;
    if (result == null) return;
    screwResults.push({fastening:result.fastening,torqueNm:result.torqueNm,angle:result.angle,outcome:result.outcome});
    recordedScrew = active;
  }

  static function livePart(part:SimulationAssemblyPart):Transform3 {
    var pose = part.pose();
    return new Transform3(Vec3.fromArray(pose.position),new Quat(pose.rotation[0],pose.rotation[1],pose.rotation[2],pose.rotation[3]));
  }

  function screwSkill(invocation:ScrewInvocation, configuration:Null<motionkit.kinematics.SixAxisConfiguration>):Skill {
    screwRun = null;
    var job = materia.project.SceneScrewInvocation.job(invocation,mission.steps);
    if (job == null) throw "Screw invocation lost its qualified CAD job";
    var pass:FasteningPass = switch invocation {case Single(_):SinglePass; case Snug(_,_):SnugPass; case Final(_):FinalPass;};
    var stopAtSeat = pass == SnugPass;
    var slot = switch invocation {case Snug(_,slot):slot; case _:job.slot;};
    var prior:Null<FasteningRunReport> = null;
    if (pass == FinalPass) {
      var matches = [for (report in screwRuns) if (report.fastening == job.fastening && report.pass == SnugPass) report];
      if (matches.length != 1 || !matches[0].finished || matches[0].fault != null)
        throw 'Final fastening "${job.fastening}" needs its exact completed snug report';
      prior = matches[0];
      if (prior.failed) {
        var skipped = new processkit.skill.SkippedFinalFastening(prior);
        screwRun = skipped; return skipped;
      }
    }
    var previous = prior;
    var recovery = job.recovery;
    if (recovery == null) {
      if (pass != SinglePass) throw 'Staged fastening "${job.fastening}" needs an explicit replacement and reject policy';
      return screwAttempt(job,configuration);
    }
    var installed = previous == null ? job.screw : previous.installed();
    if (installed == null || (installed != job.screw && installed != recovery.replacement.screw))
      throw 'Final fastening "${job.fastening}" has no declared installed supply';
    var firstJob = installed == job.screw ? job : SceneScrewDefinition.replacement(job);
    var attemptLimit = previous == null ? 2 : 3-previous.attempts.length;
    if (previous != null && (previous.attempts.length < 1 || previous.attempts.length > 2 ||
        (previous.attempts.length == 2 && installed != recovery.replacement.screw)))
      throw 'Final fastening "${job.fastening}" has an inconsistent snug supply history';
    var tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
    if (tools.length != 1 || tools[0].sensor == null) throw "Fastening recovery lost its screwdriver sensor";
    var sensor:String = cast tools[0].sensor;
    var bin = assemblyParts.get("project:"+recovery.rejectMember);
    var sequence = new DriveFastening(job.fastening,(index) -> {
      var selected = index == 0 ? firstJob : SceneScrewDefinition.replacement(job);
      var skill = screwAttempt(selected,configuration,true,pass == FinalPass && index == 0,stopAtSeat,slot);
      return {screw:selected.screw,runner:skill.runner,skill:skill};
    },(failed) -> new processkit.skill.RecoverScrew(failed,localization,
      () -> livePart(bin).compose(ScrewScenePlan.frame(recovery.reject)),sensor),attemptLimit,pass);
    screwRun = sequence; return sequence;
  }

  function screwEntrySearchFactory(job:SceneScrew, arm:Manipulator,
      tool:SceneArtifactRobotTool):Null<ScrewPlan -> Null<ScrewEntrySearch>> {
    var profile:Null<SceneArtifactScrewEntrySearch> = mission.screwEntrySearch;
    if (profile == null) return null;
    if (project.robotSensors == null) throw 'Fastening "${job.fastening}" force search has no declared robot sensors';
    var declarations = [for (sensor in project.robotSensors) if (sensor.id == profile.sensor && sensor.kind == "force_torque") sensor];
    if (declarations.length != 1 || declarations[0].mount.occurrence != tool.contact.occurrence)
      throw 'Fastening "${job.fastening}" force search sensor "${profile.sensor}" is not mounted on its screwdriver';
    var runtimeSensors = [for (sensor in robot.model.sensors) if (sensor.id == profile.sensor) sensor];
    if (runtimeSensors.length != 1 || runtimeSensors[0].kind != "force_torque" || runtimeSensors[0].frame == null)
      throw 'Fastening "${job.fastening}" has no mounted force/torque frame for sensor "${profile.sensor}"';
    var mountedSensorFrame:Null<Frame> = runtimeSensors[0].frame;
    var tcp:Null<Frame> = robot.toolFrames.get(tool.contact.occurrence);
    if (mountedSensorFrame == null || tcp == null || mountedSensorFrame.link != tcp.link)
      throw 'Fastening "${job.fastening}" force/torque sensor must share the screwdriver TCP link';
    var sensorFrame:Frame = cast mountedSensorFrame;
    var sensorPose = new Transform3(new Vec3(sensorFrame.position[0], sensorFrame.position[1], sensorFrame.position[2]),
      new Quat(sensorFrame.rotation[0], sensorFrame.rotation[1], sensorFrame.rotation[2], sensorFrame.rotation[3]));
    var tcpPose = new Transform3(new Vec3(tcp.position[0], tcp.position[1], tcp.position[2]),
      new Quat(tcp.rotation[0], tcp.rotation[1], tcp.rotation[2], tcp.rotation[3]));
    var tcpFromSensor = ForceGuidedScrewEntry.sensorTransformAtTcp(sensorPose, tcpPose);
    // The feed slide is a spring while the arm searches; the controller measures the tip through it.
    var capacity = tool.screwdriver;
    if (capacity == null) throw 'Fastening "${job.fastening}" force search lost its screwdriver capability';
    var feedJoint = -1;
    for (index in 0...robot.model.joints.length) if (robot.model.joints[index].id == capacity.feedJoint) feedJoint = index;
    if (feedJoint < 0) throw 'Fastening "${job.fastening}" force search lost its feed slide';
    var feed = {joint: feedJoint, axisAtTcp: processkit.screwdriving.ScrewdriverArmKinematics.feedAxisAtTip(robot.model,
      tcp.id, capacity.feedJoint)};
    return (plan:ScrewPlan) -> {
      if (plan == null || plan.fastening != job.fastening) throw "Force search received a different CAD fastening plan";
      var requiredTravel = materia.project.ScrewEntrySearchBounds.requiredTravelMeters(plan.approach,
        profile.entryAdvanceMeters, profile.regionHalfUMeters, profile.regionHalfVMeters,
        profile.maximumLinearSpeed * profile.maximumStepSeconds);
      var minimumRunSeconds = materia.project.ScrewEntrySearchBounds.minimumRunSeconds(plan.approach,
        profile.entryAdvanceMeters, profile.approachSpeed, profile.spiralRadiusMeters, profile.spiralPitchMeters,
        profile.spiralSpeed);
      if (profile.maximumTravelMeters < requiredTravel || profile.maximumRunSeconds < minimumRunSeconds)
        throw 'Fastening "${job.fastening}" force-search bounds cannot cover its CAD approach and spiral';
      var nominalEntry = ScrewScenePlan.frame(job.entry);
      var halfU = profile.regionHalfUMeters, halfV = profile.regionHalfVMeters;
      // How far the measured depth can sit from the true one: the motion within one sample and step.
      var depthTolerance = profile.maximumLinearSpeed * (profile.maximumAgeSeconds + profile.maximumStepSeconds);
      var evidence = registeredWork.get(job.frame);
      if (evidence != null) {
        var nominalNormal = nominalEntry.transformVector(new Vec3(0, 0, 1)).normalized();
        var nominalU = nominalEntry.transformVector(new Vec3(1, 0, 0)).normalized();
        var nominalV = nominalEntry.transformVector(new Vec3(0, 1, 0)).normalized();
        var registered = evidence.envelope.region(nominalEntry.translation, nominalNormal,
          nominalU, nominalV, evidence.rootWork);
        halfU = Math.min(halfU, registered.halfU);
        halfV = Math.min(halfV, registered.halfV);
        depthTolerance += registered.normalTravel;
      }
      var limits = new ScrewEntryLimits(profile.contactForceN, profile.contactThresholdN, profile.confirmationSamples,
        profile.approachSpeed, profile.maximumLinearSpeed, profile.spiralRadiusMeters, profile.spiralPitchMeters,
        profile.spiralSpeed, profile.spiralTrackingGainPerSecond, profile.spiralTrackingToleranceMeters,
        profile.entryAdvanceMeters, profile.stallSeconds);
      var admittance = new CartesianAdmittance(new Wrench3(new Vec3(0, 0, -profile.contactForceN), Vec3.zero()),
        profile.virtualMass, profile.damping, profile.maximumLinearSpeed, profile.maximumAngularSpeed,
        profile.maximumStepSeconds);
      // The search streams short planned chunks, as a force-controlled cell streams positions: the drives' position
      // loops track them, so an arm held back by contact builds force up to its ratings instead of yielding like a
      // bare velocity loop. The lead covers one missed control step.
      var revisions = robot.runtime.snapshot();
      var motionLimits = PlanningLimits.ofGroup(arm, new SteadyLoads(), ARM_ACCELERATION, null, revisions.modelRevision,
        revisions.calibrationRevision);
      var servo = new ServoSession(robot.robot, arm, profile.maximumStepSeconds, 1e-3, 1e-4,
        new motionkit.robot.ServoPlan.ServoPlanOptions(revisions.modelRevision, revisions.calibrationRevision,
          2 * profile.maximumStepSeconds, motionLimits.acceleration));
      return new ForceGuidedScrewEntry(servo, limits, admittance, plan.entry, depthTolerance,
        profile.sensor, sensorFrame.id, tcpFromSensor,
        Int64.fromFloat(profile.maximumAgeSeconds * 1e9), profile.maximumForceN, profile.maximumTorqueNm,
        profile.maximumTravelMeters, profile.maximumTravelRadians, profile.maximumRunSeconds, halfU, halfV, null, feed);
    };
  }

  function screwAttempt(job:SceneScrew, configuration:Null<motionkit.kinematics.SixAxisConfiguration>, plannedTravel:Bool = false, retightening:Bool = false, stopAtSeat:Bool = false, slot:Int = 0):processkit.skill.DriveScrew {
    var tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
    var arm = screwArm;
    if (tools.length != 1 || arm == null) throw 'Fastening "${job.fastening}" has no configured screwdriver arm';
    var tool = tools[0], capacity = tool.screwdriver, sensor = tool.sensor;
    if (capacity == null || sensor == null) throw 'Fastening "${job.fastening}" lost its screwdriver capability';
    var found = [for (driver in screwdrivers) if (driver.runtime == robot.runtime &&
      driver.sensorId == sensor && driver.channels.start == tool.channel) driver];
    if (found.length != 1) throw 'Fastening "${job.fastening}" has no unique mounted screwdriver observer';
    var driver = found[0], screw = assemblyParts.get("project:"+job.screw);
    var tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (tcp == null) throw "Screwdriver lost its physical TCP";
    arm = ScrewdriverArmKinematics.atSpindle(robot.model,robot.rootLink,tcp.id,capacity.feedJoint,capacity.spindleJoint,driver.spindlePosition());
    screwArm = arm;
    var work = assemblyParts.get("project:"+job.frame), presenter = job.delivery == Presented ? assemblyParts.get("project:"+job.presenter) : null;
    var registeredFrame = requiresScrewRegistration(job);
    var workPose = () -> {
      if (registeredFrame) {
        var evidence = registeredWork.get(job.frame);
        if (evidence == null) throw 'Fastening "${job.fastening}" has no accepted measured placement for work frame "${job.frame}"';
        return evidence.world;
      }
      return livePart(work);
    };
    var qualifiedSlot = slot == 0 ? job.slot : slot;
    var screwJoint = ScrewScenePlan.joint(job,capacity.springRate);
    var threadEngagement = mission.screwEngagement;
    var physicalThread = threadEngagement != null &&
      threadEngagement.mode == materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread;
    var finalContact = driver.configure(qualifiedSlot,{program:new TighteningProgram(job.program,stopAtSeat),joint:screwJoint,
      screw:screw.freeBody(),hand:job.hand,fixture:work,retightening:retightening,
      physicalThread:physicalThread,
      threadLeadMm:job.leadMm,
      physicalThreadMaxForceN:threadEngagement == null ? null : threadEngagement.maximumAxialForceN,
      physicalThreadStiffnessNPerM:threadEngagement == null ? null : threadEngagement.threadStiffnessNPerM,
      armOwnsAxialMotion:() -> {
        var currentRunner = screwing;
        return currentRunner != null && currentRunner.forceSearchOwnsAxialMotion();
      },
      connection:{fastening:job.fastening,member:job.frame,face:job.threadFace},
      // The simulated device's thread is where the part physically is; only the plan uses the measured estimate.
      work:() -> ScrewScenePlan.work(job,livePart(work),screw.center)});
    if (retightening && finalContact == null) throw "Final setup lost its measured installed socket";
    var state = robot.runtime.snapshot();
    var planning = PlanningLimits.ofGroup(arm,new SteadyLoads(),ARM_ACCELERATION,null,state.modelRevision,state.calibrationRevision);
    var solver = new ManipulatorKinematics(arm,1e-8);
    solver.preferTargetOrientation = true;
    var compiler = new ProgramCompiler(solver,planning.validation(),FRAME,planning.velocity,planning.acceleration,planning.jerk,
      planning.startTolerances(0.005),null,0.002,0.2,0.00005,0.02,new IkTolerance(0.00005,0.001,300,0.03));
    compiler.planningAssumptions = planning.assumptions.copy(); compiler.planCheck = planning.check();
    var executing = new ManipulatorMotion(robot.robot,compiler,(_) -> null,
      () -> robot.runtime.pollEvents(),arm.jointIndices());
    var planningArm = arm;
    var cached:CachedJointMotion = {motion:executing,space:null};
    var prepareTravel:Null<Void->Null<String>> = null;
    if (plannedTravel) {
      jointMotions.set("screw:"+job.screw,cached);
      prepareTravel = () -> {
        if (executing.shutdownPlanning() != 0) throw "Screw transfer planner did not stop before replacing its collision world";
        if (cached.space != null) cached.space.dispose();
        cached.space = null; executing.reset();
        var reference = startingJointPositions(executing,planningArm.jointIndices());
        var escape:Null<{screw:String, link:String, contacts:Array<String>}> = null;
        var current = screwing;
        if (current != null && current.tighteningResult != null &&
            current.tighteningResult.outcome == robotkit.tool.ScrewdriverContract.SCREW_LOST) {
          var spindle = [for (joint in robot.model.joints) if (joint.id == capacity.spindleJoint) joint];
          if (spindle.length != 1) throw "Lost-screw escape needs its identified spindle joint";
          escape = {screw:job.screw,link:spindle[0].child.id,contacts:job.delivery == Presented ? [job.presenter,job.frame] : [job.frame]};
        }
        var physicalThreadAttached = driver.physicalThreadAttached();
        var forcedCarriers:Null<Map<String, String>> = null;
        if (physicalThreadAttached) {
          var threadLink = robot.part("project:"+tool.contact.occurrence).linkIndex;
          if (threadLink < 0 || threadLink >= robot.model.links.length)
            throw 'Physical thread has invalid tool carrier link $threadLink';
          forcedCarriers = new Map<String, String>();
          forcedCarriers.set(job.screw, robot.model.links[threadLink].id);
        }
        var planned = missionMotionPlanner(planningArm, reference, cellCollisionSnapshot([], forcedCarriers), escape,
          job.screw);
        cached.space = planned.space; compiler.motionPlanner = planned.planner;
        return null;
      };
    }
    var motion = new ScrewdrivingArmMotion(executing,0.08,0.01,prepareTravel);
    motion.configuration = configuration;
    var blowing:Null<SimulatedBlowFeed> = null;
    switch job.delivery {
      case BlowFeed(id):
        var candidates = [for (feeder in blowFeeds) if (feeder.definition.id == id) feeder];
        if (candidates.length != 1) throw 'Fastening "${job.fastening}" lost its explicit blow-feed device "$id"';
        blowing = candidates[0];
      case Presented: {}
    }
    var deliveryDevice = blowing;
    var outputs = new ChannelScrewdriverOutputs(robot.runtime,driver.channels);
    var searchFactory = screwEntrySearchFactory(job, arm, tool);
    var active = new ScrewdrivingRunner(motion,outputs,() -> {
      if (deliveryDevice != null) {
        var receipt = deliveryDevice.reading(); return receipt != null && receipt.present;
      }
      var present = missionInput(job.presentSensor);
      return present == null ? false : switch present {case Digital(value):value;case _:false;};
    }, searchFactory);
    screwing = active;
    var supplies = [for (feeder in screwFeeders) if (feeder.definition.presenter == job.presenter && feeder.definition.inventory.indexOf(job.screw) >= 0) feeder];
    if (supplies.length > 1) throw "Screw attempt has ambiguous feeder ownership";
    var preparation:Null<robotkit.skill.Skill> = supplies.length == 0 || retightening ? null
      : new processkit.skill.WaitForScrewFeeder(supplies[0].select(job.screw),supplies[0].definition.deliveryTimeout+supplies[0].definition.trackDelay);
    if (deliveryDevice != null && !retightening) preparation = new processkit.skill.ReceiveBlownScrew(deliveryDevice.select(job),
      deliveryDevice.definition.deliveryTimeout+deliveryDevice.definition.trackDelay,outputs,qualifiedSlot);
    return new processkit.skill.DriveScrew(active,localization,
      () -> ScrewScenePlan.plan(job,presenter == null ? null : livePart(presenter),workPose(),finalContact,stopAtSeat,qualifiedSlot),sensor,preparation);
  }

  /** Bind the saved wall grip to actual mounted frames, controller wires and native sheet contact. */
  function bendSkill(step:SceneArtifactMissionStep):BendMissionSkill {
    var job = step.bend, at = step.at, motion = project.machineMotion;
    var configured = motion == null ? null : motion.pressBrake;
    var binding = configured == null ? null : configured.bending;
    var write = cellValueOutput;
    if (job == null || at == null || configured == null || binding == null || write == null || cellInput == null)
      throw "Bend mission lost its stock definition, mounted frame, installed press or typed wire bus";
    var controller = configured.controllerId, definition = project.projectAssemblyDefinition;
    if (controller == null || definition == null || mission.controllerId == null)
      throw "Bend mission needs explicit robot and press controller owners";
    var wires = project.signals;
    for (channel in PressBrakeChannels.requestDeclarations())
      if ([for (wire in wires) if (wire.name == channel.id && wire.from.controller == mission.controllerId
        && wire.to.controller == controller) wire].length != 1)
        throw 'Bend mission has no unique robot-to-press wire "${channel.id}"';
    for (channel in PressBrakeChannels.declarations(configured.extraction != null))
      if ([for (wire in wires) if (wire.name == channel.id && wire.from.controller == controller
        && wire.to.controller == mission.controllerId) wire].length != 1)
        throw 'Bend mission has no unique press-to-robot wire "${channel.id}"';
    var pressId = AssemblyRobot.idFor(definition, controller);
    var presses = [for (candidate in cellRobots) if (candidate.robot.id() == pressId) candidate];
    if (presses.length != 1) throw "Bend mission has no unique runtime for its press controller";
    var press = presses[0], ram = [for (joint in press.model.joints) if (joint.id == configured.ramJoint) joint];
    if (ram.length != 1) throw "Bend mission lost the bound ram joint";
    var ramLink = press.model.links.indexOf(ram[0].child);
    if (ramLink < 0) throw "Bend mission lost the ram's child body";
    var records = [for (record in project.sheets) if (record.occurrence == job.stock) record];
    var stocks = [for (stock in sheetStocks) if (stock.id == "project:" + job.stock) stock];
    if (records.length != 1 || stocks.length != 1) throw "Bend mission lost its unique authored physical stock";
    if (job.programStep < 0 || job.programStep >= configured.steps.length) throw "Bend mission has no configured program step";
    var selected = configured.steps[job.programStep];
    var stations = [for (station in binding.stations) if (station.id == selected.station) station];
    if (stations.length != 1) throw "Bend mission has no unique installed process station";
    var station = stations[0], tooling = ProcessTooling.fromRecord(station.tooling);
    var source = SheetDefinitionCodec.restore(records[0].graph), stock = stocks[0];
    var frame = robot.missionFrames.get(AssemblyRobot.missionFrameName(at));
    if (frame == null) throw "Bend mission lost its mounted sheet-grip frame";
    var arm = new Manipulator(robot.model, robot.model.links[0].id, frame.id);
    var base = simulation.linkPose(robotIndex, 0);
    var baseFromWorld = new Transform3(new Vec3(base.position[0], base.position[1], base.position[2]),
      new Quat(base.rotation[0], base.rotation[1], base.rotation[2], base.rotation[3])).inverse();
    var located = liveConnectorFrame(binding.frame);
    var worldFromPress = new Transform3(new Vec3(located.x, located.y, located.z), frameRotation(located));
    var bed = press.part("project:" + binding.carrier), carrier = new PressCarrier(stock.session, simulation.linkBody(bed.robotIndex, bed.linkIndex));
    var grip = new SheetGrip(job.grip.wall, new Point2(job.grip.xMm, job.grip.yMm), job.grip.faceA, job.grip.rotation);
    var mounted = liveConnectorFrame(at);
    var worldFromTcp = new Transform3(new Vec3(mounted.x, mounted.y, mounted.z), frameRotation(mounted));
    var worldFromGrip = stock.sheet.wallFrame(grip.wall).compose(wallGripFrame(source, grip));
    var gripFromTcp = worldFromGrip.inverse().compose(worldFromTcp), control = job.control;
    var stroke = new SimulatedSheetStroke(source, stock.sheet, job.bend, tooling,
      new PressStationGeometry(station.id, station.dieTopHeightMm, station.punchLineYmm, station.openTipHeightMm),
      new BendOrientation(job.orientation.faceAUp, job.orientation.reverse, job.orientation.bedCenterMm),
      worldFromPress, baseFromWorld, carrier, grip, gripFromTcp,
      control.registrationDistanceMetres, control.registrationAngleRadians);
    var channel = handlingToolChannel(step), tool = handlingTools.get(channel);
    if (tool == null) throw "Bend mission lost its selected handling tool";
    var device = new PressBrakeDevice(missionInput, write, configured.extraction != null);
    var baseFromPress = baseFromWorld.compose(worldFromPress);
    var registrationAxis = baseFromPress.rotation.rotate(new Vec3(job.registrationAxis[0], job.registrationAxis[1], job.registrationAxis[2]));
    var settings = new BendRunnerSettings(registrationAxis,
      control.creepSpeedMetresPerSecond, control.maximumCreepMetres, control.phaseTimeoutSeconds, timestep,
      control.gain, control.maximumLinearSpeed, control.maximumAngularSpeed, control.maximumFollowDeviationMetres,
      control.registrationDistanceMetres, control.registrationAngleRadians);
    var contactGrip = stroke.contactGripPose();
    var registrationEntry = new Transform3(baseFromPress.transformPoint(new Vec3(job.registrationEntry[0], job.registrationEntry[1], job.registrationEntry[2])),
      contactGrip.rotation).compose(gripFromTcp);
    var clampWork:Null<Void->Skill> = null;
    var clampObserved:Null<Void->Bool> = null;
    var nextGripRecord = job.clampRegrip;
    if (nextGripRecord != null) {
      var nextGrip = new SheetGrip(nextGripRecord.wall, new Point2(nextGripRecord.xMm, nextGripRecord.yMm),
        nextGripRecord.faceA, nextGripRecord.rotation);
      var primary = liveConnectorFrame(tool.contact);
      var primaryPose = new Transform3(new Vec3(primary.x, primary.y, primary.z), frameRotation(primary));
      var fixedGripFromPrimary = worldFromTcp.inverse().compose(primaryPose);
      var reference = heldParts.get(channel);
      if (reference == null || reference.occurrence != job.stock) throw "Clamped regrip lost its held stock identity";
      function materialTarget(selectedGrip:SheetGrip):Transform3
        return baseFromWorld.compose(stock.sheet.wallFrame(selectedGrip.wall)).compose(wallGripFrame(source, selectedGrip)).compose(fixedGripFromPrimary);
      function materialAxis(selectedGrip:SheetGrip):Vec3 {
        var normal = selectedGrip.localFrame(source).plane.normal;
        return baseFromWorld.rotation.multiply(stock.sheet.wallFrame(selectedGrip.wall).rotation)
          .rotate(new Vec3(normal.x, normal.y, normal.z));
      }
      clampObserved = () -> stroke.heldByPress() && device.feedback().clamping && !device.feedback().decompressed;
      var ownership = clampObserved;
      clampWork = () -> {
        var handling = handlingRunner(step, channel);
        handling.configuration = configurationFor(step);
        return new processkit.skill.ClampRegrip(handling, ownership,
          () -> toolSensorActive(robot.robot.snapshot(), tool),
          () -> materialTarget(grip), () -> materialTarget(nextGrip),
          () -> materialAxis(grip), () -> materialAxis(nextGrip),
          () -> forgetHeld(channel), () -> {
            var datum = liveConnectorFrame(at);
            var observed = new Transform3(new Vec3(datum.x, datum.y, datum.z), frameRotation(datum));
            var material = stock.sheet.wallFrame(nextGrip.wall).compose(wallGripFrame(source, nextGrip));
            stroke.regrip(nextGrip, material.inverse().compose(observed));
            heldParts.set(channel, reference); carryingTools.set(channel, true); captureHeldTransform(channel);
          }, job.clampApproach == null ? null : () -> viaMove({kind: "moveVia", at: tool.contact,
            poses: [{joints: job.clampApproach}]}));
      };
    }
    var bendRunner = new BendRunner(robot.robot, arm, device, job.programStep, stroke,
      new ServoPlanOptions(Int64.ofInt(robot.blueprint.revision), Int64.ofInt(robot.blueprint.calibrationRevision)),
      settings, () -> carryingTools.get(channel) == true && toolSensorActive(robot.robot.snapshot(), tool), stroke.releasedGripPose,
      registrationEntry, baseFromPress.rotation.rotate(new Vec3(job.withdrawalTranslation[0],
        job.withdrawalTranslation[1], job.withdrawalTranslation[2])), clampWork, clampObserved);
    var length = source.bend(job.bend).edgeA.span.length(), pressFromWorld = worldFromPress.inverse();
    var operation = new BendMissionSkill(bendRunner, stroke, device, () -> {
      for (contact in press.runtime.contacts()) {
        if (!contact.active || contact.distance > 0 || contact.linkIndex != ramLink
          || contact.otherKind != robotkit.runtime.RobotContactOtherKind.Object) continue;
        var local = pressFromWorld.transformPoint(contact.position);
        if (Math.abs(local.x * 1000 - job.orientation.bedCenterMm) > length / 2 + source.thickness()
          || Math.abs(local.y * 1000 - station.punchLineYmm) > tooling.punchRadius + source.thickness() + records[0].maximumErrorMm) continue;
        for (part in stock.sheet.physicalParts()) if (part.object.handle.rawValue() == contact.otherObject) return true;
      }
      return false;
    });
    lastBend = operation;
    return operation;
  }

  function handlingToolChannel(step:SceneArtifactMissionStep):String {
    if (step.tool != null) return step.tool;
    var selected:Null<String> = null;
    for (channel in handlingTools.keys()) {
      if (selected != null) throw "A multi-tool handling step must select its tool channel";
      selected = channel;
    }
    if (selected == null) throw "Handling step has no configured tool";
    return selected;
  }

  static function wallGripFrame(source:Sheet, grip:SheetGrip):Transform3 {
    var plane = grip.localFrame(source).plane, p = plane.origin, x = plane.xDirection, y = plane.yDirection, z = plane.normal;
    return new Transform3(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromRotationMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }

  /** Reacquire a wall-material grip from measured stock geometry after a real supported release. */
  function regripSkill(step:SceneArtifactMissionStep):Skill {
    var job = step.regrip, support = step.at, channel = handlingToolChannel(step), tool = handlingTools.get(channel);
    var reference = heldParts.get(channel);
    if (job == null || support == null || tool == null || reference == null || reference.occurrence != job.stock)
      throw "Regrip needs the held stock identity, selected tool and a physical support";
    var records = [for (record in project.sheets) if (record.occurrence == job.stock) record];
    var stocks = [for (stock in sheetStocks) if (stock.id == "project:" + job.stock) stock];
    if (records.length != 1 || stocks.length != 1) throw "Regrip has no unique authored physical stock";
    var source = SheetDefinitionCodec.restore(records[0].graph), stock = stocks[0];
    var grip = new SheetGrip(job.grip.wall, new Point2(job.grip.xMm, job.grip.yMm), job.grip.faceA, job.grip.rotation);
    var datum = liveConnectorFrame(job.toolFrame), contact = liveConnectorFrame(tool.contact);
    var worldFromGrip = new Transform3(new Vec3(datum.x, datum.y, datum.z), frameRotation(datum));
    var worldFromTcp = new Transform3(new Vec3(contact.x, contact.y, contact.z), frameRotation(contact));
    var gripFromTcp = worldFromGrip.inverse().compose(worldFromTcp);
    var z = grip.localFrame(source).plane.normal, wallFromGrip = wallGripFrame(source, grip);
    function observedTarget():Transform3 return stock.sheet.wallFrame(grip.wall).compose(wallFromGrip).compose(gripFromTcp);
    var operation = new processkit.skill.Regrip(() -> {
      captureHeldTransform(channel);
      var place = handlingRunner(step, channel);
      place.configuration = configurationFor(step);
      return HandlePart.place(place, localization, () -> placeContact(support, step.yaw, channel, step.toolRotation),
        tool.sensor, graspThreshold(tool), handlingOrientation(step, channel), handlingApproach(step, channel));
    }, () -> {
      // The reference identifies the stock; the new contact comes from its current material wall, not that old connector.
      heldParts.set(channel, reference);
      var pick = handlingRunner(step, channel).withPickupLift(new Vec3(0, 0, 1));
      // The internal joint transfer supersedes this runner's earlier placement setpoints.
      if (job.approach != null) pick.motion.reset();
      pick.configuration = configurationFor(step);
      return HandlePart.pick(pick, localization, () -> observedTarget().translation, tool.sensor, graspThreshold(tool),
        () -> observedTarget().rotation, () -> stock.sheet.wallFrame(grip.wall).rotation.rotate(new Vec3(z.x, z.y, z.z)).normalized());
    }, () -> {
      forgetHeld(channel);
    }, () -> {
      carryingTools.set(channel, true); captureHeldTransform(channel);
    }, job.approach == null ? null : () -> viaMove({kind: "moveVia", at: tool.contact,
      poses: job.approach}));
    lastRegrip = operation;
    return operation;
  }

  /** Explicit tool rotations need accurate seating, including on thin stock. */
  function orientedHandlingTool(channel:String):Bool {
    for (step in mission.steps)
      if ((step.toolRotation != null || step.kind == "regrip") && (step.tool == null || step.tool == channel)) return true;
    return false;
  }

  static function suctionPickupDepth(tool:SceneArtifactRobotTool):Float {
    var model = tool.suction;
    if (model == null) throw 'Suction tool "${tool.channel}" has no pickup penetration assumption';
    return model.pickupPressDepthMetres;
  }

  static function graspThreshold(tool:SceneArtifactRobotTool):Float {
    if (tool.kind == "gripper") return 0.5;
    var model = tool.suction;
    if (model == null) throw 'Suction tool "${tool.channel}" has no grasp pressure assumption';
    return model.graspThresholdKpa;
  }

  function handlingRunner(step:SceneArtifactMissionStep, channel:String):HandlingPlanRunner {
    var active = handlingRunners.get(channel);
    if (active == null) throw 'Handling tool "$channel" has no arm runner';
    var approachDistance = step.approachDistance;
    return approachDistance == null ? active : active.withApproachDistance(approachDistance);
  }

  function acceptRegisteredWork(job:SceneContactWork, registration:processkit.ContactRegistrationRunner):Void {
    if (registration == null || registration.workFrame == null || registration.sequence == null ||
        registration.sequence.result == null)
      throw "Contact registration completed without its accepted pose and source evidence";
    var measured:Transform3 = cast registration.workFrame;
    var envelope = registration.sequence.envelope;
    var measurements = registration.sequence.measurements;
    if (!envelope.containsWorkFrame(measured) || measurements.length != 6)
      throw "Contact registration pose or six typed source observations fall outside the saved uncertainty contract";
    var estimate = localization.state();
    var snapshot = robot.robot.snapshot();
    if (estimate == null || estimate.referenceFrame != FRAME || estimate.bodyFrame != robot.rootLink ||
        estimate.sequence != snapshot.sourceSequence)
      throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
    if (switch estimate.quality { case robotkit.localization.LocalizationQuality.Invalid: true; case _: false; })
      throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
    var covariance = estimate.covariance;
    var planarTrace = covariance.xx + covariance.yy;
    var planarSpread = Math.sqrt(Math.max(0.0,
      (covariance.xx - covariance.yy) * (covariance.xx - covariance.yy) + 4.0 * covariance.xy * covariance.xy));
    var positionThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, 0.5 * (planarTrace + planarSpread)));
    var headingThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, covariance.yawYaw));
    var positionEnvelope = job.translation.length < 2 ? 0.0 : Math.min(job.translation[0], job.translation[1]);
    var headingEnvelope = job.rotation.length < 3 ? 0.0 : job.rotation[2];
    if (positionThreeSigma > positionEnvelope || headingThreeSigma > headingEnvelope)
      throw 'Contact registration map uncertainty exceeds the saved contact envelope: ' +
        '3σ position=${positionThreeSigma} m / ${positionEnvelope} m, ' +
        'heading=${headingThreeSigma} rad / ${headingEnvelope} rad';
    var worldFromRoot = Transform3.fromPose2(estimate.pose);
    registeredWork.set(job.frame, {world: worldFromRoot.compose(measured), rootWork: measured,
      envelope: envelope, measurements: measurements});
  }

  /** Plans absolute mechanical coordinates on the chain ending at the named connector. */
  function jointMove(step:SceneArtifactMissionStep):Skill {
    var at = step.at;
    if (at == null) throw "Joint motion needs a mission frame";
    var context = jointMotionContext(at);
    var q = startingJointPositions(context.motion, context.indices);
    setJointTargets(q, step.joints, context);
    return new MotionProgramSkill(context.motion, new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget(q), new MotionOptions(0, 0, 0, true), Blend.ExactStop)]));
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
        ops.push(MotionOp.MoveJ(MoveTarget.PoseTarget(Pose3.fromArrays(pose.position, pose.rotation), FRAME, null),
          new MotionOptions(0, 0, 0, true), Blend.ExactStop));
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
    if (cached != null && (Int64.compare(cached.motion.compiler.limits.modelRevision, revision.modelRevision) != 0 ||
        Int64.compare(cached.motion.compiler.limits.calibrationRevision, revision.calibrationRevision) != 0)) {
      if (cached.motion.shutdownPlanning() != 0)
        throw 'Joint-motion planner "$name" did not stop before updating its reference';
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
      var compiler = new ProgramCompiler(new ManipulatorKinematics(arm, 1e-8), limits, FRAME,
        velocities, accelerations, jerks,
        StartTolerances.uniform(count, 0.005, 0.02, 0.2));
      motion = new ManipulatorMotion(robot.robot, compiler,
        channel -> cellInput == null ? null : cellInput(channel), () -> robot.runtime.pollEvents(), indices);
      cached = {motion: motion, space: null};
      jointMotions.set(name, cached);
    }
    if (cached == null) throw "Joint-motion cache was not created";
    if (motion.shutdownPlanning() != 0)
      throw 'Joint-motion planner "$name" did not stop before replacing its collision world';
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

  function setJointTargets(q:Array<Float>, targets:Array<materia.project.SceneArtifact.SceneArtifactJointTarget>,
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
        var scale = Std.string(authored[0].type) == "prismatic" ? metres : 1.0;
        var requested = target.position - placement.joint(target.joint) * scale;
        var limits = context.arm.group.limitsOf(i);
        if (limits.lower < limits.upper) {
          // Converting an authored absolute coordinate through its assembly
          // offset can put an exact stop target one ULP outside the model range.
          // Snap only that floating-point residue; reject any real overtravel.
          var tolerance = 1e-12 * Math.max(1.0,
            Math.max(Math.abs(limits.lower), Math.abs(limits.upper)));
          if (requested < limits.lower) {
            if (limits.lower - requested > tolerance)
              throw 'Joint "${target.joint}" target $requested is below its limit ${limits.lower}';
            requested = limits.lower;
          } else if (requested > limits.upper) {
            if (requested - limits.upper > tolerance)
              throw 'Joint "${target.joint}" target $requested is above its limit ${limits.upper}';
            requested = limits.upper;
          }
        }
        q[i] = requested;
        found = true;
      }
      if (!found) throw 'Joint "${target.joint}" is outside the selected mission chain';
    }
  }

  function missionMotionPlanner(arm:Manipulator, reference:Array<Float>, snapshot:CellCollisionSnapshot,
      ?escape:{screw:String, link:String, contacts:Array<String>}, ?contactScrew:String):{planner:MotionPlanner, space:ManipulatorPlannerSpace} {
    var scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    var members = weldingMembers();
    if (members.length > 0)
      processkit.ToolWorkCollisionPolicy.apply(scene, scene.memberObjects(members), processkit.WeldPathPlanner.AIR_MARGIN,
        processkit.WeldPathPlanner.AIR_MARGIN, CollisionClearance.CONTACT_MARGIN);
    var screwConnections = fasteningCollisionConnections();
    if (screwConnections.length > 0 || contactScrew != null) {
      var bitMember:Null<String> = null;
      if (contactScrew != null) {
        var driverTools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
        if (driverTools.length != 1 || driverTools[0].screwdriver == null)
          throw 'Fastening collision for "$contactScrew" needs exactly one screwdriver with CAD bit identity';
        bitMember = driverTools[0].screwdriver.bitMember;
      }
      processkit.screwdriving.ScrewCollisionPolicy.apply(scene, screwConnections, contactScrew, bitMember,
        CollisionClearance.MARGIN);
    }
    for (channel in carryingTools.keys()) if (carryingTools.get(channel) == true) {
      var held = heldParts.get(channel), tool = handlingTools.get(channel);
      if (held == null || tool == null) throw "Confirmed payload lost its named tool or workpiece";
      var gripper = tool.gripper;
      if (tool.kind == "gripper" && gripper == null) throw "Held stock lost its typed gripper contact members";
      var cups = tool.suctionContacts;
      if (tool.kind == "suction" && (cups == null || cups.length == 0))
        throw "Held stock lost its typed suction contacts";
      var contacts = gripper == null ? [for (cup in cups) cup.occurrence] : gripper.padMembers;
      var pads = scene.contacts(contacts);
      for (name in scene.contacts([held.occurrence]))
        scene.payload(name, pads, CollisionPairRule.Allow, CollisionPairStatus.ProcessContact, 0.0);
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
      var spindleObjects = [for (i in 0...scene.description.objects.length)
        if (scene.description.objects[i].body >= 0 && scene.bodies.carrier(scene.description.objects[i].body) == modelLink) i];
      var screwObjects = [for (name in scene.contacts([escape.screw])) scene.object(name)];
      if (spindleObjects.length == 0) throw 'Lost-screw escape has no collision geometry on spindle link "${escape.link}"';
      if (screwObjects.length == 0) throw 'Lost-screw escape has no observed geometry for screw "${escape.screw}"';

      // The transition may start with the loose screw inside the usual margin.
      // Measure only the identified screw/spindle pairs and retain half of each
      // positive gap, capped at the normal contact margin.
      var pairs:Array<collisionkit.CollisionPair> = [];
      var pairIndices:Array<{first:Int, second:Int}> = [];
      var pairKeys = new Map<String, Bool>();
      function addPairs(objects:Array<Int>):Void {
        for (first in spindleObjects) for (second in objects) {
          if (first == second || scene.description.objects[first].body == scene.description.objects[second].body) continue;
          var a = first, b = second;
          if (a > b) { var swap = a; a = b; b = swap; }
          var key = '$a\n$b';
          if (pairKeys.exists(key)) continue;
          pairKeys.set(key, true);
          pairIndices.push({first:a,second:b});
          var firstObject = scene.description.objects[a], secondObject = scene.description.objects[b];
          pairs.push(new collisionkit.CollisionPair(build.objects[a], build.objects[b],
            build.bodies[firstObject.body], build.bodies[secondObject.body]));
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
        if (i < screwPairCount && distances[i].distance > 0)
          margin = Math.min(margin, distances[i].distance / 2);
        escapeMargins.push({first:build.objects[pair.first],second:build.objects[pair.second],margin:margin,
          air:scene.description.marginBetweenObjects(pair.first,pair.second),
          contact:scene.description.marginBetweenObjects(pair.first,pair.second,true)});
      }
      collisionSpace.depthLimit = 20;
      planner = new ScrewEscapePlanner(space, space, new ManipulatorKinematics(arm,1e-8), world, escapeMargins);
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
      result.push({screw:screw, member:member});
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

  function writeMissionOutput(name:String, value:Bool):Void {
    var writer = cellOutput;
    if (writer == null) throw "Signal mission step has no cell output bus";
    writer(name, value);
    if (value) missionOutputs.set(name, true) else missionOutputs.remove(name);
  }

  /** Read a controller-to-controller wire first, then this robot's local field sensors. */
  function missionInput(name:String):Null<EventValue> {
    var read = cellInput;
    if (read != null) {
      var value = read(name);
      if (value != null) return value;
    }
    var sensors = robot.runtime.snapshot().sensors;
    for (index in 0...sensors.length) {
      var frame = sensors.get(index);
      if (frame.sensorId == name && frame.values.length > 0) {
        var value = frame.values.get(0);
        return EventValue.Digital(value >= 0.5);
      }
    }
    return null;
  }

  function deenergizeMissionOutputs():Void {
    var writer = cellOutput;
    if (writer == null) { missionOutputs = new Map<String, Bool>(); return; }
    for (name in missionOutputs.keys()) try writer(name, false) catch (_:Dynamic) {}
    missionOutputs = new Map<String, Bool>();
  }

  /** Plan the mobile welding stow from measured joints against the live work and deposited bead geometry. */
  function stow():Skill {
    var torches = [for (tool in ownTools) if (tool.kind == "torch") tool];
    if (torches.length != 1) throw 'A welding stow needs one torch, the robot has ${torches.length}';
    var tool = torches[0];
    var arm = toolArm(tool);
    var metal = [for (step in mission.steps) if (step.kind == "weld") cast(step.weld, SceneArtifactWeld).metal];
    var planned = weldClearance(arm, tool.contact.occurrence, metal);
    clearance = planned;
    var planning = WeldingPlanRunner.planning(arm, weldAcceleration, planned);
    var indices = arm.jointIndices();
    var observed = robot.robot.snapshot().positions;
    var from = [for (index in indices) observed.get(index)];
    // CadBridge bakes the assembly's authored home joints into the model; zero is its CAD ready posture.
    var ready = [for (_ in indices) 0.0];
    var program = WeldStowPlanner.plan(arm, planning.compiler, planned, from, ready);
    var motion = new ManipulatorMotion(robot.robot, planning.compiler, (_) -> null,
      () -> robot.runtime.pollEvents(), indices);
    return new MotionProgramSkill(motion, program);
  }

  /** Builds one weld pass using the shared welding runner. */
  function weldPassSkill(weld:SceneArtifactWeld, pass:materia.project.SceneArtifact.SceneArtifactWeldPass,?configuration:motionkit.kinematics.SixAxisConfiguration):Skill {
    var factory = newWelding;
    if (factory == null) throw "Weld mission has no welding runner";
    welding = factory();
    var active:Null<WeldingPlanRunner> = welding;
    var sensor = weldSensor;
    if (active == null || sensor == null) throw "Weld mission has no active welding runner or sensor";
    active.configuration = configuration;
    if (requiresRegistration(weld)) {
      if (wheels == null) throw "Registered welding has no wheel pose estimate";
      return new WeldSeam(active, localization, () -> weldPlan(weld, pass), sensor);
    }
    return new WeldSeam(active, localization, () -> weldPlan(weld, pass), sensor);
  }

  function requiresRegistration(weld:SceneArtifactWeld):Bool {
    for (step in mission.steps) if (step.kind == "findWork" && step.contactWork != null && step.contactWork.frame == weld.frame) return true;
    return false;
  }

  function requiresScrewRegistration(job:SceneScrew):Bool {
    for (step in mission.steps) if (step.kind == "findWork" && step.contactWork != null && step.contactWork.frame == job.frame) return true;
    return false;
  }

  /** The world pose of a weld's reference member now, or the world's own when the weld names none. */
  function referenceFrame(weld:SceneArtifactWeld):Transform3 {
    if (weld.frame == null || weld.frame == "") return Transform3.identity();
    if (requiresRegistration(weld)) {
      var evidence = registeredWork.get(weld.frame);
      if (evidence == null) throw "Weld work has no accepted map-frame registration at this station";
      return evidence.world;
    }
    var live = assemblyParts.get("project:" + weld.frame).pose();
    return new Transform3(new Vec3(live.position[0], live.position[1], live.position[2]),
      new Quat(live.rotation[0], live.rotation[1], live.rotation[2], live.rotation[3]));
  }

  /**
   * The weld a mission step describes, as a plan in the map frame (the world). Its path is given relative to the
   * workpiece's reference member, and that member is found where it stands when the step starts, as a pick finds its part,
   * so the weld follows a workpiece that is not where it was designed. A weld with no frame is in the assembly as designed.
   */
  function weldPlan(weld:SceneArtifactWeld, pass:materia.project.SceneArtifact.SceneArtifactWeldPass):WeldPlan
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
    var latest:Int64 = cast sequence;
    var before = scanned;
    if (before != null && Int64.compare(before, latest) == 0) return sensed;
    scanned = latest;
    sensed = reading.observeRobotSnapshot(snapshot, robot.model, robot.blueprint, robot.rootLink, robot.robot.streams().latestFrames());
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
    if (map == null || driver == null || base == null || base.footprint == null) return null;
    var path = driver.activePath;
    var estimate = wheels == null ? null : wheels.state();
    var outline:Array<Pose2> = [];
    if (estimate != null) {
      var footprint:robotkit.mobile.Footprint = cast base.footprint;
      outline = [for (corner in footprint.vertices()) estimate.pose.compose(new Pose2(corner.x, corner.y))];
    }
    return {route: path == null ? [] : path.poses(), costmap: map, obstacles: map.dynamicLayer(),
      odometry: estimate == null ? null : estimate.pose, outline: outline,
      guard: guard == null ? MotionGuardState.Clear : guard.state};
  }

  /** What the navigator is doing about the current goal. */
  public function navigating():String return navigator == null ? "idle" : Std.string(navigator.status);

  /** How many times the navigator has replanned the current goal. */
  public function replans():Int return navigator == null ? 0 : navigator.replanCount;

  /** The current energy-transfer phase, for the mission view and bounded execution diagnostics. */
  public function energyTransferPhase():String return switch energyStage {
    case NoEnergyTransfer: "idle";
    case StowingForDock: "stowing-for-dock";
    case ToChargingDock: "to-dock";
    case SettlingAtDock: "settling-at-dock";
    case ChargingAtDock: "charging";
    case ReturningFromDock: "returning-from-dock";
    case SettlingAtStation: "settling-at-station";
  };

  /** Where the grasp connector `at` of a free part is now, in metres. */
  function graspPoint(at:SceneArtifactPlace, channel:String):Vec3 {
    if (gripperTools.exists(channel)) {
      var selected = findGrasp(at, channel);
      currentGrasps.set(channel, selected);
      var frame = partFrame(at.occurrence);
      var point = AssemblyFrames.transformPoint(frame, selected.contact.x / 1000,
        selected.contact.y / 1000, selected.contact.z / 1000);
      return new Vec3(point.x, point.y, point.z);
    }
    var frame = partFrame(at.occurrence);
    var local = connectorFrame(at);
    var point = AssemblyFrames.transformPoint(frame, local.x * metres, local.y * metres, local.z * metres);
    return new Vec3(point.x, point.y, point.z);
  }

  /**
   * Where the tool's contact must be to set the held part down on the seat `at`: the seat, offset by
   * where the tool's contact now stands from the part's origin, which rests on the seat. Both are read
   * as they are, so a grip a little off the grasp point still sets the part down where it belongs.
   */
  function placeContact(at:SceneArtifactPlace, ?yaw:Float, channel:String, ?targetToolRotation:Array<Float>):Vec3 {
    var held = heldParts.get(channel);
    if (held == null) throw "Nothing was picked to place";
    var seat = liveConnectorFrame(at);
    if (targetToolRotation != null) {
      var offset = heldToolOffsets.get(channel), relative = heldToolRotations.get(channel);
      if (offset == null || relative == null) throw "Oriented placement has no measured grasp transform";
      var desired = rootRotation(new Quat(targetToolRotation[0], targetToolRotation[1], targetToolRotation[2], targetToolRotation[3]));
      var shifted = desired.multiply(relative.conjugate()).rotate(offset);
      return new Vec3(seat.x + shifted.x, seat.y + shifted.y, seat.z + shifted.z);
    }
    if (gripperTools.exists(channel)) {
      var offset = heldToolOffsets.get(channel);
      if (offset == null) throw "The gripper has no measured tool-to-part transform";
      var rotation = placementRotation(at.occurrence, yaw);
      var shifted = rotation.rotate(offset);
      return new Vec3(seat.x + shifted.x, seat.y + shifted.y, seat.z + shifted.z);
    }
    var origin = partFrame(held.occurrence);
    var tool = toolContact(channel);
    var offset = new Vec3(tool.x - origin.x, tool.y - origin.y, tool.z - origin.z);
    if (yaw != null) offset = yawRotation(yaw - frameYaw(origin)).rotate(offset);
    return new Vec3(seat.x + offset.x, seat.y + offset.y, seat.z + offset.z);
  }

  static function frameYaw(frame:AssemblyFrame):Float {
    var x = new Quat(frame.qx, frame.qy, frame.qz, frame.qw).rotate(new Vec3(1, 0, 0));
    return Math.atan2(x.y, x.x);
  }

  static function yawRotation(yaw:Float):Quat return Quat.fromAxisAngle(new Vec3(0, 0, 1), yaw);

  /** The target tool roll is absolute; a held part carries the roll used when it was grasped. */
  function toolYawDelta(channel:String, targetYaw:Null<Float>):Float {
    if (targetYaw == null) return 0.0;
    var pickedYaw = heldToolYaws.get(channel);
    return targetYaw - (pickedYaw == null ? 0.0 : pickedYaw);
  }

  /** Fix the part's heading while preserving the tool-to-part grasp rotation. */
  function rootRotation(local:Quat):Quat {
    var state = localization.state();
    if (state == null) throw "Handling orientation needs a localized robot root";
    return Transform3.fromPose2(state.pose).rotation.multiply(local);
  }

  function handlingOrientation(step:SceneArtifactMissionStep, channel:String):Null<Void -> Quat> {
    var explicit = step.toolRotation;
    if (explicit != null) {
      var configured = explicit.copy();
      return () -> rootRotation(new Quat(configured[0], configured[1], configured[2], configured[3]));
    }
    if (gripperTools.exists(channel)) {
      if (step.kind == "pick") return () -> {
        var selected = currentGrasps.get(channel);
        var at = step.at;
        if (selected == null || at == null) throw "Gripper grasp frame was not derived before motion";
        var frame = partFrame(at.occurrence);
        var part = frameRotation(frame);
        heldToolRotations.set(channel, selected.toolRotation);
        heldApproaches.set(channel, selected.approachAxis);
        var targetYaw = step.toolYaw;
        if (targetYaw == null) {
          heldToolYaws.remove(channel);
          return part.multiply(selected.toolRotation);
        }
        heldToolYaws.set(channel, targetYaw);
        return yawRotation(targetYaw).multiply(part.multiply(selected.toolRotation));
      };
      if (step.kind == "place") return () -> {
        var at = step.at;
        var relative = heldToolRotations.get(channel);
        if (at == null || relative == null) throw "Gripper place has no measured grasp orientation";
        var placed = placementRotation(at.occurrence, step.yaw).multiply(relative);
        var correction = toolYawDelta(channel, step.toolYaw);
        return correction == 0.0 ? placed : yawRotation(correction).multiply(placed);
      };
      return null;
    }
    var yaw = step.yaw;
    var toolYaw = step.toolYaw;
    if (yaw == null && toolYaw == null) return null;
    return () -> {
      if (step.kind == "pick") {
        var runner = handlingRunner(step, channel);
        var home = runner.homePose;
        var state = localization.state();
        if (state == null) throw "Handling orientation needs a localized base";
        var worldHome = Transform3.fromPose2(state.pose).rotation.multiply(
          new Quat(home.qx, home.qy, home.qz, home.qw));
        var at = step.at;
        if (at == null) throw "Pick needs a mission frame";
        var target = yaw == null ? worldHome
          : yawRotation(yaw - frameYaw(partFrame(at.occurrence))).multiply(worldHome);
        if (toolYaw == null) {
          heldToolYaws.remove(channel);
          return target;
        }
        heldToolYaws.set(channel, toolYaw);
        return yawRotation(toolYaw).multiply(target);
      }
      var held = heldParts.get(channel);
      var kinematics = toolKinematics.get(channel);
      if (held == null || kinematics == null) throw "A heading-constrained place needs a held part and tool";
      var tip = kinematics.tip;
      var link = simulation.linkPose(robotIndex, kinematics.link);
      var rotation = new Quat(link.rotation[0], link.rotation[1], link.rotation[2], link.rotation[3])
        .multiply(new Quat(tip.qx, tip.qy, tip.qz, tip.qw));
      var target = yaw == null ? rotation
        : yawRotation(yaw - frameYaw(partFrame(held.occurrence))).multiply(rotation);
      if (toolYaw == null) return target;
      var correction = toolYawDelta(channel, toolYaw);
      return correction == 0.0 ? target : yawRotation(correction).multiply(target);
    };
  }

  /** The world-space direction away from the grasp surface, used for approach and retract. */
  function handlingApproach(step:SceneArtifactMissionStep, channel:String):Null<Void -> Vec3> {
    var explicit = step.approachAxis;
    if (explicit != null) {
      var configured = explicit.copy();
      return () -> rootRotation(Quat.identity()).rotate(new Vec3(configured[0], configured[1], configured[2])).normalized();
    }
    if (!gripperTools.exists(channel)) return null;
    if (step.kind == "pick") return () -> {
      var selected = currentGrasps.get(channel);
      var at = step.at;
      if (selected == null || at == null) throw "Gripper approach was not derived before motion";
      return frameRotation(partFrame(at.occurrence)).rotate(selected.approachAxis).normalized();
    };
    if (step.kind == "place") return () -> {
      var at = step.at;
      var approach = heldApproaches.get(channel);
      if (at == null || approach == null) throw "Gripper place has no grasp approach frame";
      var result = placementRotation(at.occurrence, step.yaw).rotate(approach);
      var correction = toolYawDelta(channel, step.toolYaw);
      if (correction != 0.0) result = yawRotation(correction).rotate(result);
      return result.normalized();
    };
    return null;
  }

  function findGrasp(at:SceneArtifactPlace, channel:String):GraspFrame {
    var tool = gripperTools.get(channel);
    if (tool == null) throw "Mission gripper has no physical jaw limits";
    var limit = tool.gripper;
    if (limit == null) throw "Mission gripper has no physical jaw limits";
    var definitionId = definitionOf(at.occurrence);
    var measuredFaces = project.assemblyPlanarFacesFor(definitionId);
    var physical = project.projectPhysical;
    if (measuredFaces == null || physical == null)
      throw 'Part "${at.occurrence}" has no saved planar-face and collision-hull data for grasp planning';
    var parts = [for (part in physical.parts) if (part.id == definitionId) part];
    if (parts.length != 1)
      throw 'Part "${at.occurrence}" has no usable convex hull for grasp planning';
    var vertices = parts[0].collisionHull;
    if (vertices == null || vertices.length < 12 || vertices.length % 3 != 0)
      throw 'Part "${at.occurrence}" has no usable convex hull for grasp planning';
    var millimetresPerUnit = metres * 1000;
    var faces:Array<GraspPlane> = [for (face in measuredFaces) {
      origin: new Vec3(face.origin.x * millimetresPerUnit, face.origin.y * millimetresPerUnit,
        face.origin.z * millimetresPerUnit),
      normal: new Vec3(face.normal.x, face.normal.y, face.normal.z)
    }];
    var hull:Array<Vec3> = [];
    for (index in 0...Std.int(vertices.length / 3))
      hull.push(new Vec3(vertices[index * 3] * millimetresPerUnit,
        vertices[index * 3 + 1] * millimetresPerUnit, vertices[index * 3 + 2] * millimetresPerUnit));
    var connector = connectorFrame(at);
    // Face connectors define their outward normal on local +Y (ConnectorRole.Face),
    // including the top face's +Z normal. +Z is the gripper finger insertion axis.
    var approach = AssemblyFrames.transformVector(connector, 0, 1, 0);
    return Grasp.find(faces, hull, new Vec3(approach.x, approach.y, approach.z),
      limit.minimumPartWidthMm, limit.nominalPartWidthMm, limit.maximumPartWidthMm, limit.fingerLengthMm);
  }

  function forgetHeld(channel:String):Void {
    carryingTools.remove(channel); heldParts.remove(channel); currentGrasps.remove(channel);
    heldToolOffsets.remove(channel); heldToolRotations.remove(channel); heldApproaches.remove(channel);
  }

  function captureHeldTransform(channel:String):Void {
    var at = heldParts.get(channel);
    if (at == null) throw "Handling tool picked a part without a grasp occurrence";
    var part = partFrame(at.occurrence);
    var rotation = frameRotation(part);
    var origin = new Vec3(part.x, part.y, part.z);
    heldToolOffsets.set(channel, rotation.conjugate().rotate(toolContact(channel).sub(origin)));
    heldToolRotations.set(channel, rotation.conjugate().multiply(toolRotation(channel)));
  }

  function toolRotation(channel:String):Quat {
    var kinematics = toolKinematics.get(channel);
    if (kinematics == null) throw 'The mission has no tool frame for "$channel"';
    var tip = kinematics.tip;
    var link = simulation.linkPose(robotIndex, kinematics.link);
    return new Quat(link.rotation[0], link.rotation[1], link.rotation[2], link.rotation[3])
      .multiply(new Quat(tip.qx, tip.qy, tip.qz, tip.qw));
  }

  function placementRotation(occurrence:String, ?yaw:Float):Quat {
    var pose = partFrame(occurrence);
    var result = frameRotation(pose);
    return yaw == null ? result : yawRotation(yaw - frameYaw(pose)).multiply(result);
  }

  static function frameRotation(frame:AssemblyFrame):Quat
    return new Quat(frame.qx, frame.qy, frame.qz, frame.qw);

  /** Where the tool's contact is now, in metres. */
  function toolContact(channel:String):Vec3 {
    var kinematics = toolKinematics.get(channel);
    if (kinematics == null) throw 'The mission has no tool frame for "$channel"';
    var tip = kinematics.tip;
    var link = simulation.linkPose(robotIndex, kinematics.link);
    var at:AssemblyFrame = {x: link.position[0], y: link.position[1], z: link.position[2],
      qx: link.rotation[0], qy: link.rotation[1], qz: link.rotation[2], qw: link.rotation[3]};
    var point = AssemblyFrames.transformPoint(at, tip.x, tip.y, tip.z);
    return new Vec3(point.x, point.y, point.z);
  }

  /** A CAD occurrence's live origin in metres, resolved across controller owners and free bodies. */
  function partFrame(occurrence:String):AssemblyFrame {
    var pose = assemblyParts.get("project:" + occurrence).pose();
    return {x: pose.position[0], y: pose.position[1], z: pose.position[2],
      qx: pose.rotation[0], qy: pose.rotation[1], qz: pose.rotation[2], qw: pose.rotation[3]};
  }

  /** The named station follows its actual carrier; only connector translations need CAD-unit conversion. */
  function liveConnectorFrame(at:SceneArtifactPlace):AssemblyFrame {
    var connector = connectorFrame(at);
    return AssemblyFrames.compose(partFrame(at.occurrence), {x: connector.x * metres,
      y: connector.y * metres, z: connector.z * metres,
      qx: connector.qx, qy: connector.qy, qz: connector.qz, qw: connector.qw});
  }

  /** The connector named by `at`, in its occurrence's frame and CAD units. */
  function connectorFrame(at:SceneArtifactPlace):AssemblyFrame {
    var flat = assembly;
    if (flat == null) throw "The mission has no assembly";
    return AssemblyRobot.connectorFrame(flat, at);
  }

  function definitionOf(occurrence:String):String {
    var flat = assembly;
    if (flat == null) throw "The mission has no assembly";
    for (item in flat.occurrences) if (item.id == occurrence) return item.definition;
    throw 'The assembly has no occurrence "$occurrence"';
  }

  static function floorPose(step:SceneArtifactMissionStep):Pose2 {
    var pose = step.pose;
    if (pose == null) throw 'Mission step "${step.kind}" needs a pose';
    return new Pose2(pose.x, pose.y, pose.yaw);
  }
}

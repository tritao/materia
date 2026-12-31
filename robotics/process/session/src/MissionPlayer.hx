package materia.process.session;

import materia.sim.runtime.SessionAssemblyPlacement;
import materia.sim.runtime.SessionBuildContext;
import materia.sim.runtime.SessionMember;
import RobotKitRuntime;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cnc.controller.RobotCellAlarm;
import materia.cnc.controller.RobotInterfaceChannels;
import materia.motion.event.EventValue;
import materia.motion.robot.JointMotionPolicy;
import materia.motion.robot.MotionSystem;
import materia.process.WeldingArtifact;
import materia.process.screwdriving.FasteningRunReport;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.process.screwdriving.ScrewdrivingRunner.TighteningResult;
import materia.process.screwdriving.simulation.SimulatedScrewdriver;
import materia.process.session.MissionCellServices.MissionPower;
import materia.process.session.MissionHandling.HandlingToolKinematics;
import materia.process.session.MissionPerception.LookSkill;
import materia.process.session.MissionPerception.PerceptionFailure;
import materia.process.session.MissionPerception.SolveCameraSkill;
import materia.process.session.MissionRegistration.RegisteredWorkEvidence;
import materia.process.session.MissionStatus.MissionPresentation;
import materia.process.session.MissionStepSkills.MissionSignalSkill;
import materia.process.session.MissionStepSkills.MissionTimedSkill;
import materia.process.session.MissionStepSkills.MissionWaitSkill;
import materia.sim.runtime.SessionCapabilities.SessionRetry;
import materia.sim.runtime.SessionCapabilities.SessionRunState;
import materia.sim.runtime.SessionCapabilities.SessionTraceStatus;
import materia.sim.runtime.SessionCapabilities.SessionVirtualDeviceWait;
import materia.process.session.SimulatedTools.GripObject;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneContactRegistration.SceneContactWork;
import materia.robot.autonomy.skill.GoTo;
import materia.robot.autonomy.skill.HandlePart;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.Localization;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.Manipulator;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.MotionGuard;
import materia.robot.navigation.MotionGuardState;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.OccupancyGrid2;
import materia.robot.perception.Obstacle;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationTruthLocalization;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import materia.spatial.Pose2;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import std.thread.Guarded;

/** A box held where it stands: centre, half extents and heading, in metres and radians. */
typedef FloorObstacle = materia.robot.navigation.FloorMap.FloorBox;

/**
 * What a view of the running mission draws, all in the map frame and metres: the route being followed,
 * the costmap it plans on (with the obstacles the lidar adds to it), the pose the wheel odometry
 * believes, and what the safety guard is doing.
 */
typedef MissionOverlay = {
  var route:Array<Pose2>;
  var costmap:Null<Costmap2>;
  var obstacles:ReadonlyArray<Obstacle>;
  /** Where wheel odometry puts the robot, and the outline of its footprint, counter-clockwise. */
  var odometry:Null<Pose2>;
  var outline:Array<Pose2>;
  var guard:MotionGuardState;
}

typedef MissionProgress = {
  final phase:String;
  final stepIndex:Int;
  final completedInLoop:Int;
  final loop:Int;
  final failure:Null<String>;
}

/** Simulation, cell robots, environment geometry and services for `MissionPlayer`. */
typedef MissionPlayerCell = {
  simulation:Simulation,
  robotIndex:Int,
  timestep:Float,
  obstacles:Array<FloorObstacle>,
  objects:Array<GripObject>,
  project:SessionBuildContext,
  cellRobots:Array<AssemblyRobot>,
  services:MissionCellServices
};

/** Optional cell signals, process devices, motion policy and adapters for `MissionPlayer`. */
typedef MissionPlayerOptions = {
  ?cellInput:(String) -> Null<EventValue>,
  ?cellOutput:(String, Bool) -> Void,
  ?cellValueOutput:(String, EventValue) -> Void,
  ?jointMotionPolicy:JointMotionPolicy,
  ?weldAcceleration:Float,
  ?energyPower:MissionPower,
  ?screwdrivers:Array<SimulatedScrewdriver>,
  ?screwFeeders:Array<SimulatedScrewFeeder>,
  ?blowFeeds:Array<SimulatedBlowFeed>,
  ?partCarriers:Map<String, SimulationAssemblyParts.SimulationPartCarrier>,
  ?bendingAdapter:MissionBending.MissionBendingAdapter
};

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
 *
 * In background playback a worker thread runs the mission, so its fields are plain and belong to that thread. Views
 * follow `presentation`: each tick leaves an immutable `MissionStatus`, which `present` shows on the UI thread.
 */
class MissionPlayer implements SessionMember implements SessionTraceStatus implements SessionRetry implements SessionRunState implements SessionVirtualDeviceWait {
  public function failedRobot():Null<String> return failure == null ? null : robot.robot.id();

  /** Map cells, in metres: fine enough that a wall a tenth of a metre thick covers whole cells. */
  public static inline final RESOLUTION:Float = materia.robot.navigation.FloorMap.DEFAULT_RESOLUTION;
  /** Room left round the obstacles' extent so the robot's own place is always on the map. */
  public static inline final MARGIN:Float = materia.robot.navigation.FloorMap.DEFAULT_MARGIN;
  /** Boxes this far above the floor or higher pass over the robot. */
  public static inline final CLEARANCE:Float = materia.robot.navigation.FloorMap.DEFAULT_CLEARANCE;
  public static inline final FRAME:String = "map";
  /** How close a `goTo` stands to its pose, in metres and radians. */
  public static inline final POSITION_TOLERANCE:Float = 0.05;
  public static inline final HEADING_TOLERANCE:Float = 0.05;
  /** Assumed acceleration only for arm joints whose drive model supplies no cap, rad/s². */
  public static inline final ARM_ACCELERATION:Float = 2.0;
  /** A lidar return this close (m) to a mapped cell belongs to the map: it is the room, not an obstacle. */
  public static inline final MAP_TOLERANCE:Float = 0.1;
  /** Radius (m) of the disk a lidar return stands for: a scan samples the face of what it sees. */
  public static inline final SCAN_RADIUS:Float = 0.08;
  /** The guard's reaction time (s), the clearance (m) it stops at, and the further distance (m) over which it slows. */
  public static inline final GUARD_REACTION:Float = 0.2;
  public static inline final GUARD_MARGIN:Float = 0.1;
  public static inline final GUARD_SLOWDOWN:Float = 0.5;
  /** An obstacle the lidar has lost sight of stays on the map this long (s), unless a scan sees through its place. */
  public static inline final MEMORY_SECONDS:Float = 20.0;

  /** The navigation map, when the mission drives. */
  public final costmap:Null<Costmap2>;
  public final assemblyParts:SimulationAssemblyParts;
  /** The boxes the map was drawn from: those standing in the robot's way. */
  public final obstacles:Array<FloorObstacle>;
  /** The software guard that slows and stops the base for what the lidar sees, when the robot has a lidar. */
  public final guard:Null<MotionGuard>;
  /** What the lidar found beyond the map in its latest scan, in the map frame. */
  public private(set) var sensed:PerceptionSnapshot = PerceptionSnapshot();
  /** The step running now. */
  public private(set) var stepIndex:Int = 0;
  /** Steps finished since the session started. */
  public private(set) var completed:Int = 0;
  /** Measured results from the named fastenings, including a failed pickup. */
  public final screwResults:Array<TighteningResult>;
  public final screwRuns:Array<FasteningRunReport>;
  /** Why the mission stopped, or null while it runs. */
  public private(set) var failure:Null<String> = null;
  /** Stable alarm code for the operator panel and recovery decision. */
  public private(set) var alarmCode:Null<RobotCellAlarm> = null;
  /** The pick or place skill of the current step, which knows whether a grasp went unconfirmed. */
  var activeHandle:Null<HandlePart> = null;
  /** The running camera step, whose failure names its alarm. */
  var activeLook:Null<Skill> = null;
  /** Every step is done and the mission does not loop: nothing more to run until a reset. */
  public private(set) var finished:Bool = false;

  /** The mission's status as the UI thread last presented it. */
  public final presentation:MissionPresentation;
  /** The latest tick's status, handed from the thread that runs the mission to the one that presents it. */
  final status:Guarded<MissionStatus>;

  final startup:MissionHoming;
  /** The robot's homing sequence, or null when it has no home switches. */
  var homing:Null<MotionSystem> {
    get return startup.system;
  }
  public private(set) var homingSeconds:Float = 0.0;
  var runner = SkillRunner();
  final collision:MissionCollision;
  final jointMotions:MissionJointMotions;
  final drive:MissionNavigation;
  final fastening:MissionFastening;
  final registration:MissionRegistration;
  /** The screwdriver's arm, and the runner of its current or last attempt. */
  var screwArm:Null<Manipulator> {
    get return fastening.screwArm;
  }
  var screwing:Null<ScrewdrivingRunner> {
    get return fastening.screwing;
  }
  /** Work frames accepted by contact at this station. */
  var registeredWork:Map<String, RegisteredWorkEvidence> {
    get return registration.work;
  }
  /** The screw step an emergency stop interrupted, which a recovery resumes when it can. */
  var interruptedScrewSkill:Null<materia.robot.skill.ResumableSkill> = null;
  /** The robot's handling tools and what they carry. */
  public final handling:MissionHandling;
  /** The robot's press-brake bending and sheet regrip state. */
  public final bending:MissionBending;
  /** Latest physical bend operation, retained for measured process diagnostics. */
  public var lastBend:Null<MissionBending.BendOperation> {
    get return bending.lastBend;
  }
  /** Latest physical regrip operation, retained for release ownership checks. */
  public var lastRegrip:Null<materia.process.skill.Regrip> {
    get return bending.lastRegrip;
  }
  /** What the robot's cameras have seen and how they are calibrated. */
  public final perception:MissionPerception;
  /** The welding torch's channel and where its contact sits, when the mission welds. */
  var torchKinematics:Null<{channel:String, kinematics:HandlingToolKinematics}> = null;
  /** The robot's welding torch, when the mission welds. */
  public final welding:Null<MissionWelding>;
  /** Runtime weld metal in world coordinates, read before each pass is planned. */
  public var depositedWeldHulls:Void->Array<{name:String, vertices:Array<Float>}> = () -> [];
  /** The tools this program's controller carries; other controllers' tools belong to their own programs. */
  final ownTools:Array<SceneArtifactRobotTool>;
  final placement:Null<SessionAssemblyPlacement>;
  /** Map localization shared by navigation and accepted work frames. */
  final localization:Localization;
  /** The robot's wheel odometry, run beside the truth for comparison; seeded from the truth when the mission starts. */
  final wheels:Null<WheelOdometryLocalization>;
  /** The cell's wires as this robot sees them. */
  final signals:MissionCellSignals;
  var failedStepIndex:Int = -1;
  var recoveryPending:Bool = false;
  var operatorStopPending:Bool = false;
  var recoveryPulsePending:Bool = false;
  var recoveryOutputPending:Bool = false;
  var recoveryElapsed:Float = 0.0;
  var recoveryStep:Int = -1;
  /** A mobile welder's dock trips, when the robot has a battery model. */
  public final energy:Null<MissionEnergyTransfer>;
  final simulation:Simulation;
  final robotIndex:Int;
  final timestep:Float;
  final project:SessionBuildContext;

  public function new(public final mission:SceneArtifactMission,
      final robot:AssemblyRobot,
      cell:MissionPlayerCell,
      ?options:MissionPlayerOptions) {
    final weldAcceleration = options?.weldAcceleration ?? ARM_ACCELERATION;
    if (!Math.isFinite(weldAcceleration)
      || weldAcceleration <= 0.0 || weldAcceleration > ARM_ACCELERATION) {
      throw "Invalid welding planning acceleration";
    }
    if (mission.steps.length == 0) throw "A mission needs steps";
    this.simulation = cell.simulation;
    this.robotIndex = cell.robotIndex;
    this.timestep = cell.timestep;
    this.project = cell.project;
    final obstacles = cell.obstacles;
    final objects = cell.objects;
    final services = cell.services;
    final allRobots = cell.cellRobots.copy();
    if (!allRobots.contains(robot)) allRobots.push(robot);
    signals = MissionCellSignals(robot, options?.cellInput, options?.cellOutput, options?.cellValueOutput);
    this.obstacles = standing(obstacles);
    ownTools = [for (tool in project.robotTools()) if (tool.controller == mission.controllerId) tool];
    final driverArm = MissionFastening.missionArm(mission, ownTools, robot);
    assemblyParts = SimulationAssemblyParts(simulation, allRobots, objects, project, options?.partCarriers);
    final physical = project.physical();
    final metres = physical?.metresPerUnit ?? 1.0;
    final definition = project.assemblyDefinition();
    final assembly = definition == null ? null : AssemblyDefinitionFlattener.flattenView(definition);
    placement = project.placement();
    localization = SimulationTruthLocalization(simulation, robotIndex, FRAME, robot.rootLink);
    drive = MissionNavigation(mission.steps, robot, simulation, robotIndex, obstacles, project.robotSensors(),
      localization);
    costmap = drive.costmap;
    guard = drive.guard;
    wheels = drive.wheels;
    final handles = [
      for (step in mission.steps) if (step.kind == "pick" || step.kind == "place" || step.kind == "bend"
        || step.kind == "regrip") step
    ].length > 0;
    final welds = [for (step in mission.steps) if (step.kind == "weld" || step.kind == "stow") step].length > 0;
    final registrations = [for (step in mission.steps) if (step.kind == "findWork") step].length > 0;
    if (handles && (welds || registrations))
      throw "A mission picks and places, or it probes or welds: the robot works with one tool on its arm";
    final suctions = [for (tool in ownTools) if (tool.kind == "suction") tool];
    final grippers = [for (tool in ownTools) if (tool.kind == "gripper") tool];
    final torches = [for (tool in ownTools) if (tool.kind == "torch") tool];
    handling = MissionHandling(handles ? suctions.concat(grippers) : [],
      {
        robot: robot,
        simulation: simulation,
        robotIndex: robotIndex,
        project: project,
        assembly: assembly,
        metres: metres,
        assemblyParts: assemblyParts,
        localization: localization
      },
      tool -> toolArmOf(robot, tool),
      ARM_ACCELERATION,
      channel -> orientedHandlingTool(channel));
    collision = MissionCollision({
      mission: mission,
      robot: robot,
      robotIndex: robotIndex,
      cellRobots: allRobots,
      simulation: simulation,
      objects: objects,
      ownTools: ownTools,
      services: services,
      assemblyParts: assemblyParts,
      handling: handling,
      depositedWeldHulls: () -> depositedWeldHulls()
    });
    jointMotions = MissionJointMotions(robot,
      signals,
      collision,
      options?.jointMotionPolicy ?? JointMotionPolicy.mission(),
      assembly,
      placement,
      metres);
    bending = MissionBending({
      mission: mission,
      robot: robot,
      robotIndex: robotIndex,
      cellRobots: allRobots,
      simulation: simulation,
      timestep: timestep,
      project: project,
      handling: handling,
      localization: localization,
      signals: signals,
      viaMove: jointMotions.viaMove,
      configurationFor: step -> configurationFor(step)
    }, options?.bendingAdapter);
    if (handles && suctions.length + grippers.length == 0)
      throw "A handling mission needs a suction tool or physical gripper";
    final machine = project.machineMotion();
    final printed = machine == null || machine.printedPatterns == null ? [] : machine.printedPatterns;
    perception = MissionPerception(robot, link -> {
      final pose = simulation.linkPose(robotIndex, link);
      Transform3.fromArrays(pose.position, pose.rotation);
    }, handling.designFrame, handling.connectorFrame, handling.partBounds, metres, printed);
    handling.perception = perception;
    if (!welds) welding = null else {
      if (torches.length != 1) throw 'A mission that welds needs one torch, the robot has ${torches.length}';
      final tool = torches[0];
      final carrier = robot.part("project:" + tool.contact.occurrence);
      final tip = robot.toolFrames.get(tool.contact.occurrence);
      if (tip == null) throw 'The robot has no frame for torch "${tool.channel}"';
      final weldKinematics:HandlingToolKinematics = {
        link: carrier.linkIndex,
        tip: AssemblyFrame(tip.position[0], tip.position[1], tip.position[2], tip.rotation[0], tip.rotation[1],
          tip.rotation[2], tip.rotation[3])
      };
      torchKinematics = {channel: tool.channel, kinematics: weldKinematics};
      welding = MissionWelding({
        tool: tool,
        arm: toolArmOf(robot, tool),
        kinematics: weldKinematics,
        acceleration: weldAcceleration
      }, {
        mission: mission,
        robot: robot,
        localization: localization,
        wheels: wheels,
        assemblyParts: assemblyParts,
        project: project,
        rootEstimate: drive.rootEstimate,
        services: services,
        scene: collision.scene
      });
    }
    fastening = MissionFastening(driverArm,
      {
        screwdrivers: options?.screwdrivers?.copy() ?? [],
        screwFeeders: options?.screwFeeders?.copy() ?? [],
        blowFeeds: options?.blowFeeds?.copy() ?? []
      },
      {
        mission: mission,
        robot: robot,
        project: project,
        ownTools: ownTools,
        assemblyParts: assemblyParts,
        localization: localization,
        signals: signals,
        collision: collision,
        jointMotions: jointMotions,
        registeredWork: frame -> registeredWork.get(frame)
      });
    screwResults = fastening.results;
    screwRuns = fastening.runs;
    registration = MissionRegistration({
      mission: mission,
      robot: robot,
      project: project,
      services: services,
      ownTools: ownTools,
      handling: handling,
      collision: collision,
      fastening: fastening,
      localization: localization,
      wheels: wheels,
      welding: welding,
      weldAcceleration: weldAcceleration
    });
    startup = MissionHoming(robot, simulation, robotIndex, timestep);
    bending.initializePressMission();
    final energyPower = options?.energyPower;
    energy = energyPower == null ? null : MissionEnergyTransfer(energyPower,
      {
        project: project,
        ownTools: ownTools,
        robot: robot,
        navigator: drive.navigator,
        localization: localization,
        wheels: wheels,
        timestep: timestep
      },
      {
        stow: () -> torch().stow(),
        observe: snapshot -> observe(snapshot),
        registered: frame -> welding != null && welding.workRegistered(frame)
      });
    // The mission can describe itself only once every field is set, these two included.
    final blank = MissionStatus.blank();
    presentation = MissionPresentation(blank);
    status = Guarded(captureStatus());
    present();
  }

  /** The cell's collision bodies for `arm` where it is now, without `ignored`. */
  function collisionScene(arm:Manipulator, ignored:Array<String>):CollisionSceneBuilder return collision.scene(arm,
    ignored);

  /** What the cell looks like to a collision check now, with the parts in `forcedCarriers` on the links it names. */
  function cellCollisionSnapshot(ignored:Array<String>, ?forcedCarriers:Map<String, String>):CellCollisionCapture
    return collision.snapshot(ignored, forcedCarriers);

  /** The welding torch, which a weld, registration or stow step needs. */
  function torch():MissionWelding {
    final active = welding;
    if (active == null) throw "This mission has no welding torch";
    return active;
  }

  /**
   * The first pair of bodies closer than a weld is planned to keep them with the arm where it is now, or null (also when
   * the mission does not weld). With `contact` the torch is where it works, and may come as close as the contact margin.
   */
  public function clearanceViolation(contact:Bool):Null<ClearanceViolation> {
    if (stepIndex >= 0 && stepIndex < mission.steps.length && mission.steps[stepIndex].kind == "findWork"
      && registration.clearance != null) {
      return registration.violation(contact);
    }
    return welding?.clearanceViolation(contact);
  }

  /** The arm that works the tool: its tool frame is the tool's contact connector, on the link that carries it. */
  internal static function toolArmOf(robot:AssemblyRobot, tool:SceneArtifactRobotTool):Manipulator {
    // The arm's tool frame: the tool's contact connector on the link that carries it, made with the robot.
    final tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (tcp == null) throw 'The robot has no frame for tool "${tool.contact.occurrence}"';
    final model = robot.model;
    return Manipulator(model, model.links[0].id, tcp.id);
  }

  function toolArm(tool:SceneArtifactRobotTool):Manipulator return toolArmOf(robot, tool);

  /** The boxes that stand in the robot's way: above the floor and below its height; the floor itself and overhead boxes are not. */
  public static function standing(boxes:Array<FloorObstacle>):Array<FloorObstacle>
    return materia.robot.navigation.FloorMap.standing(boxes, CLEARANCE);

  /**
   * An occupancy grid covering the obstacles and `poses` with a margin: a cell is occupied when its
   * square overlaps a box that stands within the robot's height.
   */
  public static function floorPlan(obstacles:Array<FloorObstacle>,
      poses:Array<Pose2>,
      margin:Float = MARGIN):OccupancyGrid2
    return materia.robot.navigation.FloorMap.rasterize(obstacles, poses, RESOLUTION, margin, CLEARANCE, FRAME);

  /** User-facing progress, including the startup sequence before the first mission step. */
  public function statusLabel(detailed:Bool = false):String {
    if (failure != null) return detailed ? "Mission failed: " + failure : "Mission failed";
    if (finished) return "Mission complete";
    final starting = startup.label(detailed);
    if (starting != null) return starting;
    return "Step " + (stepIndex + 1) + " / " + mission.steps.length + " · " + stepKindLabel(mission.steps[stepIndex]
      .kind);
  }

  static function stepKindLabel(kind:String):String return switch kind {
    case "goTo": "Move base";
    case "pick": "Pick";
    case "place": "Place";
    case "regrip": "Regrip";
    case "bend": "Bend sheet";
    case "moveJoints": "Move joints";
    case "moveVia": "Move via";
    case "signal": "Set output";
    case "waitFor": "Wait for input";
    case "changeTool": "Change tool";
    case "look": "Look with camera";
    case "solveCamera": "Calibrate camera";
    case "findWork": "Locate workpiece";
    case "weld": "Weld seam";
    case "stow": "Return arm";
    case "screw": "Drive screw";
    case "wait": "Wait";
    default: kind;
  }

  /** Allocation-free presentation inputs, shared by progress snapshots and retained views. */
  public function progressPhase():String return if (failure != null) "failed" else if (finished) "complete"
    else if (startup.pending()) "startup" else "executing";

  public function startupAxis():Null<String> return startup.axis();

  public function startupPhase():Null<String> return startup.phase();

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
    advance();
    publishStatus();
  }

  /** Leaves the current status for `present`; a tick that changed nothing keeps the last one. */
  function publishStatus():Void {
    final changed = status.with(last -> last.completed != completed || last.progress.stepIndex != stepIndex
      || last.progress.failure != failure || last.progress.phase != progressPhase()
      || last.startupAxis != startupAxis() || last.startupPhase != startupPhase());
    if (changed) _ = status.replace(captureStatus());
  }

  function captureStatus():MissionStatus return MissionStatus(progress(), completed, startupAxis(),
    startupPhase(), statusLabel(), statusLabel(true));

  function advance():Void {
    if (recoveryPending) {
      advanceRecovery();
      return;
    }
    if (failure != null || finished) return;
    final runtimeState = robot.runtime.snapshot();
    if (runtimeState.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || runtimeState.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || runtimeState.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT) {
      failMission("Robot safety stop or runtime fault", RobotCellAlarm.EmergencyStop);
      return;
    }
    // A submitted stop reaches the runtime on its next tick. Do not submit a
    // fresh plan between that command and the observation that confirms it.
    if (operatorStopPending) return;
    final machineAlarm = signals.machineAlarm();
    if (machineAlarm != null) {
      failMission('CNC controller alarm ${machineAlarm.name}', machineAlarm.alarm);
      return;
    }
    if (startup.pending()) {
      try {
        if (startup.started) homingSeconds += timestep;
        if (!startup.advance()) return;
        handling.refreshRunners();
        welding?.refresh();
      } catch (error:Exception) {
        failMission('Mission homing: $error', RobotCellAlarm.MotionFailure);
        return;
      }
    }
    final snapshot = robot.robot.snapshot();
    final activeStep = mission.steps[stepIndex];
    final releasing = activeStep.kind == "place"
      ? handling.channelFor(activeStep) : bending.releasingChannel(activeStep);
    final dropped = handling.dropped(snapshot, releasing);
    if (dropped != null) {
      final held = handling.heldParts.get(dropped);
      failMission('Grasp sensor for "$dropped" opened while carrying ${held?.occurrence ?? "a part"}',
        RobotCellAlarm.PartDropped);
      return;
    }
    localization.update(snapshot);
    drive.trackWheels(snapshot);
    final trips = energy;
    if (trips != null && trips.active()) {
      trips.advance(snapshot, mission, stepIndex, message -> failure = message);
      return;
    }
    if (trips != null && !isRunning(runner.status())
      && trips.begin(mission, stepIndex, message -> failure = message)) {
      return;
    }
    switch runner.status() {
      case Running:
      case _:
        final nextStep = mission.steps[stepIndex];
        var skill:Skill;
        try {
          skill = skillFor(nextStep);
        } catch (error:Exception) {
          final message = '$error';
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
  public function dispose(?releases:Array<() -> Void>):Void beforeReset();

  /** Supplies the rendered laser profiler host to the mission's welding torch. */
  public function setLaserHost(host:Null<MissionLaserHost>):Void if (welding != null) welding.laserHost = host;

  /** Capture context uses the synchronized wheel estimate, never workpiece plant truth. */
  public function trackingRootEstimate(snapshot:RobotSnapshot):Null<Transform3> {
    return drive.rootEstimate(snapshot);
  }

  /** The step that was running stops through the robot's runtime, which still answers until the session resets. */
  public function beforeReset():Void {
    runner.cancel();
    final trips = energy;
    trips?.cancel();
    signals.deenergize();
    startup.abort();
    jointMotions.clear();
    welding?.releaseTracked();
  }

  /** Back to the first step; the next tick starts it from wherever the reset put the robot. */
  public function reset():Void {
    signals.deenergize();
    runner = SkillRunner();
    jointMotions.clear();
    // A reset starts the mission over, its camera calibration included.
    perception.reset();
    registration.clear();
    stepIndex = 0;
    completed = 0;
    fastening.reset();
    interruptedScrewSkill = null;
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
    final trips = energy;
    trips?.reset();
    drive.reset();
    sensed = drive.sensed;
    startup.configure();
    homingSeconds = 0.0;
    bending.reset();
    welding?.reset();
    publishStatus();
  }

  public function robotId():materia.robot.core.RobotId return robot.robot.id();

  /** The controlled assembly supplies the mission's measured runtime and mounted tool frames. */
  public function assemblyRobot():AssemblyRobot return robot;

  /** The index of the weld step the robot is welding now, or -1 when it is not welding. */
  public function weldingStep():Int {
    if (failure != null || !isRunning(runner.status()) || mission.steps[stepIndex].kind != "weld") return -1;
    return stepIndex;
  }

  /** The last weld planned: how long it took, and how the torch comes in. */
  public function planReport():String return welding?.planReport() ?? "";

  /** How many times the arc was lost and the weld restarted, in the weld running or last run. */
  public function weldRestarts():Int return welding?.restarts() ?? 0;

  /**
   * Shows the latest tick's status to the views, on the UI thread. Controller pulses are timed in feed(), never here.
   */
  public function present():Void presentation.show(latestStatus());

  public function traceOwner():String return mission.controllerId ?? robotId();

  public function traceStatus():String return presentation.status.detail;

  function latestStatus():MissionStatus return status.with(current -> current);

  /** Playback that stops can leave ticks that no frame presented. */
  public function setRunning(running:Bool):Void present();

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
    final activeSkill = runner.activeSkill();
    runner.cancel();
    interruptedScrewSkill = (code == RobotCellAlarm.EmergencyStop
      && mission.steps[stepIndex].kind == "screw" && activeSkill is materia.robot.skill.ResumableSkill
      && activeSkill.canResume()) ? activeSkill : null;
    signals.deenergize();
    welding?.releaseLaser();
  }

  function alarmForFailure(step:SceneArtifactMissionStep):RobotCellAlarm {
    final state = robot.runtime.snapshot();
    final emergencyStopped = state.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || state.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT;
    final picking = activeHandle;
    final looking = activeLook;
    var lookFailure:Null<PerceptionFailure> = null;
    if (looking != null && (looking is LookSkill)) lookFailure = looking.failure;
    if (looking != null && (looking is SolveCameraSkill))
      lookFailure = looking.failure;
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
    final step = mission.steps[failedStepIndex];
    var resume = failedStepIndex;
    if (step.kind == "waitFor"
      && step.waitFor != null && step.waitFor.retryStep != null) {
      resume = step.waitFor.retryStep;
    }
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
    final activeAlarm = signals.machineAlarmed();
    // CellSignals samples cabinet outputs before this member runs. Keep reset high
    // until the following controller image has carried it to the CNC cabinet.
    if (recoveryPulsePending) {
      recoveryPulsePending = false;
      try signals.write(RobotInterfaceChannels.FAULT_RESET, false) catch (_:Exception) {
        // Best-effort lowering of the reset pulse after the controller image has carried it.
      }
    }
    final state = robot.runtime.snapshot();
    final safetyStopped = state.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || state.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      || state.endpoint == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT;
    final safetyReady = !safetyStopped && state.safety == RobotKitRuntimeConstants.RK_SAFETY_READY;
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
        runner = SkillRunner();
        final continuation = interruptedScrewSkill;
        interruptedScrewSkill = null;
        if (continuation != null && continuation.canResume()) {
          if (!isRunning(runner.start(continuation))) settle();
        } else {
          jointMotions.clear();
        }
        return;
      }
    }
    if (recoveryElapsed >= 5.0) {
      recoveryPending = false;
      recoveryOutputPending = false;
      recoveryStep = -1;
      failure = if (activeAlarm) "Fault reset did not clear the machine alarm; remove the cause and retry"
        else if (!safetyReady) "The robot did not become ready for recovery; correct its safety state and retry"
        else "A carried gripper has no confirmed grasp; reseat the part and retry";
      alarmCode = RobotCellAlarm.RecoveryTimeout;
    }
  }

  /** After a tick: a finished step hands over to the next, a failed one stops the mission. */
  function settle():Void switch runner.status() {
    case Succeeded:
      fastening.record(mission.steps[stepIndex]);
      final completedStep = mission.steps[stepIndex];
      if (completedStep.kind == "weld" && welding != null) welding.releaseLaser();
      final completedScrew = completedStep.kind == "screw" ? ScrewdrivingArtifact.invocation(completedStep) : null;
      if (completedScrew != null) {
        switch completedScrew {
          case Required(job):
            if (!fastening.accepted()) {
              failMission('Required fastening "${job.fastening}" failed after its qualified recovery attempts',
                RobotCellAlarm.FasteningFailure);
              return;
            }
          case _:
            {}
        }
      }
      if (completedStep.kind == "pick" || completedStep.kind == "place") handling.finished(completedStep);
      // Different motion runners own their last commanded coordinates. A joint
      // move changes the handling station; a handling/process step invalidates
      // cached joint-move anchors before another controller takes over.
      if (mission.steps[stepIndex].kind == "moveJoints" || mission.steps[stepIndex].kind == "moveVia") {
        handling.refreshRunners();
      } else {
        jointMotions.clear();
      }
      completed++;
      if (stepIndex + 1 < mission.steps.length
        || mission.loop == true) {
        stepIndex = (stepIndex + 1) % mission.steps.length;
      }
      else {
        finished = true;
        signals.deenergize();
      }
    case Failed(message):
      fastening.record(mission.steps[stepIndex]);
      final code = alarmForFailure(mission.steps[stepIndex]);
      failMission('step $stepIndex (${mission.steps[stepIndex].kind}): $message', code);
    case _:
  }

  function configurationFor(step:SceneArtifactMissionStep):Null<materia.motion.kinematics.SixAxisConfiguration> {
    final pin = step.configuration;
    if (pin == null) return null;
    return materia.motion.kinematics.SixAxisConfiguration(pin.shoulder, pin.elbow, pin.wrist, pin.turns);
  }

  function skillFor(step:SceneArtifactMissionStep):Skill {
    activeHandle = null;
    activeLook = null;
    switch step.kind {
      case "moveJoints":
        return withTimeout(step, jointMotions.jointMove(step));
      case "moveVia":
        return withTimeout(step, jointMotions.viaMove(step));
      case "signal":
        final command = step.signal;
        if (command == null) throw "Signal mission step has no command";
        return MissionSignalSkill(command.name, command.value, signals.write);
      case "waitFor":
        final condition = step.waitFor;
        if (condition == null) throw "Wait mission step has no input condition";
        return MissionWaitSkill(condition.name, condition.value, condition.timeout, signals.read);
      case "stow":
        return torch().stow();
      case "goTo":
        welding?.leaveStation();
        registration.clear();
        final activeNavigator = drive.navigator;
        if (activeNavigator == null) throw "GoTo mission step has no navigator";
        var contact:Null<SceneContactWork> = null;
        if (stepIndex + 1 < mission.steps.length) {
          final next = mission.steps[stepIndex + 1];
          final nextContact = next.contactWork;
          if (next.kind == "findWork" && nextContact != null) contact = nextContact;
        }
        final tolerances = contactNavigationTolerances(contact);
        return GoTo(activeNavigator,
          NavigationGoal(floorPose(step), FRAME, tolerances[0], tolerances[1]),
          observe);
      case "pick":
        final picking = handling.pick(step, configurationFor(step));
        activeHandle = picking;
        return withTimeout(step, picking);
      case "place":
        return withTimeout(step, handling.place(step, configurationFor(step)));
      case "bend":
        return withTimeout(step, bending.bendSkill(step));
      case "regrip":
        return withTimeout(step, bending.regripSkill(step));
      case "weld":
        final weld = WeldingArtifact.weld(step);
        if (weld == null) throw "Weld mission step has no weld definition";
        final activeWeld = weld;
        final welder = torch();
        return materia.process.skill.WeldPasses([
          for (pass in activeWeld.passes)() -> welder.pass(activeWeld, pass, configurationFor(step))
        ], [for (pass in activeWeld.passes) pass.interpassDwell]);
      case "screw":
        final job = ScrewdrivingArtifact.invocation(step);
        if (job == null) throw "Screw mission step has no fastening definition";
        return withTimeout(step, fastening.screwSkill(job, configurationFor(step)));
      case "findWork":
        final job = step.contactWork;
        if (job == null) throw "Contact mission step has no work definition";
        return registration.findWork(job);
      case "look" | "solveCamera":
        final looking = perception.look(step);
        activeLook = looking;
        return looking;
      default:
        throw 'Mission step kind "${step.kind}" is not supported';
    }
  }

  function withTimeout(step:SceneArtifactMissionStep, skill:Skill):Skill {
    final seconds = step.timeoutSeconds;
    return seconds == null ? skill : MissionTimedSkill(skill, step.kind, seconds);
  }

  /** Plans one `moveJoints` step's arm motion. */
  function jointMove(step:SceneArtifactMissionStep):Skill return jointMotions.jointMove(step);

  /** Read a controller-to-controller wire first, then this robot's local field sensors. */
  function missionInput(name:String):Null<EventValue> return signals.read(name);

  /** What the lidar sees beyond the map, in the map frame, read once per scan. */
  function observe(snapshot:RobotSnapshot):PerceptionSnapshot {
    final seen = drive.observe(snapshot);
    sensed = drive.sensed;
    return seen;
  }

  /** The route, map, sensed obstacles, odometry and guard as a view draws them; null when the mission does not drive. */
  public function overlay():Null<MissionOverlay> return drive.overlay();

  /** What the navigator is doing about the current goal. */
  public function navigating():String return drive.navigator == null ? "idle" : '${drive.navigator.status}';

  /** How many times the navigator has replanned the current goal. */
  public function replans():Int return drive.navigator?.replanCount ?? 0;

  /** The current energy-transfer phase, for the mission view and bounded execution diagnostics. */
  public function energyTransferPhase():String {
    final trips = energy;
    return trips?.phase() ?? "idle";
  }

  /**
   * A station approach precedes touch registration. Spend at most half of its
   * declared translation/heading envelope on base parking error so probing
   * retains clearance and reach margin for the actual part displacement.
   */
  public static function contactNavigationTolerances(contact:Null<SceneContactWork>):Array<Float> {
    var position = POSITION_TOLERANCE;
    var heading = HEADING_TOLERANCE;
    if (contact != null) {
      if (contact.translation.length >= 2) {
        final planar = Math.min(contact.translation[0], contact.translation[1]);
        if (Math.isFinite(planar) && planar > 0.0) position = Math.min(position, planar * 0.5);
      }
      if (contact.rotation.length >= 3
        && Math.isFinite(contact.rotation[2]) && contact.rotation[2] > 0.0) {
        heading = Math.min(heading,
          contact.rotation[2] * 0.5);
      }
    }
    return [position, heading];
  }

  /** Explicit tool rotations need accurate seating, including on thin stock. */
  function orientedHandlingTool(channel:String):Bool {
    for (step in mission.steps) {
      if ((step.toolRotation != null || step.kind == "regrip") && (step.tool == null
        || step.tool == channel)) {
        return true;
      }
    }
    return false;
  }

  /** Where a tool's contact is now, in metres: a handling tool's or the torch's. */
  public function toolContact(channel:String):Vec3 {
    final torch = torchKinematics;
    final tool = torch != null && torch.channel == channel ? torch.kinematics : handling.kinematics.get(channel);
    if (tool == null) throw 'The mission has no tool frame for "$channel"';
    final tip = tool.tip;
    final link = simulation.linkPose(robotIndex, tool.link);
    final at:AssemblyFrame = AssemblyFrame(link.position[0], link.position[1], link.position[2], link.rotation[0],
      link.rotation[1], link.rotation[2], link.rotation[3]);
    final point = AssemblyFrames.transformPoint(at, tip.x, tip.y, tip.z);
    return Vec3(point.x, point.y, point.z);
  }

  public static function floorPose(step:SceneArtifactMissionStep):Pose2 {
    final pose = step.pose;
    if (pose == null) throw 'Mission step "${step.kind}" needs a pose';
    return Pose2(pose.x, pose.y, pose.yaw);
  }
}

package materia.process.session;

import materia.sim.runtime.SessionBuildContext;
import materia.collision.native.NativeCollisionWorld;
import materia.assembly.AssemblyFrames;
import materia.motion.kinematics.SixAxisConfiguration;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.MotionProgramSkill;
import materia.motion.robot.PlanningLimits;
import materia.motion.robot.ServoSession;
import materia.process.ContactProbeRunner;
import materia.process.ContactRegistrationRunner;
import materia.process.ProbeMotionPlanner;
import materia.process.ProbeWire;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.SceneArtifactWelding.SceneArtifactWeldPass;
import materia.process.TrackedWeldingRunner;
import materia.process.WeldLaserView;
import materia.process.WeldScenePlan;
import materia.process.WeldStowPlanner;
import materia.process.WeldingArtifact;
import materia.process.WeldingPlanRunner;
import materia.process.perception.LaserSeamEstimator.LaserSeamLimits;
import materia.process.session.MissionCellServices.MissionContactSelection;
import materia.process.session.MissionHandling.HandlingToolKinematics;
import materia.process.session.MissionLaserHost.MissionLaserSubscription;
import materia.process.skill.WeldPlan;
import materia.process.skill.WeldRunner;
import materia.process.skill.WeldSeam;
import materia.process.tool.WeldSensor;
import materia.project.SceneArtifact.SceneArtifactLaser;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneContactRegistration.SceneContactWork;
import materia.robot.collision.CollisionClearance;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.Localization;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.SteadyLoads;
import materia.robot.skill.Skill;
import materia.robot.spatial.SpatialOps;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Torch definition, arm kinematics and acceleration cap for `MissionWelding`. */
typedef MissionWeldingTorch = {
  tool:SceneArtifactRobotTool,
  arm:Manipulator,
  kinematics:HandlingToolKinematics,
  acceleration:Float
};

/** Mission, localization and collision-scene context for `MissionWelding`. */
typedef MissionWeldingContext = {
  mission:SceneArtifactMission,
  robot:AssemblyRobot,
  localization:Localization,
  wheels:Null<WheelOdometryLocalization>,
  assemblyParts:SimulationAssemblyParts,
  project:SessionBuildContext,
  rootEstimate:(RobotSnapshot) -> Null<Transform3>,
  services:MissionCellServices,
  scene:(Manipulator, Array<String>) -> CollisionSceneBuilder
};

/**
 * A mission robot's welding torch: each pass planned clear of the cell by a fresh welding runner, touch registration of
 * work that is not where it was designed, the clearance-checked stow, and the work frames registered at this station.
 * Welds are planned clear of everything the simulation collides with except the weld metal, which is the bead.
 */
class MissionWelding {
  /** The runner of the pass running now, or of the last one. */
  public private(set) var runner:WeldRunner;
  /** The tracked runner of the pass running now, or null for an offline-planned pass. */
  public private(set) var tracked:Null<TrackedWeldingRunner> = null;
  /** Rendered laser profiler host supplied by the application session, when mounted. */
  public var laserHost:Null<MissionLaserHost> = null;
  var laserSubscription:Null<MissionLaserSubscription> = null;
  final mission:SceneArtifactMission;
  final robot:AssemblyRobot;
  final arm:Manipulator;
  final acceleration:Float;
  final localization:Localization;
  final wheels:Null<WheelOdometryLocalization>;
  final assemblyParts:SimulationAssemblyParts;
  final project:SessionBuildContext;
  final rootEstimate:(RobotSnapshot) -> Null<Transform3>;
  final scene:(Manipulator, Array<String>) -> CollisionSceneBuilder;
  final makeRunner:() -> WeldingPlanRunner;
  final makeTracked:(SceneArtifactWeld) -> TrackedWeldingRunner;
  final makeRegistration:(SceneContactWork) -> ContactRegistrationRunner;
  final sensor:String;
  final torch:String;
  final metal:Array<String>;
  /** Contact-registered work frames in the map frame, retained across dock excursions. */
  final registered = Map<String, Transform3>();
  /** What welds are planned clear of, and where the arm's joints are among the robot's. */
  var clearance:Null<CollisionClearance> = null;

  /**
   * `tooling` is the robot's torch, arm, tip kinematics and acceleration cap; `context.scene` describes the cell's
   * collision bodies for an arm, without the occurrences it is given.
   */
  public function new(tooling:MissionWeldingTorch, context:MissionWeldingContext) {
    final tool = tooling.tool;
    final kinematics = tooling.kinematics;
    final services = context.services;
    this.mission = context.mission;
    this.robot = context.robot;
    this.arm = tooling.arm;
    this.acceleration = tooling.acceleration;
    this.localization = context.localization;
    this.wheels = context.wheels;
    this.assemblyParts = context.assemblyParts;
    this.project = context.project;
    this.rootEstimate = context.rootEstimate;
    this.scene = context.scene;
    final torchProcess = WeldingArtifact.torch(tool);
    final sensorId = tool.sensor;
    if (torchProcess == null || sensorId == null) throw "The robot's torch needs its welder and weld sensor";
    this.sensor = sensorId;
    this.torch = tool.contact.occurrence;
    metal = [for (step in mission.steps) if (step.kind == "weld") {
      final weld = WeldingArtifact.weld(step);
      if (weld == null) throw "Weld mission step has no weld definition";
      weld.metal;
    }];
    final activeTorchProcess = torchProcess;
    final activeSensorId = sensorId;
    final channels = {
      arc: tool.channel,
      wireSpeed: activeTorchProcess.wireSpeedChannel,
      voltage: activeTorchProcess.voltageChannel
    };
    makeRunner = () -> {
      final state = robot.runtime.snapshot();
      final planned = plannedClearance();
      return WeldingPlanRunner.create(robot.robot,
        arm,
        () -> robot.runtime.pollEvents(),
        channels,
        PlanningLimits.ofGroup(arm,
        SteadyLoads(),
        acceleration,
        null,
        state.modelRevision,
        state.calibrationRevision),
        3,
        planned);
    };
    runner = makeRunner();
    makeTracked = (weld) -> {
      final trackingSensor = weld.trackingSensor;
      if (trackingSensor == null) throw "Tracked welding requires a tracking sensor";
      final activeTrackingSensor = trackingSensor;
      if (wheels == null) throw "Tracked welding requires wheel localization";
      if (robot.sensorFrames.get(trackingSensor) == null) throw 'The robot has no tracking sensor "$trackingSensor"';
      final sensors = [
        for (candidate in project.robotSensors()) if (candidate.id == trackingSensor && candidate.kind == "laser")
          candidate
      ];
      final assembly = project.assemblyDefinition();
      final placed = project.placement();
      if (sensors.length != 1 || assembly == null || placed == null)
        throw "Tracked welding requires its CAD optical mount";
      final configured = sensors[0];
      final calibration = configured.laser;
      if (calibration == null) throw "Tracked welding requires laser calibration";
      final metres = project.assemblyUnitMetres();
      final torchWorld = AssemblyFrames.compose(placed.worldPose(tool.contact.occurrence),
        AssemblyRobot.connectorFrame(assembly, tool.contact));
      final sensorWorld = AssemblyFrames.compose(placed.worldPose(configured.mount.occurrence),
        AssemblyRobot.connectorFrame(assembly, configured.mount));
      final camera = AssemblyFrames.compose(AssemblyFrames.inverse(torchWorld), sensorWorld);
      final tcpCamera = Transform3.from(Vec3(camera.x * metres, camera.y * metres, camera.z * metres),
        Quat(camera.qx, camera.qy, camera.qz, camera.qw));
      final viewRolls = WeldLaserView.rolls(tcpCamera,
        Vec3.fromArray(calibration.sheetNormal),
        calibration.sheetOffsetMeters);
      final state = robot.runtime.snapshot();
      final planned = plannedClearance();
      final source = laserHost;
      if (source == null) throw "Tracked welding has no laser source";
      final activeTracked = TrackedWeldingRunner(robot.robot, arm, {sensorFrame: trackingSensor,
        capture: () -> {
          final host = laserHost;
          if (host == null) throw "Tracked welding has no laser source";
          final estimate = rootEstimate(robot.robot.snapshot());
          if (estimate == null) throw "Tracked welding has no synchronized wheel estimate";
          return host.latestObservation(activeTrackingSensor, WeldingPlanRunner.FRAME, estimate);
        },
          eventSource: () -> robot.runtime.pollEvents(),
          channels: channels,
          limits: PlanningLimits.ofGroup(arm,
          SteadyLoads(),
          acceleration,
          null,
          state.modelRevision,
          state.calibrationRevision),
          wireDiameterMeters: activeTorchProcess.wireDiameterMm * 0.001,
          clearance: planned,
          maxRestarts: 3,
          viewRolls: viewRolls,
          seamLimits: LaserSeamLimits.forFillet(weld.legSize)});
      laserSubscription = source.acquire(trackingSensor);
      return activeTracked;
    };
    makeRegistration = (job) -> {
      final activeWheels = wheels;
      final observed = activeWheels != null ? activeWheels.state() : localization.state();
      if (observed == null) throw "Contact registration requires an initialized map pose estimate";
      final nominal = job.nominal;
      final rootWork = SpatialOps.fromPose2(observed.pose).inverse()
        .compose(Transform3(nominal.x, nominal.y, nominal.z, nominal.qx, nominal.qy, nominal.qz, nominal.qw));
      final described = collisionScene();
      final tip = kinematics.tip;
      final wire = ProbeWire.describe(described, arm, {
        link: robot.model.links[kinematics.link].id,
        tip: Transform3(tip.x, tip.y, tip.z, tip.qx, tip.qy, tip.qz, tip.qw),
        diameter: activeTorchProcess.wireDiameterMm * 0.001,
        stickout: activeTorchProcess.stickoutMm * 0.001,
        toolObjects: described.memberObjects(tool.members),
        workObjects: described.memberObjects(members(mission))
      });
      final planned = described.clearance(() -> NativeCollisionWorld());
      clearance = planned;
      final planning = WeldingPlanRunner.planning(arm, acceleration, planned);
      final indices = arm.jointIndices();
      final motion = ManipulatorMotion(robot.robot,
        planning.compiler,
        (_) -> null,
        () -> robot.runtime.pollEvents(),
        indices);
      final probes = ProbeMotionPlanner(arm, planning.compiler, planned, wire);
      final selection = MissionContactSelection(services, job, probes, () -> {
        final snapshot = robot.robot.snapshot();
        return [for (index in indices) snapshot.positions.get(index)];
      }, tool.contact.occurrence);
      final probe = ContactProbeRunner(motion,
        probes,
        channels,
        activeSensorId,
        () -> ServoSession(robot.robot, arm),
        {
          mappings: null,
          sensorKind: WeldSensor.KIND,
          coordinateFrame: robot.rootLink
        });
      return ContactRegistrationRunner(probe, selection.sequence(rootWork));
    };
  }

  /** The occurrences a mission welds or registers: its seams' and contact work's faces. */
  public static function members(mission:SceneArtifactMission):Array<String> {
    final result:Array<String> = [];
    for (step in mission.steps) {
      final weld = WeldingArtifact.weld(step);
      if (weld != null) {
        for (segment in weld.path) {
          for (face in segment.faces) {
            if (!result.contains(face.member)) result.push(face.member);
          }
        }
      }
    }
    for (step in mission.steps) {
      if (step.contactWork != null) {
        for (face in step.contactWork.faces) {
          if (!result.contains(face.member)) result.push(face.member);
        }
      }
    }
    return result;
  }

  /** Plans afresh from where the arm is now. */
  public function refresh():Void runner = makeRunner();

  /** No registered work, a fresh runner: as at the start. */
  public function reset():Void {
    releaseTracked();
    registered.clear();
    refresh();
  }

  /** Releases any active tracked servo runner and its optical subscription. */
  public function releaseTracked():Void {
    final active = tracked;
    active?.dispose();
    releaseLaser();
    tracked = null;
  }

  /** Stops acquiring rendered laser profiles while preserving any finished tracked telemetry. */
  public function releaseLaser():Void {
    final subscription = laserSubscription;
    if (subscription != null) {
      subscription.dispose();
      laserSubscription = null;
    }
  }

  /** A new station: work registered at the last one no longer holds. */
  public function leaveStation():Void registered.clear();

  public function workRegistered(frame:String):Bool return registered.exists(frame);

  /** The skill that touch-registers `job`'s work and anchors its measured frame in the map. */
  public function registration(job:SceneContactWork):ContactRegistrationRunner {
    registered.remove(job.frame);
    return makeRegistration(job);
  }

  public function acceptMapFrame(frame:String, world:Transform3):Void registered.set(frame, world);

  /** The skill that welds one pass of `weld`, with the arm pinned to `configuration`. */
  public function pass(weld:SceneArtifactWeld,
      pass:SceneArtifactWeldPass,
      ?configuration:SixAxisConfiguration):Skill {
    releaseTracked();
    final activeWheels = wheels;
    if (requiresRegistration(weld) && activeWheels == null) throw "Registered welding has no wheel pose estimate";
    if (weld.trackingSensor != null) {
      if (activeWheels == null) throw "Tracked welding requires wheel localization";
      final activeTracked = makeTracked(weld);
      activeTracked.configuration = configuration;
      tracked = activeTracked;
      runner = activeTracked;
      return WeldSeam(activeTracked, activeWheels, () -> plan(weld, pass), sensor);
    }
    final planned = makeRunner();
    planned.configuration = configuration;
    runner = planned;
    var locator:Localization = localization;
    if (requiresRegistration(weld)) {
      if (activeWheels == null) throw "Registered welding has no wheel pose estimate";
      locator = activeWheels;
    }
    return WeldSeam(planned, locator, () -> plan(weld, pass), sensor);
  }

  /** Plans the stow from measured joints against the live work and deposited bead geometry. */
  public function stow():Skill {
    final planned = plannedClearance();
    final planning = WeldingPlanRunner.planning(arm, acceleration, planned);
    final indices = arm.jointIndices();
    final observed = robot.robot.snapshot().positions;
    final from = [for (index in indices) observed.get(index)];
    // CadBridge bakes the assembly's authored home joints into the model; zero is its CAD ready posture.
    final ready = [for (_ in indices) 0.0];
    final program = WeldStowPlanner.plan(arm, planning.compiler, planned, from, ready);
    final motion = ManipulatorMotion(robot.robot,
      planning.compiler,
      (_) -> null,
      () -> robot.runtime.pollEvents(),
      indices);
    return MotionProgramSkill(motion, program);
  }

  /**
   * The first pair of bodies closer than a weld is planned to keep them with the arm where it is now, or null. With
   * `contact` the torch is where it works, and may come as close as the contact margin.
   */
  public function clearanceViolation(contact:Bool):Null<ClearanceViolation> {
    final checked = clearance;
    if (checked == null) return null;
    final positions = robot.robot.snapshot().positions;
    return checked.violation([for (index in arm.jointIndices()) positions.get(index)], contact);
  }

  /** The last weld planned: how long it took, and how the torch comes in. */
  public function planReport():String {
    final activeTracked = tracked;
    if (activeTracked != null) {
      return '${activeTracked.planningSeconds.roundTo(2)} s, tracked ${activeTracked.phaseName()} '
        + '${activeTracked.runIndex}/${activeTracked.runCount}, ${activeTracked.planningIkSolves} IK solves';
    }
    final active = runner as? WeldingPlanRunner;
    if (active == null) return "";
    final plan = active.lastPlan();
    if (plan == null) return "";
    if (plan.selected)
      return '${active.planningSeconds.roundTo(2)} s, ${plan.checked} poses, globally selected joint path';
    return '${active.planningSeconds.roundTo(2)} s, ${plan.checked} poses, rolls '
      + '${[for (roll in plan.rolls) Math.round(roll * 180 / Math.PI)].join("/")} deg, in ${plan.entry.name}, out ${plan.exitName}';
  }

  /** How many times the arc was lost and the weld restarted, in the weld running or last run. */
  public function restarts():Int return runner.restarts();

  /**
   * The clearance a weld is planned with: the collision hulls the simulation uses, each on its link, the torch's marked as
   * the tool, and the arm's current pose. Welding keeps 3 mm between installed mechanism bodies,
   * 5 mm to unrelated cell obstacles and 0.5 mm between tool and named work at the seam.
   * The arm's installed gearheads have 4.5 mm designed clearance to the next tube.
   */
  function plannedClearance():CollisionClearance {
    final planned = collisionScene().clearance(() -> NativeCollisionWorld());
    clearance = planned;
    return planned;
  }

  function collisionScene():CollisionSceneBuilder return scene(arm, metal);

  function requiresRegistration(weld:SceneArtifactWeld):Bool {
    for (step in mission.steps) {
      if (step.kind == "findWork" && step.contactWork != null && step.contactWork.frame == weld.frame) return true;
    }
    return false;
  }

  /** The world pose of a weld's reference member now, or the world's own when the weld names none. */
  function referenceFrame(weld:SceneArtifactWeld):Transform3 {
    final frameName = weld.frame;
    if (frameName == null || frameName == "") return Transform3.identity();
    if (requiresRegistration(weld)) {
      final measured = registered.get(frameName);
      if (measured == null) throw "Weld work has no accepted map-frame registration at this station";
      return measured;
    }
    final live = assemblyParts.get("project:" + frameName).pose();
    return Transform3.fromArrays(live.position, live.rotation);
  }

  /**
   * The weld a mission step describes, as a plan in the map frame (the world). Its path is given relative to the
   * workpiece's reference member, and that member is found where it stands when the step starts, as a pick finds its part,
   * so the weld follows a workpiece that is not where it was designed. A weld with no frame is in the assembly as designed.
   */
  function plan(weld:SceneArtifactWeld, pass:SceneArtifactWeldPass):WeldPlan
    return WeldScenePlan.pass(weld, pass, referenceFrame(weld));
}

package processkit.session;

import collisionkit.native.NativeCollisionWorld;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact.SceneArtifactLaser;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifact.SceneArtifactWeld;
import materia.project.SceneArtifact.SceneArtifactWeldPass;
import materia.project.SceneContactRegistration.SceneContactWork;
import motionkit.kinematics.SixAxisConfiguration;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.MotionProgramSkill;
import motionkit.robot.PlanningLimits;
import motionkit.robot.ServoSession;
import processkit.ContactProbeRunner;
import processkit.ContactRegistrationRunner;
import processkit.ProbeMotionPlanner;
import processkit.ProbeWire;
import processkit.TrackedWeldingRunner;
import processkit.WeldLaserView;
import processkit.WeldScenePlan;
import processkit.WeldStowPlanner;
import processkit.WeldingPlanRunner;
import processkit.perception.LaserSeamEstimator.LaserSeamLimits;
import processkit.session.MissionCellServices.MissionContactSelection;
import processkit.session.MissionHandling.HandlingToolKinematics;
import processkit.session.MissionLaserHost.MissionLaserSubscription;
import processkit.skill.WeldPlan;
import processkit.skill.WeldRunner;
import processkit.skill.WeldSeam;
import processkit.tool.WeldSensor;
import robotkit.collision.CollisionClearance;
import robotkit.collision.CollisionSceneBuilder;
import robotkit.core.RobotSnapshot;
import robotkit.localization.Localization;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.manipulation.ClearanceViolation;
import robotkit.manipulation.Manipulator;
import robotkit.model.SteadyLoads;
import robotkit.skill.Skill;
import robotkit.spatial.SpatialOps;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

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
  final makeRunner:() -> WeldingPlanRunner;
  final makeTracked:(SceneArtifactWeld) -> TrackedWeldingRunner;
  final makeRegistration:(SceneContactWork) -> ContactRegistrationRunner;
  final sensor:String;
  final mission:SceneArtifactMission;
  final robot:AssemblyRobot;
  final arm:Manipulator;
  final torch:String;
  final metal:Array<String>;
  final acceleration:Float;
  final localization:Localization;
  final wheels:Null<WheelOdometryLocalization>;
  final assemblyParts:SimulationAssemblyParts;
  final project:SessionBuildContext;
  final rootEstimate:(RobotSnapshot) -> Null<Transform3>;
  final scene:(Manipulator, Array<String>) -> CollisionSceneBuilder;
  /** Contact-registered work frames in the map frame, retained across dock excursions. */
  final registered = new Map<String, Transform3>();
  /** What welds are planned clear of, and where the arm's joints are among the robot's. */
  var clearance:Null<CollisionClearance> = null;

  /**
   * `tool` is the robot's torch, worked by `arm` with its contact at `kinematics`; `scene` describes the cell's collision
   * bodies for an arm, without the occurrences it is given.
   */
  public function new(tool:SceneArtifactRobotTool,
      mission:SceneArtifactMission,
      robot:AssemblyRobot,
      arm:Manipulator,
      kinematics:HandlingToolKinematics,
      acceleration:Float,
      localization:Localization,
      wheels:Null<WheelOdometryLocalization>,
      assemblyParts:SimulationAssemblyParts,
      project:SessionBuildContext,
      rootEstimate:(RobotSnapshot) -> Null<Transform3>,
      services:MissionCellServices,
      scene:(Manipulator, Array<String>) -> CollisionSceneBuilder) {
    var torchProcess = tool.torch;
    var sensorId = tool.sensor;
    if (torchProcess == null || sensorId == null) throw "The robot's torch needs its welder and weld sensor";
    this.sensor = sensorId;
    this.mission = mission;
    this.robot = robot;
    this.arm = arm;
    this.torch = tool.contact.occurrence;
    this.acceleration = acceleration;
    this.localization = localization;
    this.wheels = wheels;
    this.assemblyParts = assemblyParts;
    this.project = project;
    this.rootEstimate = rootEstimate;
    this.scene = scene;
    metal = [for (step in mission.steps) if (step.kind == "weld") {
      var weld = step.weld;
      if (weld == null) throw "Weld mission step has no weld definition";
      weld.metal;
    }];
    final activeTorchProcess = torchProcess;
    final activeSensorId = sensorId;
    var channels = {
      arc: tool.channel,
      wireSpeed: activeTorchProcess.wireSpeedChannel,
      voltage: activeTorchProcess.voltageChannel
    };
    makeRunner = () -> {
      var state = robot.runtime.snapshot();
      var planned = plannedClearance();
      return WeldingPlanRunner.create(robot.robot,
        arm,
        () -> robot.runtime.pollEvents(),
        channels,
        PlanningLimits.ofGroup(arm,
        new SteadyLoads(),
        acceleration,
        null,
        state.modelRevision,
        state.calibrationRevision),
        3,
        planned);
    };
    runner = makeRunner();
    makeTracked = (weld) -> {
      var trackingSensor = weld.trackingSensor;
      if (trackingSensor == null) throw "Tracked welding requires a tracking sensor";
      final activeTrackingSensor = trackingSensor;
      if (wheels == null) throw "Tracked welding requires wheel localization";
      if (robot.sensorFrames.get(trackingSensor) == null) throw 'The robot has no tracking sensor "$trackingSensor"';
      var sensors = [
        for (candidate in project.robotSensors()) if (candidate.id == trackingSensor && candidate.kind == "laser")
          candidate
      ];
      var assembly = project.assemblyDefinition();
      var placed = project.placement();
      if (sensors.length != 1 || assembly == null || placed == null)
        throw "Tracked welding requires its CAD optical mount";
      var configured = sensors[0];
      var calibration = configured.laser;
      if (calibration == null) throw "Tracked welding requires laser calibration";
      var metres = project.assemblyUnitMetres();
      var torchWorld = AssemblyFrames.compose(placed.worldPose(tool.contact.occurrence),
        AssemblyRobot.connectorFrame(assembly, tool.contact));
      var sensorWorld = AssemblyFrames.compose(placed.worldPose(configured.mount.occurrence),
        AssemblyRobot.connectorFrame(assembly, configured.mount));
      var camera = AssemblyFrames.compose(AssemblyFrames.inverse(torchWorld), sensorWorld);
      var tcpCamera = Transform3.from(new Vec3(camera.x * metres, camera.y * metres, camera.z * metres),
        new Quat(camera.qx, camera.qy, camera.qz, camera.qw));
      var viewRolls = WeldLaserView.rolls(tcpCamera,
        Vec3.fromArray(calibration.sheetNormal),
        calibration.sheetOffsetMeters);
      var state = robot.runtime.snapshot();
      var planned = plannedClearance();
      var source = laserHost;
      if (source == null) throw "Tracked welding has no laser source";
      var activeTracked = new TrackedWeldingRunner(robot.robot,
        arm,
        trackingSensor,
        () -> {
          var host = laserHost;
          if (host == null) throw "Tracked welding has no laser source";
          var estimate = rootEstimate(robot.robot.snapshot());
          if (estimate == null) throw "Tracked welding has no synchronized wheel estimate";
          return host.latestObservation(activeTrackingSensor, WeldingPlanRunner.FRAME, estimate);
        },
          () -> robot.runtime.pollEvents(),
          channels,
          PlanningLimits.ofGroup(arm,
          new SteadyLoads(),
          acceleration,
          null,
          state.modelRevision,
          state.calibrationRevision),
          activeTorchProcess.wireDiameterMm * 0.001,
          planned,
          3,
          viewRolls,
          LaserSeamLimits.forFillet(weld.legSize));
      laserSubscription = source.acquire(trackingSensor);
      return activeTracked;
    };
    makeRegistration = (job) -> {
      var activeWheels = wheels;
      var observed = activeWheels != null ? activeWheels.state() : localization.state();
      if (observed == null) throw "Contact registration requires an initialized map pose estimate";
      var nominal = job.nominal;
      var rootWork = SpatialOps.fromPose2(observed.pose).inverse()
        .compose(new Transform3(nominal.x, nominal.y, nominal.z, nominal.qx, nominal.qy, nominal.qz, nominal.qw));
      var described = collisionScene();
      var tip = kinematics.tip;
      var wire = ProbeWire.describe(described,
        arm,
        robot.model.links[kinematics.link].id,
        new Transform3(tip.x, tip.y, tip.z, tip.qx, tip.qy, tip.qz, tip.qw),
        activeTorchProcess.wireDiameterMm * 0.001,
        activeTorchProcess.stickoutMm * 0.001,
        described.memberObjects(tool.members),
        described.memberObjects(members(mission)));
      var planned = described.clearance(() -> new NativeCollisionWorld());
      clearance = planned;
      var planning = WeldingPlanRunner.planning(arm, acceleration, planned);
      var indices = arm.jointIndices();
      var motion = new ManipulatorMotion(robot.robot,
        planning.compiler,
        (_) -> null,
        () -> robot.runtime.pollEvents(),
        indices);
      var probes = new ProbeMotionPlanner(arm, planning.compiler, planned, wire);
      var selection = new MissionContactSelection(services, job, probes, () -> {
        var snapshot = robot.robot.snapshot();
        return [for (index in indices) snapshot.positions.get(index)];
      }, tool.contact.occurrence);
      var probe = new ContactProbeRunner(motion,
        probes,
        channels,
        activeSensorId,
        () -> new ServoSession(robot.robot, arm),
        null,
        WeldSensor.KIND,
        robot.rootLink);
      return new ContactRegistrationRunner(probe, selection.sequence(rootWork));
    };
  }

  /** The occurrences a mission welds or registers: its seams' and contact work's faces. */
  public static function members(mission:SceneArtifactMission):Array<String> {
    var result:Array<String> = [];
    for (step in mission.steps) {
      if (step.weld != null) {
        for (segment in step.weld.path) {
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
    var active = tracked;
    active?.dispose();
    releaseLaser();
    tracked = null;
  }

  /** Stops acquiring rendered laser profiles while preserving any finished tracked telemetry. */
  public function releaseLaser():Void {
    var subscription = laserSubscription;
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
    var activeWheels = wheels;
    if (requiresRegistration(weld) && activeWheels == null) throw "Registered welding has no wheel pose estimate";
    if (weld.trackingSensor != null) {
      if (activeWheels == null) throw "Tracked welding requires wheel localization";
      var activeTracked = makeTracked(weld);
      activeTracked.configuration = configuration;
      tracked = activeTracked;
      runner = activeTracked;
      return new WeldSeam(activeTracked, activeWheels, () -> plan(weld, pass), sensor);
    }
    var planned = makeRunner();
    planned.configuration = configuration;
    runner = planned;
    var locator:Localization = localization;
    if (requiresRegistration(weld)) {
      if (activeWheels == null) throw "Registered welding has no wheel pose estimate";
      locator = activeWheels;
    }
    return new WeldSeam(planned, locator, () -> plan(weld, pass), sensor);
  }

  /** Plans the stow from measured joints against the live work and deposited bead geometry. */
  public function stow():Skill {
    var planned = plannedClearance();
    var planning = WeldingPlanRunner.planning(arm, acceleration, planned);
    var indices = arm.jointIndices();
    var observed = robot.robot.snapshot().positions;
    var from = [for (index in indices) observed.get(index)];
    // CadBridge bakes the assembly's authored home joints into the model; zero is its CAD ready posture.
    var ready = [for (_ in indices) 0.0];
    var program = WeldStowPlanner.plan(arm, planning.compiler, planned, from, ready);
    var motion = new ManipulatorMotion(robot.robot,
      planning.compiler,
      (_) -> null,
      () -> robot.runtime.pollEvents(),
      indices);
    return new MotionProgramSkill(motion, program);
  }

  /**
   * The first pair of bodies closer than a weld is planned to keep them with the arm where it is now, or null. With
   * `contact` the torch is where it works, and may come as close as the contact margin.
   */
  public function clearanceViolation(contact:Bool):Null<ClearanceViolation> {
    var checked = clearance;
    if (checked == null) return null;
    var positions = robot.robot.snapshot().positions;
    return checked.violation([for (index in arm.jointIndices()) positions.get(index)], contact);
  }

  /** The last weld planned: how long it took, and how the torch comes in. */
  public function planReport():String {
    var activeTracked = tracked;
    if (activeTracked != null) {
      return '${activeTracked.planningSeconds.roundTo(2)} s, tracked ${activeTracked.phaseName()} '
        + '${activeTracked.runIndex}/${activeTracked.runCount}, ${activeTracked.planningIkSolves} IK solves';
    }
    final active = runner as? WeldingPlanRunner;
    if (active == null) return "";
    var plan = active.lastPlan();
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
    var planned = collisionScene().clearance(() -> new NativeCollisionWorld());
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
    var frameName = weld.frame;
    if (frameName == null || frameName == "") return Transform3.identity();
    if (requiresRegistration(weld)) {
      var measured = registered.get(frameName);
      if (measured == null) throw "Weld work has no accepted map-frame registration at this station";
      return measured;
    }
    var live = assemblyParts.get("project:" + frameName).pose();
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

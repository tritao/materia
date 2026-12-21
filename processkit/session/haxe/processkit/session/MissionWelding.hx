package processkit.session;

import collisionkit.native.NativeCollisionWorld;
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
import processkit.WeldScenePlan;
import processkit.WeldStowPlanner;
import processkit.WeldingPlanRunner;
import processkit.session.MissionCellServices.MissionContactSelection;
import processkit.session.MissionHandling.HandlingToolKinematics;
import processkit.skill.WeldPlan;
import processkit.skill.WeldSeam;
import processkit.tool.WeldSensor;
import robotkit.collision.CollisionClearance;
import robotkit.collision.CollisionSceneBuilder;
import robotkit.localization.Localization;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.manipulation.ClearanceViolation;
import robotkit.manipulation.Manipulator;
import robotkit.model.SteadyLoads;
import robotkit.skill.Skill;
import robotkit.spatial.SpatialOps;
import spatialkit.Transform3;

/**
 * A mission robot's welding torch: each pass planned clear of the cell by a fresh welding runner, touch registration of
 * work that is not where it was designed, the clearance-checked stow, and the work frames registered at this station.
 * Welds are planned clear of everything the simulation collides with except the weld metal, which is the bead.
 */
class MissionWelding {
  /** The runner of the pass running now, or of the last one. */
  public var runner(default, null):WeldingPlanRunner;
  final makeRunner:Void->WeldingPlanRunner;
  final makeRegistration:SceneContactWork->ContactRegistrationRunner;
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
    this.scene = scene;
    metal = [for (step in mission.steps) if (step.kind == "weld") cast(step.weld, SceneArtifactWeld).metal];
    var channels = {arc: tool.channel, wireSpeed: torchProcess.wireSpeedChannel, voltage: torchProcess.voltageChannel};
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
    makeRegistration = (job) -> {
      var observed = localization.state();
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
        torchProcess.wireDiameterMm * 0.001,
        torchProcess.stickoutMm * 0.001,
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
        sensorId,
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
    for (step in mission.steps) if (step.weld != null)
      for (segment in step.weld.path) for (face in segment.faces)
      if (result.indexOf(face.member) < 0) result.push(face.member);
    for (step in mission.steps) if (step.contactWork != null)
      for (face in step.contactWork.faces) if (result.indexOf(face.member) < 0) result.push(face.member);
    return result;
  }

  /** Plans afresh from where the arm is now. */
  public function refresh():Void runner = makeRunner();

  /** No registered work, a fresh runner: as at the start. */
  public function reset():Void {
    registered.clear();
    refresh();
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
    runner = makeRunner();
    runner.configuration = configuration;
    if (requiresRegistration(weld) && wheels == null) throw "Registered welding has no wheel pose estimate";
    return new WeldSeam(runner, localization, () -> plan(weld, pass), sensor);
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
    var plan = runner.lastPlan();
    if (plan == null) return "";
    if (plan.selected)
      return '${Math.round(runner.planningSeconds * 100) / 100} s, ${plan.checked} poses, globally selected joint path';
    return '${Math.round(runner.planningSeconds * 100) / 100} s, ${plan.checked} poses, rolls '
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
    for (step in mission.steps)
      if (step.kind == "findWork" && step.contactWork != null && step.contactWork.frame == weld.frame) return true;
    return false;
  }

  /** The world pose of a weld's reference member now, or the world's own when the weld names none. */
  function referenceFrame(weld:SceneArtifactWeld):Transform3 {
    if (weld.frame == null || weld.frame == "") return Transform3.identity();
    if (requiresRegistration(weld)) {
      var measured = registered.get(weld.frame);
      if (measured == null) throw "Weld work has no accepted map-frame registration at this station";
      return measured;
    }
    var live = assemblyParts.get("project:" + weld.frame).pose();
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

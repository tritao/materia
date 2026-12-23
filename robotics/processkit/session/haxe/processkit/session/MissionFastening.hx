package processkit.session;

import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifact.SceneArtifactScrewEntrySearch;
import materia.project.SceneArtifact.SceneArtifactScrewdriver;
import materia.project.SceneScrewDefinition;
import materia.project.SceneScrewDefinition.SceneScrew;
import materia.project.SceneScrewInvocation.ScrewInvocation;
import motionkit.kinematics.IkTolerance;
import motionkit.robot.CartesianAdmittance;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ManipulatorMotion;
import motionkit.robot.PlanningLimits;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.ServoSession;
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
import processkit.session.MissionJointMotions.CachedJointMotion;
import processkit.session.MissionRegistration.RegisteredWorkEvidence;
import processkit.session.SimulationAssemblyParts.SimulationAssemblyPart;
import processkit.simulation.SimulatedScrewdriver;
import processkit.skill.DriveFastening;
import processkit.skill.FasteningExecution;
import robotkit.localization.Localization;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.model.SteadyLoads;
import robotkit.skill.Skill;
import robotkit.spatial.Wrench3;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/**
 * A mission robot's screwdriving: each `screw` step picks its screw, finds the entry (by force when the mission asks for
 * it), and tightens to the joint's program, replacing a rejected screw when the job declares a recovery. Keeps the
 * measured result of every attempt.
 */
internal class MissionFastening {
  /** Measured results from the named fastenings, including a failed pickup. */
  public final results:Array<TighteningResult> = [];
  public final runs:Array<FasteningRunReport> = [];
  /** The arm that works the screwdriver, with its spindle where it last stood; null when the mission needs none. */
  public var screwArm(default, null):Null<Manipulator>;
  /** The runner of the attempt running now, or of the last one. */
  public var screwing(default, null):Null<ScrewdrivingRunner> = null;
  var screwRun:Null<FasteningExecution> = null;
  var recordedScrewRun:Null<FasteningExecution> = null;
  var recordedScrew:Null<ScrewdrivingRunner> = null;
  final screwdrivers:Array<SimulatedScrewdriver>;
  final screwFeeders:Array<SimulatedScrewFeeder>;
  final blowFeeds:Array<SimulatedBlowFeed>;
  final mission:SceneArtifactMission;
  final robot:AssemblyRobot;
  final project:SessionBuildContext;
  final ownTools:Array<SceneArtifactRobotTool>;
  final assemblyParts:SimulationAssemblyParts;
  final localization:Localization;
  final signals:MissionCellSignals;
  final collision:MissionCollision;
  final jointMotions:MissionJointMotions;
  final registeredWork:String->Null<RegisteredWorkEvidence>;

  /** `screwArm` is `missionArm`'s, and `registeredWork` finds the accepted contact registration of a work frame. */
  public function new(screwArm:Null<Manipulator>,
      screwdrivers:Array<SimulatedScrewdriver>,
      screwFeeders:Array<SimulatedScrewFeeder>,
      blowFeeds:Array<SimulatedBlowFeed>,
      mission:SceneArtifactMission,
      robot:AssemblyRobot,
      project:SessionBuildContext,
      ownTools:Array<SceneArtifactRobotTool>,
      assemblyParts:SimulationAssemblyParts,
      localization:Localization,
      signals:MissionCellSignals,
      collision:MissionCollision,
      jointMotions:MissionJointMotions,
      registeredWork:String->Null<RegisteredWorkEvidence>) {
    this.screwArm = screwArm;
    this.screwdrivers = screwdrivers;
    this.screwFeeders = screwFeeders;
    this.blowFeeds = blowFeeds;
    this.mission = mission;
    this.robot = robot;
    this.project = project;
    this.ownTools = ownTools;
    this.assemblyParts = assemblyParts;
    this.localization = localization;
    this.signals = signals;
    this.collision = collision;
    this.jointMotions = jointMotions;
    this.registeredWork = registeredWork;
  }

  /** The arm that works the mission's screwdriver, or null when no step drives a screw or probes with one. */
  public static function missionArm(mission:SceneArtifactMission,
      ownTools:Array<SceneArtifactRobotTool>,
      robot:AssemblyRobot):Null<Manipulator> {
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
    if (!needsScrewArm) return null;
    var tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
    if (tools.length != 1) throw "Screw mission needs exactly one screwdriver";
    var tool = tools[0], capacity = tool.screwdriver, tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (capacity == null || tcp == null) throw "Screw mission lost its declared tool joints or TCP";
    return ScrewdriverArmKinematics.create(robot.model,
      robot.rootLink,
      tcp.id,
      capacity.feedJoint,
      capacity.spindleJoint);
  }

  /** The screwdriver's arm with its spindle where the mounted tool measures it now; throws `missing` without that tool. */
  public function armAtSpindle(tool:SceneArtifactRobotTool,
      capability:SceneArtifactScrewdriver,
      tip:String,
      missing:String):Manipulator {
    return armOf(mountedDriver(tool, missing), capability, tip);
  }

  function mountedDriver(tool:SceneArtifactRobotTool, missing:String):SimulatedScrewdriver {
    var found = [for (driver in screwdrivers) if (driver.runtime == robot.runtime
      && driver.sensorId == tool.sensor && driver.channels.start == tool.channel) driver];
    if (found.length != 1) throw missing;
    return found[0];
  }

  function armOf(driver:SimulatedScrewdriver, capability:SceneArtifactScrewdriver, tip:String):Manipulator {
    var arm = ScrewdriverArmKinematics.atSpindle(robot.model,
      robot.rootLink,
      tip,
      capability.feedJoint,
      capability.spindleJoint,
      driver.spindlePosition());
    screwArm = arm;
    return arm;
  }

  /** Forgets every attempt; the mission starts over. */
  public function reset():Void {
    results.truncate(0);
    runs.truncate(0);
    screwing = null;
    recordedScrew = null;
    screwRun = null;
    recordedScrewRun = null;
  }

  /** Records what the finished or failed `screw` step measured, once. */
  public function record(step:SceneArtifactMissionStep):Void {
    if (step.kind != "screw") return;
    var run = screwRun;
    if (run != null) {
      if (run == recordedScrewRun) return;
      var report = run.runReport();
      for (attempt in report.attempts) if (attempt.disposition
        == processkit.screwdriving.FasteningRunReport.ScrewDisposition.Rejected) for (feeder in blowFeeds)
        if (feeder.model.transport.delivered == attempt.screw) feeder.confirmRejected(attempt.screw);
      runs.push(report);
      for (attempt in report.attempts) results.push(attempt.result);
      recordedScrewRun = run;
      return;
    }
    var active = screwing;
    if (active == null || active == recordedScrew) return;
    var result = active.tighteningResult;
    if (result == null) return;
    results.push({
      fastening: result.fastening,
      torqueNm: result.torqueNm,
      angle: result.angle,
      outcome: result.outcome
    });
    recordedScrew = active;
  }

  /** Whether the finished step's fastening was accepted: installed by its run, or tightened OK by its one attempt. */
  public function accepted():Bool {
    var report = screwRun == null ? null : screwRun.runReport();
    if (report != null) return report.finished && !report.failed && report.installed() != null;
    var result = screwing == null ? null : screwing.tighteningResult;
    return result != null && result.outcome == robotkit.tool.ScrewdriverContract.OK;
  }

  static function livePart(part:SimulationAssemblyPart):Transform3 {
    var pose = part.pose();
    return Transform3.from(Vec3.fromArray(pose.position),
      new Quat(pose.rotation[0], pose.rotation[1], pose.rotation[2], pose.rotation[3]));
  }

  /** The skill of one `screw` step. */
  public function screwSkill(invocation:ScrewInvocation,
      configuration:Null<motionkit.kinematics.SixAxisConfiguration>):Skill {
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
      var matches = [for (report in runs) if (report.fastening == job.fastening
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
          var evidence = registeredWork(job.frame);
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
            MissionPlayer.ARM_ACCELERATION,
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
    var driver = mountedDriver(tool, 'Fastening "${job.fastening}" has no unique mounted screwdriver observer');
    var screw = assemblyParts.get("project:" + job.screw);
    var tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (tcp == null) throw "Screwdriver lost its physical TCP";
    arm = armOf(driver, capacity, tcp.id);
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
        var evidence = registeredWork(job.frame);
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
      MissionPlayer.ARM_ACCELERATION,
      null,
      state.modelRevision,
      state.calibrationRevision);
    var solver = new ManipulatorKinematics(arm, 1e-8);
    solver.preferTargetOrientation = true;
    var compiler = new ProgramCompiler(solver,
      planning.validation(),
      MissionPlayer.FRAME,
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
    var cached = new CachedJointMotion(executing);
    var prepareTravel:Null<Void->Null<String>> = null;
    if (plannedTravel) {
      jointMotions.keep("screw:" + job.screw, cached);
      prepareTravel = () -> {
        if (executing.shutdownPlanning()
          != 0) throw "Screw transfer planner did not stop before replacing its collision world";
        if (cached.space != null) cached.space.dispose();
        cached.space = null;
        executing.reset();
        var reference = jointMotions.startingJointPositions(executing, planningArm.jointIndices());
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
        var planned = collision.planner(planningArm,
          reference,
          collision.snapshot([], forcedCarriers),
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
      var present = signals.read(sensorName);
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

  function requiresScrewRegistration(job:SceneScrew):Bool {
    for (step in mission.steps) if (step.kind == "findWork"
      && step.contactWork != null && step.contactWork.frame == job.frame) return true;
    return false;
  }
}

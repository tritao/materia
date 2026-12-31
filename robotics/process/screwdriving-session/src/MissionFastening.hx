package materia.process.screwdriving.session;

import materia.sim.runtime.SessionBuildContext;
import materia.motion.kinematics.IkTolerance;
import materia.motion.robot.CartesianAdmittance;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.PlanningLimits;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.ServoSession;
import materia.process.screwdriving.ChannelScrewdriverOutputs;
import materia.process.screwdriving.FasteningRunReport;
import materia.process.screwdriving.FasteningRunReport.FasteningPass;
import materia.process.screwdriving.ForceGuidedScrewEntry;
import materia.process.screwdriving.ScrewEntryController.ScrewEntryLimits;
import materia.process.screwdriving.ScrewEntrySearch;
import materia.process.screwdriving.ScrewPlan;
import materia.process.screwdriving.ScrewScenePlan;
import materia.process.screwdriving.ScrewdriverArmKinematics;
import materia.process.screwdriving.ScrewdrivingArmMotion;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.process.screwdriving.ScrewdrivingRunner.TighteningResult;
import materia.process.screwdriving.TighteningProgram;
import materia.process.screwdriving.simulation.SimulatedScrewdriver;
import materia.process.screwdriving.skill.DriveFastening;
import materia.process.screwdriving.skill.FasteningExecution;
import materia.cnc.controller.RobotCellAlarm;
import materia.motion.program.MotionOp;
import materia.motion.event.EventValue;
import materia.process.session.AssemblyRobot;
import materia.process.session.MissionCellSignals;
import materia.process.session.MissionJointMotions.CachedJointMotion;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionProcessSkill;
import materia.process.session.MissionProcessSkill.MissionCollisionPolicy;
import materia.process.session.MissionProcessSkill.MissionProbeTool;
import materia.process.session.MissionProcessSkill.MissionProcessHost;
import materia.process.session.MissionProcessSkill.MissionStepFault;
import materia.process.session.MissionRegistration.RegisteredWorkEvidence;
import materia.process.session.SimulationAssemblyParts;
import materia.process.session.SimulationAssemblyParts.SimulationAssemblyPart;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch;
import materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver;
import materia.process.screwdriving.SceneScrewDefinition;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.SceneScrewInvocation.ScrewInvocation;
import materia.robot.localization.Localization;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.model.SteadyLoads;
import materia.robot.skill.Skill;
import materia.robot.spatial.Wrench3;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Simulated fastening devices serving a mission robot. */
typedef MissionFasteningDevices = {
  screwdrivers:Array<SimulatedScrewdriver>,
  screwFeeders:Array<SimulatedScrewFeeder>,
  blowFeeds:Array<SimulatedBlowFeed>
};

/**
 * A mission robot's screwdriving: each `screw` step picks its screw, finds the entry (by force when the mission asks for
 * it), and tightens to the joint's program, replacing a rejected screw when the job declares a recovery. Keeps the
 * measured result of every attempt.
 */
class MissionFastening implements MissionProcessSkill {
  public static inline final ID = "fastening";
  /** Measured results from the named fastenings, including a failed pickup. */
  public final results:Array<TighteningResult> = [];
  public final runs:Array<FasteningRunReport> = [];
  /** The arm that works the screwdriver, with its spindle where it last stood; null when the mission needs none. */
  public private(set) var screwArm:Null<Manipulator>;
  /** The runner of the attempt running now, or of the last one. */
  public private(set) var screwing:Null<ScrewdrivingRunner> = null;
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
  final host:MissionProcessHost;
  final registeredWork:(String) -> Null<RegisteredWorkEvidence>;
  var screwRun:Null<FasteningExecution> = null;
  var recordedScrewRun:Null<FasteningExecution> = null;
  var recordedScrew:Null<ScrewdrivingRunner> = null;

  public function new(devices:MissionFasteningDevices, host:MissionProcessHost) {
    this.host = host;
    this.screwdrivers = devices.screwdrivers;
    this.screwFeeders = devices.screwFeeders;
    this.blowFeeds = devices.blowFeeds;
    this.mission = host.mission;
    this.robot = host.robot;
    this.project = host.project;
    this.ownTools = host.ownTools;
    this.assemblyParts = host.assemblyParts;
    this.localization = host.localization;
    this.signals = host.signals;
    this.registeredWork = host.registeredWork;
    this.screwArm = missionArm(mission, ownTools, robot);
  }

  /** The fastening skill of a player's program, or null without one. */
  public static function of(player:MissionPlayer):Null<MissionFastening> return player.processSkill(ID) as? MissionFastening;

  /** The fastening skill of a player's program; throws without one. */
  public static function require(player:MissionPlayer):MissionFastening
    return of(player) ?? throw Exception("Mission has no fastening skill");

  public function id():String return ID;

  public function handles(kind:String):Bool return kind == "screw";

  public function skill(step:SceneArtifactMissionStep,
      configuration:Null<materia.motion.kinematics.SixAxisConfiguration>):Skill {
    final job = ScrewdrivingArtifact.invocation(step);
    if (job == null) throw "Screw mission step has no fastening definition";
    return screwSkill(job, configuration);
  }

  public function finished(step:SceneArtifactMissionStep, succeeded:Bool):Null<MissionStepFault> {
    record(step);
    if (!succeeded || step.kind != "screw") return null;
    final invocation = ScrewdrivingArtifact.invocation(step);
    if (invocation == null) return null;
    return switch invocation {
      case Required(job):
        accepted() ? null : {
          message: 'Required fastening "${job.fastening}" failed after its qualified recovery attempts',
          alarm: RobotCellAlarm.FasteningFailure
        };
      case _:
        null;
    };
  }

  public function resumesAfterStop(kind:String):Bool return kind == "screw";

  public function collisionPolicy():Null<MissionCollisionPolicy> return FasteningCollisionPolicy(mission, ownTools);

  public function probeTool(tool:SceneArtifactRobotTool):Null<MissionProbeTool> {
    if (tool.kind != "screwdriver") return null;
    final capability = ScrewdrivingArtifact.screwdriver(tool);
    if (capability == null) throw "Contact registration lost its screwdriver capability";
    final contacts = [for (sensor in project.robotSensors()) if (sensor.kind == "tool_contact"
      && sensor.mount.occurrence == tool.contact.occurrence && sensor.mount.connector == tool.contact.connector)
      sensor];
    if (contacts.length != 1) {
      throw "Contact registration needs one fresh digital contact sensor at the screwdriver TCP";
    }
    final tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (tcp == null) throw "Contact registration lost its selected probe TCP";
    return {
      sensorId: contacts[0].id,
      sensorKind: "tool_contact",
      safeOutputs: [
        MotionOp.SetOutput(tool.channel, EventValue.Digital(false)),
        MotionOp.SetOutput(capability.directionChannel, EventValue.Digital(false)),
        MotionOp.SetOutput(capability.programChannel, EventValue.Analog(0.0)),
        MotionOp.SetOutput(capability.vacuumChannel, EventValue.Digital(false))
      ],
      contactMember: capability.bitMember,
      arm: missing -> armAtSpindle(tool, capability, tcp.id, missing)
    };
  }

  /** The arm that works the mission's screwdriver, or null when no step drives a screw or probes with one. */
  static function missionArm(mission:SceneArtifactMission,
      ownTools:Array<SceneArtifactRobotTool>,
      robot:AssemblyRobot):Null<Manipulator> {
    final workSteps = [for (step in mission.steps) if (step.kind == "screw" || step.kind == "findWork") step];
    var needsScrewArm = false;
    for (step in workSteps) {
      if (step.kind == "screw") {
        needsScrewArm = true;
      }
      else {
        final at = step.at;
        if (at != null) {
          for (tool in ownTools) {
            if (tool.kind == "screwdriver"
              && tool.contact.occurrence == at.occurrence && tool.contact.connector == at.connector) {
              needsScrewArm = true;
              break;
            }
          }
        }
      }
      if (needsScrewArm) break;
    }
    if (!needsScrewArm) return null;
    final tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
    if (tools.length != 1) throw "Screw mission needs exactly one screwdriver";
    final tool = tools[0];
    final capacity = ScrewdrivingArtifact.screwdriver(tool);
    final tcp = robot.toolFrames.get(tool.contact.occurrence);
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
    final found = [for (driver in screwdrivers) if (driver.runtime == robot.runtime
      && driver.sensorId == tool.sensor && driver.channels.start == tool.channel) driver];
    if (found.length != 1) throw missing;
    return found[0];
  }

  function armOf(driver:SimulatedScrewdriver, capability:SceneArtifactScrewdriver, tip:String):Manipulator {
    final arm = ScrewdriverArmKinematics.atSpindle(robot.model,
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
    final run = screwRun;
    if (run != null) {
      if (run == recordedScrewRun) return;
      final report = run.runReport();
      for (attempt in report.attempts) {
        if (attempt.disposition
          == materia.process.screwdriving.FasteningRunReport.ScrewDisposition.Rejected) {
          for (feeder in blowFeeds) {
            if (feeder.model.transport.delivered == attempt.screw) feeder.confirmRejected(attempt.screw);
          }
        }
      }
      runs.push(report);
      for (attempt in report.attempts) results.push(attempt.result);
      recordedScrewRun = run;
      return;
    }
    final active = screwing;
    if (active == null || active == recordedScrew) return;
    final result = active.tighteningResult;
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
    final report = screwRun?.runReport();
    if (report != null) return report.finished && !report.failed && report.installed() != null;
    final result = screwing?.tighteningResult;
    return result != null && result.outcome == materia.robot.tool.ScrewdriverContract.OK;
  }

  static function livePart(part:SimulationAssemblyPart):Transform3 {
    final pose = part.pose();
    return Transform3.from(Vec3.fromArray(pose.position),
      Quat(pose.rotation[0], pose.rotation[1], pose.rotation[2], pose.rotation[3]));
  }

  /** The skill of one `screw` step. */
  public function screwSkill(invocation:ScrewInvocation,
      configuration:Null<materia.motion.kinematics.SixAxisConfiguration>):Skill {
    screwRun = null;
    final job = materia.process.screwdriving.SceneScrewInvocation.job(invocation, mission.steps);
    if (job == null) throw "Screw invocation lost its qualified CAD job";
    final pass:FasteningPass = switch invocation {
      case Single(_), Required(_):
        SinglePass;
      case Snug(_, _):
        SnugPass;
      case Final(_):
        FinalPass;
    };
    final stopAtSeat = pass == SnugPass;
    final slot = switch invocation {
      case Snug(_, slot):
        slot;
      case _:
        job.slot;
    };
    var prior:Null<FasteningRunReport> = null;
    if (pass == FinalPass) {
      final matches = [for (report in runs) if (report.fastening == job.fastening
        && report.pass == SnugPass) report];
      if (matches.length != 1 || !matches[0].finished
        || matches[0].fault != null) {
        throw 'Final fastening "${job.fastening}" needs its exact completed snug report';
      }
      prior = matches[0];
      if (prior.failed) {
        final skipped = materia.process.screwdriving.skill.SkippedFinalFastening(prior);
        screwRun = skipped;
        return skipped;
      }
    }
    final previous = prior;
    final recovery = job.recovery;
    if (recovery == null) {
      if (pass
        != SinglePass) {
        throw 'Staged fastening "${job.fastening}" needs an explicit replacement and reject policy';
      }
      return screwAttempt(job, configuration);
    }
    final installed = previous?.installed() ?? job.screw;
    if (installed == null || (installed != job.screw && installed
      != recovery.replacement.screw)) {
      throw 'Final fastening "${job.fastening}" has no declared installed supply';
    }
    final firstJob = installed == job.screw ? job : SceneScrewDefinition.replacement(job);
    final attemptLimit = previous == null ? 2 : 3 - previous.attempts.length;
    if (previous != null && (previous.attempts.length < 1
      || previous.attempts.length > 2 || (previous.attempts.length == 2 && installed != recovery.replacement.screw))) {
      throw 'Final fastening "${job.fastening}" has an inconsistent snug supply history';
    }
    final tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
    final sensor = tools.length == 1 ? tools[0].sensor : null;
    if (sensor == null) throw "Fastening recovery lost its screwdriver sensor";
    final activeSensor = sensor;
    final bin = assemblyParts.get("project:" + recovery.rejectMember);
    final activeJob = job;
    final activeRecovery = recovery;
    final sequence = DriveFastening(activeJob.fastening,
      (index) -> {
        final selected = index == 0 ? firstJob : SceneScrewDefinition.replacement(activeJob);
        final skill = screwAttempt(selected, configuration, true, pass == FinalPass && index == 0, stopAtSeat, slot);
        return {screw: selected.screw, runner: skill.runner, skill: skill};
      }, (failed) -> materia.process.screwdriving.skill.RecoverScrew(failed,
        localization,
        () -> livePart(bin).compose(ScrewScenePlan.frame(activeRecovery.reject)),
        activeSensor), attemptLimit, pass);
    screwRun = sequence;
    return sequence;
  }

  function screwEntrySearchFactory(job:SceneScrew,
      arm:Manipulator, tool:SceneArtifactRobotTool):Null<(ScrewPlan) -> Null<ScrewEntrySearch>> {
    final profile:Null<SceneArtifactScrewEntrySearch> = ScrewdrivingArtifact.settings(mission).screwEntrySearch;
    if (profile == null) return null;
    if (project.robotSensors() == null)
      throw 'Fastening "${job.fastening}" force search has no declared robot sensors';
    final declarations = [for (sensor in project.robotSensors()) if (sensor.id == profile.sensor
      && sensor.kind == "force_torque") sensor];
    if (declarations.length != 1 || declarations[0].mount.occurrence != tool.contact
      .occurrence) {
      throw 'Fastening "${job.fastening}" force search sensor "${profile.sensor}" is not mounted on its screwdriver';
    }
    final runtimeSensors = [for (sensor in robot.model.sensors) if (sensor.id == profile.sensor) sensor];
    if (runtimeSensors.length != 1 || runtimeSensors[0].kind != "force_torque" || runtimeSensors[0].frame
      == null) {
      throw 'Fastening "${job.fastening}" has no mounted force/torque frame for sensor "${profile.sensor}"';
    }
    final mountedSensorFrame:Null<Frame> = runtimeSensors[0].frame;
    final tcp:Null<Frame> = robot.toolFrames.get(tool.contact.occurrence);
    if (mountedSensorFrame == null || tcp == null || mountedSensorFrame.link
      != tcp.link) {
      throw 'Fastening "${job.fastening}" force/torque sensor must share the screwdriver TCP link';
    }
    final sensorFrame:Frame = mountedSensorFrame;
    final sensorPose = Transform3.from(Vec3(sensorFrame.position[0], sensorFrame.position[1],
      sensorFrame.position[2]),
      Quat(sensorFrame.rotation[0], sensorFrame.rotation[1], sensorFrame.rotation[2], sensorFrame.rotation[3]));
    final tcpPose = Transform3.from(Vec3(tcp.position[0], tcp.position[1], tcp.position[2]),
      Quat(tcp.rotation[0], tcp.rotation[1], tcp.rotation[2], tcp.rotation[3]));
    final tcpFromSensor = ForceGuidedScrewEntry.sensorTransformAtTcp(sensorPose, tcpPose);
    // The feed slide is a spring while the arm searches; the controller measures the tip through it.
    final capacity = ScrewdrivingArtifact.screwdriver(tool);
    if (capacity == null) throw 'Fastening "${job.fastening}" force search lost its screwdriver capability';
    var feedJoint = -1;
    for (index in 0...robot.model.joints.length) {
      if (robot.model.joints[index].id
        == capacity.feedJoint) {
        feedJoint = index;
      }
    }
    if (feedJoint < 0) throw 'Fastening "${job.fastening}" force search lost its feed slide';
    final feed = {
      joint: feedJoint,
      axisAtTcp: ScrewdriverArmKinematics.feedAxisAtTip(robot.model, tcp.id,
        capacity.feedJoint)
    };
    final activeProfile = profile;
    return (plan:ScrewPlan) -> {
      if (plan == null
        || plan.fastening != job.fastening) {
        throw "Force search received a different CAD fastening plan";
      }
      final requiredTravel = materia.process.screwdriving.ScrewEntrySearchBounds.requiredTravelMeters(plan.approach,
        activeProfile.entryAdvanceMeters,
        activeProfile.regionHalfUMeters,
        activeProfile.regionHalfVMeters,
        activeProfile.maximumLinearSpeed * activeProfile.maximumStepSeconds);
      final minimumRunSeconds = materia.process.screwdriving.ScrewEntrySearchBounds.minimumRunSeconds(plan.approach,
        activeProfile.entryAdvanceMeters,
        activeProfile.approachSpeed,
        activeProfile.spiralRadiusMeters,
        activeProfile.spiralPitchMeters,
        activeProfile.spiralSpeed);
      if (activeProfile.maximumTravelMeters < requiredTravel || activeProfile.maximumRunSeconds
        < minimumRunSeconds) {
        throw 'Fastening "${job.fastening}" force-search bounds cannot cover its CAD approach and spiral';
      }
      final nominalEntry = ScrewScenePlan.frame(job.entry);
      var halfU = activeProfile.regionHalfUMeters;
      var halfV = activeProfile.regionHalfVMeters;
      // How far the measured depth can sit from the true one: the motion within one sample and step.
      var depthTolerance = activeProfile.maximumLinearSpeed * (activeProfile.maximumAgeSeconds
        + activeProfile.maximumStepSeconds);
      final evidence = registeredWork(job.frame);
      if (evidence != null) {
        final nominalNormal = nominalEntry.transformVectorVec(Vec3(0, 0, 1)).normalized();
        final nominalU = nominalEntry.transformVectorVec(Vec3(1, 0, 0)).normalized();
        final nominalV = nominalEntry.transformVectorVec(Vec3(0, 1, 0)).normalized();
        final registered = evidence.envelope.region(nominalEntry.translation(),
          nominalNormal,
          nominalU,
          nominalV,
          evidence.rootWork);
        halfU = Math.min(halfU, registered.halfU);
        halfV = Math.min(halfV, registered.halfV);
        depthTolerance += registered.normalTravel;
      }
      final limits = ScrewEntryLimits({
        contactForceN: activeProfile.contactForceN,
        contactThresholdN: activeProfile.contactThresholdN,
        confirmationSamples: activeProfile.confirmationSamples,
        approachSpeed: activeProfile.approachSpeed,
        maximumLinearSpeed: activeProfile.maximumLinearSpeed,
        spiralRadius: activeProfile.spiralRadiusMeters,
        spiralPitch: activeProfile.spiralPitchMeters,
        spiralSpeed: activeProfile.spiralSpeed,
        trackingGainPerSecond: activeProfile.spiralTrackingGainPerSecond,
        trackingTolerance: activeProfile.spiralTrackingToleranceMeters,
        entryAdvance: activeProfile.entryAdvanceMeters,
        stallSeconds: activeProfile.stallSeconds
      });
      final admittance = CartesianAdmittance(Wrench3(Vec3(0, 0, -activeProfile.contactForceN),
        Vec3.zero()),
        activeProfile.virtualMass,
        activeProfile.damping,
        activeProfile.maximumLinearSpeed,
        activeProfile.maximumAngularSpeed,
        activeProfile.maximumStepSeconds);
      // The search streams short planned chunks, as a force-controlled cell streams positions: the drives' position
      // loops track them, so an arm held back by contact builds force up to its ratings instead of yielding like a
      // bare velocity loop. The lead covers one missed control step.
      final revisions = robot.runtime.snapshot();
      final motionLimits = PlanningLimits.ofGroup(arm,
        SteadyLoads(),
        MissionPlayer.ARM_ACCELERATION,
        null,
        revisions.modelRevision,
        revisions.calibrationRevision);
      final servo = ServoSession(robot.robot,
        arm,
        activeProfile.maximumStepSeconds,
        1e-3,
        1e-4,
        materia.motion.robot.ServoPlan.ServoPlanOptions(revisions.modelRevision,
        revisions.calibrationRevision,
        2 * activeProfile.maximumStepSeconds,
        motionLimits.acceleration));
      return ForceGuidedScrewEntry(servo,
        limits,
        admittance,
        plan.entry,
        {
          sensorId: activeProfile.sensor,
          sensorFrame: sensorFrame.id,
          tcpFromSensor: tcpFromSensor,
          maximumAgeNs: Int64.fromFloat(activeProfile.maximumAgeSeconds * 1e9)
        },
        {
          depthTolerance: depthTolerance,
          maximumForceN: activeProfile.maximumForceN,
          maximumTorqueNm: activeProfile.maximumTorqueNm,
          maximumTravelMeters: activeProfile.maximumTravelMeters,
          maximumTravelRadians: activeProfile.maximumTravelRadians,
          maximumRunSeconds: activeProfile.maximumRunSeconds,
          regionHalfU: halfU,
          regionHalfV: halfV
        },
        feed);
    };
  }

  function screwAttempt(job:SceneScrew,
      configuration:Null<materia.motion.kinematics.SixAxisConfiguration>,
      plannedTravel:Bool = false,
      retightening:Bool = false,
      stopAtSeat:Bool = false,
      slot:Int = 0):materia.process.screwdriving.skill.DriveScrew {
    final tools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
    var arm = screwArm;
    if (tools.length != 1 || arm == null) throw 'Fastening "${job.fastening}" has no configured screwdriver arm';
    final tool = tools[0];
    final capacity = ScrewdrivingArtifact.screwdriver(tool);
    final sensor = tool.sensor;
    if (capacity == null || sensor == null) throw 'Fastening "${job.fastening}" lost its screwdriver capability';
    final driver = mountedDriver(tool, 'Fastening "${job.fastening}" has no unique mounted screwdriver observer');
    final screw = assemblyParts.get("project:" + job.screw);
    final tcp = robot.toolFrames.get(tool.contact.occurrence);
    if (tcp == null) throw "Screwdriver lost its physical TCP";
    arm = armOf(driver, capacity, tcp.id);
    final work = assemblyParts.get("project:" + job.frame);
    final presenter = (switch (job.delivery) {
      case Presented: true;
      default: false;
    }) ? assemblyParts.get("project:" + job.presenter) : null;
    final clamped = assemblyParts.get("project:" + job.clamped);
    var clampedBody = clamped.freeObject ? clamped.freeBody() : null;
    if (clampedBody != null && clampedBody.motion != materia.sim.MotionType.Dynamic) clampedBody = null;
    final registeredFrame = requiresScrewRegistration(job);
    final workPose = () -> {
      if (registeredFrame) {
        final evidence = registeredWork(job.frame);
        if (evidence
          == null) {
          throw 'Fastening "${job.fastening}" has no accepted measured placement for work frame "${job.frame}"';
        }
        return evidence.world;
      }
      return livePart(work);
    };
    final qualifiedSlot = slot == 0 ? job.slot : slot;
    final screwJoint = ScrewScenePlan.joint(job, capacity.springRate);
    final threadEngagement = ScrewdrivingArtifact.settings(mission).screwEngagement;
    final physicalThread = threadEngagement != null
      && threadEngagement.mode
      == materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagementMode.PhysicalThread;
    final finalContact = driver.configure(qualifiedSlot, {program: TighteningProgram(job.program,
      stopAtSeat), joint: screwJoint, screw: screw.freeBody(), hand: job.hand, fixture: work,
      retightening: retightening, clamped: clampedBody, physicalThread: physicalThread, threadLeadMm: job.leadMm,
      physicalThreadMaxForceN: threadEngagement?.maximumAxialForceN,
      physicalThreadStiffnessNPerM: threadEngagement?.threadStiffnessNPerM,
      armOwnsAxialMotion: () -> {
        final currentRunner = screwing;
        return currentRunner != null && currentRunner.forceSearchOwnsAxialMotion();
      }, connection: {fastening: job.fastening, member: job.frame, face: job.threadFace},
        // The simulated device's thread is where the part physically is; only the plan uses the measured estimate.
        work: () -> ScrewScenePlan.work(job, livePart(work), screw.center)});
    if (retightening && finalContact == null) throw "Final setup lost its measured installed socket";
    final state = robot.runtime.snapshot();
    final planning = PlanningLimits.ofGroup(arm,
      SteadyLoads(),
      MissionPlayer.ARM_ACCELERATION,
      null,
      state.modelRevision,
      state.calibrationRevision);
    final solver = ManipulatorKinematics(arm, 1e-8);
    solver.preferTargetOrientation = true;
    final compiler = ProgramCompiler(solver,
      planning.validation(),
      MissionPlayer.FRAME,
      {
        maxVelocity: planning.velocity,
        maxAcceleration: planning.acceleration,
        maxJerk: planning.jerk,
        jerkProvenance: planning.jerkProvenance,
        startTolerances: planning.startTolerances(0.005)
      },
      {
        cartesianResolution: 0.002,
        maxJointJump: 0.2,
        positionTolerance: 0.00005,
        orientationTolerance: 0.02,
        ikTolerance: IkTolerance(0.00005, 0.001, 300, 0.03)
      }) {
        planningAssumptions = planning.assumptions.copy(),
        planCheck = planning.check()
      };
    final executing = ManipulatorMotion(robot.robot,
      compiler,
      (_) -> null,
      () -> robot.runtime.pollEvents(),
      arm.jointIndices());
    final planningArm = arm;
    final cached = CachedJointMotion(executing);
    var prepareTravel:Null<() -> Null<String>> = null;
    if (plannedTravel) {
      host.keepMotion("screw:" + job.screw, cached);
      prepareTravel = () -> {
        if (executing.shutdownPlanning()
          != 0) {
          throw "Screw transfer planner did not stop before replacing its collision world";
        }
        cached.space?.dispose();
        cached.space = null;
        executing.reset();
        final reference = host.startingJointPositions(executing, planningArm.jointIndices());
        var escape:Null<{screw:String, link:String, contacts:Array<String>}> = null;
        final current = screwing;
        if (current != null && current.tighteningResult != null
          && current.tighteningResult.outcome == materia.robot.tool.ScrewdriverContract.SCREW_LOST) {
          final activeCapacity = capacity;
          if (activeCapacity == null) throw "Lost-screw escape needs screwdriver capability";
          final spindle = [for (joint in robot.model.joints) if (joint.id == activeCapacity.spindleJoint) joint];
          if (spindle.length != 1) throw "Lost-screw escape needs its identified spindle joint";
          final jobPresenter = job.presenter;
          escape = {screw: job.screw,
            link: spindle[0].child.id,
            contacts: (switch (job.delivery) {
              case Presented: jobPresenter != null ? [jobPresenter, job.frame] : [job.frame];
              default: [job.frame];
            })};
        }
        final physicalThreadAttached = driver.physicalThreadAttached();
        var forcedCarriers:Null<Map<String, String>> = null;
        if (physicalThreadAttached) {
          final threadLink = robot.part("project:" + tool.contact.occurrence).linkIndex;
          if (threadLink < 0
            || threadLink >= robot.model.links.length) {
            throw 'Physical thread has invalid tool carrier link $threadLink';
          }
          forcedCarriers = Map<String, String>();
          forcedCarriers.set(job.screw, robot.model.links[threadLink].id);
        }
        final planned = host.planner(planningArm,
          reference,
          forcedCarriers,
          FasteningCollisionPolicy(mission, ownTools, job.screw, escape));
        cached.space = planned.space;
        compiler.motionPlanner = planned.planner;
        return null;
      };
    }
    final motion = ScrewdrivingArmMotion(executing, 0.08, 0.01, prepareTravel);
    motion.configuration = configuration;
    var blowing:Null<SimulatedBlowFeed> = null;
    switch job.delivery {
      case BlowFeed(id):
        final candidates = [for (feeder in blowFeeds) if (feeder.definition.id == id) feeder];
        if (candidates.length != 1) throw 'Fastening "${job.fastening}" lost its explicit blow-feed device "$id"';
        blowing = candidates[0];
      case Presented:
        {}
    }
    final deliveryDevice = blowing;
    final outputs = ChannelScrewdriverOutputs(robot.runtime, driver.channels);
    final searchFactory = screwEntrySearchFactory(job, arm, tool);
    final active = ScrewdrivingRunner(motion, outputs, () -> {
      final device = deliveryDevice;
      if (device != null) {
        final receipt = device.reading();
        return receipt != null && receipt.present;
      }
      final sensorName = job.presentSensor;
      if (sensorName == null) return false;
      final present = signals.read(sensorName);
      return present == null ? false : switch present {
        case Digital(value):
          value;
        case _:
          false;
      };
    }, searchFactory);
    screwing = active;
    final supplies = [for (feeder in screwFeeders) if (feeder.definition.presenter == job.presenter
      && feeder.definition.inventory.contains(job.screw)) feeder];
    if (supplies.length > 1) throw "Screw attempt has ambiguous feeder ownership";
    var preparation:Null<Skill> = (supplies.length == 0
      || retightening) ? null : materia.process.screwdriving.skill.WaitForScrewFeeder(supplies[0].select(job.screw),
      supplies[0].definition.deliveryTimeout + supplies[0].definition.trackDelay);
    if (deliveryDevice != null
      && !retightening) {
      preparation = materia.process.screwdriving.skill.ReceiveBlownScrew(deliveryDevice.select(job),
        deliveryDevice.definition.deliveryTimeout + deliveryDevice.definition.trackDelay,
        outputs,
        qualifiedSlot);
    }
    final presenterPart = presenter;
    return materia.process.screwdriving.skill.DriveScrew(active,
      localization,
      () -> {
        final resolvedPresenter = presenterPart;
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
    for (step in mission.steps) {
      if (step.kind == "findWork"
        && step.contactWork != null && step.contactWork.frame == job.frame) {
        return true;
      }
    }
    return false;
  }
}

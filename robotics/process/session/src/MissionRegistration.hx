package materia.process.session;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.collision.native.NativeCollisionWorld;
import materia.motion.event.EventValue;
import materia.motion.program.MotionOp;
import materia.motion.robot.ManipulatorMotion;
import materia.process.WeldingArtifact;
import materia.process.WeldingPlanRunner;
import materia.process.perception.ContactMeasurement;
import materia.process.perception.ContactPoseEnvelope;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.session.MissionCellServices.MissionContactSelection;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneContactRegistration.SceneContactWork;
import materia.robot.collision.CollisionClearance;
import materia.robot.localization.Localization;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.robot.skill.Skill;
import materia.robot.spatial.SpatialOps;
import materia.sim.runtime.SessionBuildContext;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** A work frame accepted by contact: where it is in the map and from the arm's root, and the observations behind it. */
internal typedef RegisteredWorkEvidence = {
  var world:Transform3;
  var rootWork:Transform3;
  var envelope:ContactPoseEnvelope;
  var measurements:Array<ContactMeasurement>;
}

/** Mission subsystems, localization and probe settings for `MissionRegistration`. */
internal typedef MissionRegistrationContext = {
  mission:SceneArtifactMission,
  robot:AssemblyRobot,
  project:SessionBuildContext,
  services:MissionCellServices,
  ownTools:Array<SceneArtifactRobotTool>,
  handling:MissionHandling,
  collision:MissionCollision,
  fastening:MissionFastening,
  localization:Localization,
  wheels:Null<WheelOdometryLocalization>,
  welding:Null<MissionWelding>,
  weldAcceleration:Float
};

/**
 * Contact registration of a mission's work frames: `findWork` steps touch the work with the welding torch or the
 * screwdriver, and the accepted frames stay valid until the robot leaves the station.
 */
internal class MissionRegistration {
  /** Accepted pose, remaining bounds and source observations retained across dock excursions. */
  public private(set) var work = Map<String, RegisteredWorkEvidence>();
  /** What the last probe was planned clear of, when a mission without a welding torch probes. */
  public private(set) var clearance:Null<CollisionClearance> = null;
  final mission:SceneArtifactMission;
  final robot:AssemblyRobot;
  final project:SessionBuildContext;
  final services:MissionCellServices;
  final ownTools:Array<SceneArtifactRobotTool>;
  final handling:MissionHandling;
  final collision:MissionCollision;
  final fastening:MissionFastening;
  final localization:Localization;
  final wheels:Null<WheelOdometryLocalization>;
  final welding:Null<MissionWelding>;
  final weldAcceleration:Float;
  var joints:ReadonlyArray<Int> = [];
  final newRegistration:Null<(SceneContactWork) -> materia.process.ContactRegistrationRunner>;

  /** `context.welding` does the probing when the mission welds; otherwise the tool at the steps' connector does. */
  public function new(context:MissionRegistrationContext) {
    this.mission = context.mission;
    this.robot = context.robot;
    this.project = context.project;
    this.services = context.services;
    this.ownTools = context.ownTools;
    this.handling = context.handling;
    this.collision = context.collision;
    this.fastening = context.fastening;
    this.localization = context.localization;
    this.wheels = context.wheels;
    this.welding = context.welding;
    this.weldAcceleration = context.weldAcceleration;
    final steps = [for (step in mission.steps) if (step.kind == "findWork") step];
    final activeWelding = context.welding;
    newRegistration = if (activeWelding != null) job -> activeWelding.registration(job) else if (steps.length == 0) null
      else probeRegistration(steps);
  }

  /** Forgets every accepted work frame: the robot leaves the station it measured them from, or starts over. */
  public function clear():Void work = Map<String, RegisteredWorkEvidence>();

  /** Measures the step's work frame and accepts the result. */
  public function findWork(job:SceneContactWork):Skill {
    work.remove(job.frame);
    final factory = newRegistration;
    if (factory == null) throw "Contact mission has no registration runner";
    final activeFactory = factory;
    return materia.process.skill.FindContactWork(() -> activeFactory(job), registration -> accept(job, registration));
  }

  /** The first pair of bodies closer than the last probe was planned to keep them, with the arm where it is now. */
  public function violation(contact:Bool):Null<ClearanceViolation> {
    final checked = clearance;
    if (checked == null) return null;
    final positions = robot.robot.snapshot().positions;
    return checked.violation([for (index in joints) positions.get(index)], contact);
  }

  /** Makes registration runners for the one torch or screwdriver at the connector every `findWork` step names. */
  function probeRegistration(steps:Array<SceneArtifactMissionStep>):(SceneContactWork) -> materia.process.ContactRegistrationRunner {
    final first:SceneArtifactMissionStep = steps[0];
    final at = first.at;
    if (at == null) throw "Contact registration needs its selected tool connector";
    for (step in steps) {
      if (step.at == null || step.at.occurrence != at.occurrence || step.at.connector
        != at.connector) {
        throw "One contact-registration mission must use one consistently mounted probe tool";
      }
    }
    final selected = [for (tool in ownTools) if ((tool.kind == "torch" || tool.kind == "screwdriver")
      && tool.contact.occurrence == at.occurrence && tool.contact.connector == at.connector) tool];
    if (selected.length
      != 1) {
      throw "Contact registration needs one declared torch or screwdriver at its selected connector";
    }
    final tool:SceneArtifactRobotTool = selected[0];
    var sensorId:String = "";
    var sensorKind:String = "";
    var channels:Null<materia.process.WelderProcessDevice.WelderChannels> = null;
    var safeOutputs:Array<MotionOp> = [];
    if (tool.kind == "torch") {
      final welder = WeldingArtifact.torch(tool);
      if (tool.sensor == null || welder == null) throw "Contact registration lost its torch sensor or capability";
      sensorId = tool.sensor;
      sensorKind = materia.process.tool.WeldSensor.KIND;
      channels = {arc: tool.channel, wireSpeed: welder.wireSpeedChannel, voltage: welder.voltageChannel};
    } else {
      final capability = ScrewdrivingArtifact.screwdriver(tool);
      if (capability == null) throw "Contact registration lost its screwdriver capability";
      final contacts = [for (sensor in project.robotSensors()) if (sensor.kind == "tool_contact"
        && sensor.mount.occurrence == at.occurrence && sensor.mount.connector == at.connector) sensor];
      if (contacts.length
        != 1) {
        throw "Contact registration needs one fresh digital contact sensor at the screwdriver TCP";
      }
      sensorId = contacts[0].id;
      sensorKind = "tool_contact";
      safeOutputs = [
        MotionOp.SetOutput(tool.channel, EventValue.Digital(false)),
        MotionOp.SetOutput(capability.directionChannel, EventValue.Digital(false)),
        MotionOp.SetOutput(capability.programChannel, EventValue.Analog(0.0)),
        MotionOp.SetOutput(capability.vacuumChannel, EventValue.Digital(false))
      ];
    }
    if (sensorId == ""
      || sensorKind == "") {
      throw "Contact registration did not select a typed probe sensor";
    }
    var arm = MissionPlayer.toolArmOf(robot, tool);
    final carrier = robot.part("project:" + tool.contact.occurrence);
    final tip = robot.toolFrames.get(tool.contact.occurrence);
    if (tip == null) throw "Contact registration lost its selected probe TCP";
    final probeTip:Frame = tip;
    final toolKinematicsEntry = handling.kinematics.get(tool.channel);
    if (toolKinematicsEntry == null) {
      handling.kinematics.set(tool.channel,
        {
          link: carrier.linkIndex,
          tip: AssemblyFrame(tip.position[0], tip.position[1], tip.position[2], tip.rotation[0], tip.rotation[1],
            tip.rotation[2], tip.rotation[3])
        });
    }
    final selectedKinematics = handling.kinematics.get(tool.channel);
    if (selectedKinematics == null) throw "Contact registration lost the selected tool's link and TCP";
    if (tool.kind == "screwdriver") {
      final capability = ScrewdrivingArtifact.screwdriver(tool);
      if (capability == null) throw "Contact registration lost its screwdriver capability";
      arm = fastening.armAtSpindle(tool,
        capability,
        tip.id,
        "Contact registration needs one mounted screwdriver observer");
    }
    final selectedTool = tool;
    final selectedSensor = sensorId;
    final selectedKind = sensorKind;
    final selectedArm = arm;
    final selectedScrewdriver = ScrewdrivingArtifact.screwdriver(tool);
    final selectedChannels = channels;
    final selectedSafe = safeOutputs.copy();
    var contactMember:Null<String> = null;
    if (selectedTool.kind == "screwdriver") {
      if (selectedScrewdriver == null) throw "Contact registration lost its screwdriver bit occurrence";
      contactMember = selectedScrewdriver.bitMember;
    }
    final selectedContactMember = contactMember;
    return job -> {
      final observed = localization.state();
      if (observed == null) throw "Contact registration requires an initialized map pose estimate";
      final nominal = job.nominal;
      final rootWork = SpatialOps.fromPose2(observed.pose).inverse()
        .compose(Transform3.from(Vec3(nominal.x, nominal.y, nominal.z),
        Quat(nominal.qx, nominal.qy, nominal.qz, nominal.qw)));
      var planningArm = selectedArm;
      if (selectedTool.kind == "screwdriver") {
        final capability = selectedScrewdriver;
        if (capability == null) throw "Contact registration lost its screwdriver capability";
        planningArm = fastening.armAtSpindle(selectedTool,
          capability,
          probeTip.id,
          "Contact registration lost its mounted screwdriver observer");
      }
      // Capture the post-probe-axis arm separately: haxeon has retained the
      // initial value when a reassigned local is captured by a closure.
      final probeArm:Manipulator = planningArm;
      final scene = collision.scene(probeArm, []);
      var wire:Null<materia.process.ProbeWire> = null;
      if (selectedTool.kind == "torch") {
        final capability = WeldingArtifact.torch(selectedTool);
        if (capability == null) throw "Contact registration lost its torch probe dimensions";
        final kinematics = selectedKinematics;
        if (kinematics == null) throw "Contact registration lost the torch TCP collision link";
        final tcp = kinematics.tip;
        wire = materia.process.ProbeWire.describe(scene, probeArm, {
          link: robot.model.links[kinematics.link].id,
          tip: Transform3.from(Vec3(tcp.x, tcp.y, tcp.z), Quat(tcp.qx, tcp.qy, tcp.qz, tcp.qw)),
          diameter: capability.wireDiameterMm * 0.001,
          stickout: capability.stickoutMm * 0.001,
          toolObjects: scene.memberObjects(selectedTool.members),
          workObjects: scene.memberObjects(MissionWelding.members(mission))
        });
      }
      final planned = scene.clearance(() -> NativeCollisionWorld());
      clearance = planned;
      joints = probeArm.jointIndices();
      final planning = WeldingPlanRunner.planning(probeArm, weldAcceleration, planned);
      final indices = probeArm.jointIndices();
      final motion = ManipulatorMotion(robot.robot,
        planning.compiler,
        (_) -> null,
        () -> robot.runtime.pollEvents(),
        indices);
      final probes = materia.process.ProbeMotionPlanner(probeArm, planning.compiler, planned, wire);
      final selection = MissionContactSelection(services, job,
        probes, () -> {
          final snapshot = robot.robot.snapshot();
          return [for (index in indices) snapshot.positions.get(index)];
        }, selectedTool.contact.occurrence, selectedContactMember);
      final probe = materia.process.ContactProbeRunner(motion,
        probes,
        selectedChannels,
        selectedSensor,
        () -> materia.motion.robot.ServoSession(robot.robot, probeArm),
        {
          mappings: null,
          sensorKind: selectedKind,
          coordinateFrame: robot.rootLink,
          safeOutputs: selectedSafe
        });
      return materia.process.ContactRegistrationRunner(probe, selection.sequence(rootWork));
    };
  }

  /** Anchors a finished registration in the map and keeps its evidence, or throws when the robot's pose is not good enough. */
  function accept(job:SceneContactWork, registration:materia.process.ContactRegistrationRunner):Void {
    if (registration == null || registration.sequence == null || registration.sequence.result
      == null) {
      throw "Contact registration completed without its accepted pose and source evidence";
    }
    final measured = registration.workFrame;
    if (measured == null) throw "Contact registration completed without its accepted pose and source evidence";
    final envelope = registration.sequence.envelope;
    final measurements = registration.sequence.measurements;
    if (!envelope.containsWorkFrame(measured) || measurements.length
      != 6) {
      throw "Contact registration pose or six typed source observations fall outside the saved uncertainty contract";
    }
    final snapshot = robot.robot.snapshot();
    var worldFromRoot:Transform3;
    if (wheels != null) {
      final estimate = wheels.state();
      if (estimate == null
        || estimate.referenceFrame != MissionPlayer.FRAME || estimate.bodyFrame != robot.rootLink
        || estimate.sequence != snapshot.sourceSequence
        || estimate.sourceTimestampNs != snapshot.sourceTimestampNs
        || estimate.sourceClockId != snapshot.sourceClockId) {
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      }
      if (switch estimate.quality {
        case materia.robot.localization.LocalizationQuality.Invalid:
          true;
        case _:
          false;
      }) {
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      }
      // ContactRegistrationSequence bounds and validates the measured arm-root
      // fit. The wheel map's global gauge is shared with welding; its absolute
      // covariance is not the local contact-search envelope.
      worldFromRoot = SpatialOps.fromPose2(estimate.pose);
    } else {
      final estimate = localization.state();
      if (estimate == null
        || estimate.referenceFrame != MissionPlayer.FRAME || estimate.bodyFrame != robot.rootLink
        || estimate.sequence != snapshot.sourceSequence) {
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      }
      if (switch estimate.quality {
        case materia.robot.localization.LocalizationQuality.Invalid:
          true;
        case _:
          false;
      }) {
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      }
      final covariance = estimate.covariance;
      final planarTrace = covariance.xx + covariance.yy;
      final planarSpread = Math.sqrt(Math.max(0.0,
        (covariance.xx - covariance.yy) * (covariance.xx - covariance.yy) + 4.0 * covariance.xy * covariance.xy));
      final positionThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, 0.5 * (planarTrace + planarSpread)));
      final headingThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, covariance.yawYaw));
      final positionEnvelope = job.translation.length < 2 ? 0.0 : Math.min(job.translation[0], job.translation[1]);
      final headingEnvelope = job.rotation.length < 3 ? 0.0 : job.rotation[2];
      if (positionThreeSigma > positionEnvelope || headingThreeSigma
        > headingEnvelope) {
        throw 'Contact registration map uncertainty exceeds the saved contact envelope: '
          + '3σ position=${positionThreeSigma} m / ${positionEnvelope} m, '
          + 'heading=${headingThreeSigma} rad / ${headingEnvelope} rad';
      }
      worldFromRoot = SpatialOps.fromPose2(estimate.pose);
    }
    welding?.acceptMapFrame(job.frame, worldFromRoot.compose(measured));
    work.set(job.frame,
      {world: worldFromRoot.compose(measured), rootWork: measured, envelope: envelope, measurements: measurements});
  }
}

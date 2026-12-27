package processkit.session;

import collisionkit.native.NativeCollisionWorld;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneContactRegistration.SceneContactWork;
import motionkit.event.EventValue;
import motionkit.program.MotionOp;
import motionkit.robot.ManipulatorMotion;
import processkit.WeldingPlanRunner;
import processkit.perception.ContactMeasurement;
import processkit.perception.ContactPoseEnvelope;
import processkit.session.MissionCellServices.MissionContactSelection;
import robotkit.collision.CollisionClearance;
import robotkit.localization.Localization;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.manipulation.ClearanceViolation;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.skill.Skill;
import robotkit.spatial.SpatialOps;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/** A work frame accepted by contact: where it is in the map and from the arm's root, and the observations behind it. */
internal typedef RegisteredWorkEvidence = {
  var world:Transform3;
  var rootWork:Transform3;
  var envelope:ContactPoseEnvelope;
  var measurements:Array<ContactMeasurement>;
}

/**
 * Contact registration of a mission's work frames: `findWork` steps touch the work with the welding torch or the
 * screwdriver, and the accepted frames stay valid until the robot leaves the station.
 */
internal class MissionRegistration {
  /** Accepted pose, remaining bounds and source observations retained across dock excursions. */
  public private(set) var work = new Map<String, RegisteredWorkEvidence>();
  /** What the last probe was planned clear of, when a mission without a welding torch probes. */
  public private(set) var clearance:Null<CollisionClearance> = null;
  var joints:ReadonlyArray<Int> = [];
  final newRegistration:Null<(SceneContactWork) -> processkit.ContactRegistrationRunner>;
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

  /** `welding` does the probing when the mission welds; otherwise the tool at the steps' connector does. */
  public function new(mission:SceneArtifactMission,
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
      weldAcceleration:Float) {
    this.mission = mission;
    this.robot = robot;
    this.project = project;
    this.services = services;
    this.ownTools = ownTools;
    this.handling = handling;
    this.collision = collision;
    this.fastening = fastening;
    this.localization = localization;
    this.wheels = wheels;
    this.welding = welding;
    this.weldAcceleration = weldAcceleration;
    var steps = [for (step in mission.steps) if (step.kind == "findWork") step];
    newRegistration = welding != null ? job -> welding.registration(job)
      : steps.length == 0 ? null : probeRegistration(steps);
  }

  /** Forgets every accepted work frame: the robot leaves the station it measured them from, or starts over. */
  public function clear():Void work = new Map<String, RegisteredWorkEvidence>();

  /** Measures the step's work frame and accepts the result. */
  public function findWork(job:SceneContactWork):Skill {
    work.remove(job.frame);
    var factory = newRegistration;
    if (factory == null) throw "Contact mission has no registration runner";
    final activeFactory = factory;
    return new processkit.skill.FindContactWork(() -> activeFactory(job), registration -> accept(job, registration));
  }

  /** The first pair of bodies closer than the last probe was planned to keep them, with the arm where it is now. */
  public function violation(contact:Bool):Null<ClearanceViolation> {
    var checked = clearance;
    if (checked == null) return null;
    var positions = robot.robot.snapshot().positions;
    return checked.violation([for (index in joints) positions.get(index)], contact);
  }

  /** Makes registration runners for the one torch or screwdriver at the connector every `findWork` step names. */
  function probeRegistration(steps:Array<SceneArtifactMissionStep>):(SceneContactWork) -> processkit.ContactRegistrationRunner {
    var first:SceneArtifactMissionStep = steps[0], at = first.at;
    if (at == null) throw "Contact registration needs its selected tool connector";
    for (step in steps) {
      if (step.at == null || step.at.occurrence != at.occurrence || step.at.connector
        != at.connector) {
        throw "One contact-registration mission must use one consistently mounted probe tool";
      }
    }
    var selected = [for (tool in ownTools) if ((tool.kind == "torch" || tool.kind == "screwdriver")
      && tool.contact.occurrence == at.occurrence && tool.contact.connector == at.connector) tool];
    if (selected.length
      != 1) {
      throw "Contact registration needs one declared torch or screwdriver at its selected connector";
    }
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
    var arm = MissionPlayer.toolArmOf(robot, tool),
      carrier = robot.part("project:" + tool.contact.occurrence),
      tip = robot.toolFrames.get(tool.contact.occurrence);
    if (tip == null) throw "Contact registration lost its selected probe TCP";
    var probeTip:Frame = tip;
    var toolKinematicsEntry = handling.kinematics.get(tool.channel);
    if (toolKinematicsEntry == null) {
      handling.kinematics.set(tool.channel,
        {
          link: carrier.linkIndex,
          tip: new AssemblyFrame(tip.position[0], tip.position[1], tip.position[2], tip.rotation[0], tip.rotation[1],
            tip.rotation[2], tip.rotation[3])
        });
    }
    var selectedKinematics = handling.kinematics.get(tool.channel);
    if (selectedKinematics == null) throw "Contact registration lost the selected tool's link and TCP";
    if (tool.kind == "screwdriver") {
      var capability = tool.screwdriver;
      if (capability == null) throw "Contact registration lost its screwdriver capability";
      arm = fastening.armAtSpindle(tool,
        capability,
        tip.id,
        "Contact registration needs one mounted screwdriver observer");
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
    return job -> {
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
        planningArm = fastening.armAtSpindle(selectedTool,
          capability,
          probeTip.id,
          "Contact registration lost its mounted screwdriver observer");
      }
      // Capture the post-probe-axis arm separately: haxeon has retained the
      // initial value when a reassigned local is captured by a closure.
      var probeArm:Manipulator = planningArm;
      var scene = collision.scene(probeArm, []);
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
      clearance = planned;
      joints = probeArm.jointIndices();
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

  /** Anchors a finished registration in the map and keeps its evidence, or throws when the robot's pose is not good enough. */
  function accept(job:SceneContactWork, registration:processkit.ContactRegistrationRunner):Void {
    if (registration == null || registration.sequence == null || registration.sequence.result
      == null) {
      throw "Contact registration completed without its accepted pose and source evidence";
    }
    var measured = registration.workFrame;
    if (measured == null) throw "Contact registration completed without its accepted pose and source evidence";
    var envelope = registration.sequence.envelope;
    var measurements = registration.sequence.measurements;
    if (!envelope.containsWorkFrame(measured) || measurements.length
      != 6) {
      throw "Contact registration pose or six typed source observations fall outside the saved uncertainty contract";
    }
    var snapshot = robot.robot.snapshot();
    var worldFromRoot:Transform3;
    if (wheels != null) {
      var estimate = wheels.state();
      if (estimate == null
        || estimate.referenceFrame != MissionPlayer.FRAME || estimate.bodyFrame != robot.rootLink
        || estimate.sequence != snapshot.sourceSequence
        || estimate.sourceTimestampNs != snapshot.sourceTimestampNs
        || estimate.sourceClockId != snapshot.sourceClockId) {
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      }
      if (switch estimate.quality {
        case robotkit.localization.LocalizationQuality.Invalid:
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
      var estimate = localization.state();
      if (estimate == null
        || estimate.referenceFrame != MissionPlayer.FRAME || estimate.bodyFrame != robot.rootLink
        || estimate.sequence != snapshot.sourceSequence) {
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      }
      if (switch estimate.quality {
        case robotkit.localization.LocalizationQuality.Invalid:
          true;
        case _:
          false;
      }) {
        throw "Contact registration cannot anchor its measured work frame without a fresh valid map pose";
      }
      var covariance = estimate.covariance;
      var planarTrace = covariance.xx + covariance.yy;
      var planarSpread = Math.sqrt(Math.max(0.0,
        (covariance.xx - covariance.yy) * (covariance.xx - covariance.yy) + 4.0 * covariance.xy * covariance.xy));
      var positionThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, 0.5 * (planarTrace + planarSpread)));
      var headingThreeSigma = 3.0 * Math.sqrt(Math.max(0.0, covariance.yawYaw));
      var positionEnvelope = job.translation.length < 2 ? 0.0 : Math.min(job.translation[0], job.translation[1]);
      var headingEnvelope = job.rotation.length < 3 ? 0.0 : job.rotation[2];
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

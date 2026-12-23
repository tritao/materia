package processkit.session;

import RobotKitRuntime;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import motionkit.kinematics.SixAxisConfiguration;
import processkit.pressbrake.PressBrakeChannels;
import processkit.pressbrake.PressBrakeRobotRequest;
import processkit.skill.BendRunner;
import processkit.skill.Regrip;
import processkit.tool.PressBrakeDevice;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.localization.Localization;
import robotkit.simulation.Simulation;
import robotkit.skill.Skill;

/** One running press-brake bend operation, exposing its process runner for ownership checks and diagnostics. */
interface BendOperation extends Skill {
  function bendRunner():BendRunner;
}

/** What a bending adapter reads from its mission player without depending on app or editor types. */
typedef MissionBendingHost = {
  var mission:SceneArtifactMission;
  var robot:AssemblyRobot;
  var robotIndex:Int;
  var cellRobots:Array<AssemblyRobot>;
  var simulation:Simulation;
  var timestep:Float;
  var project:SessionBuildContext;
  var handling:MissionHandling;
  var localization:Localization;
  var signals:MissionCellSignals;
  var viaMove:SceneArtifactMissionStep->Skill;
  var configurationFor:SceneArtifactMissionStep->Null<SixAxisConfiguration>;
}

/** Supplies press-brake bend and sheet-regrip skills backed by MachineKit's sheet-metal and stroke models. */
interface MissionBendingAdapter {
  function bendSkill(step:SceneArtifactMissionStep, host:MissionBendingHost):BendOperation;
  function regripSkill(step:SceneArtifactMissionStep, host:MissionBendingHost):Regrip;
}

/**
 * Press-brake bending and sheet regrip state for one mission robot: startup handshake image,
 * press-owned vacuum release permissions, and latest physical bend/regrip diagnostics.
 */
class MissionBending {
  /** Latest physical bend operation, retained for measured process diagnostics. */
  public var lastBend(default, null):Null<BendOperation> = null;
  /** Latest physical regrip operation, retained for release ownership checks. */
  public var lastRegrip(default, null):Null<Regrip> = null;
  final host:MissionBendingHost;
  final adapter:Null<MissionBendingAdapter>;

  public function new(host:MissionBendingHost, ?adapter:MissionBendingAdapter) {
    this.host = host;
    this.adapter = adapter;
  }

  /**
   * The process channels a robot cabinet's mission works its devices through: the press handshake when it bends.
   * Every other wired channel takes its value type from its terminal.
   */
  public static function processChannels(mission:Null<SceneArtifactMission>,
      control:SceneArtifactCellController):Null<Array<ProcessChannelDeclaration>> {
    if (mission == null || mission.controllerId != control.id
      || [for (step in mission.steps) if (step.kind == "bend") step].length == 0) return null;
    var requests = PressBrakeChannels.requestDeclarations();
    for (channel in requests) if (control.channels.indexOf(channel.id) < 0)
      throw 'Bending robot cabinet "${control.id}" has no wired output "${channel.id}"';
    return requests;
  }

  /** Seed the robot-owned request image before the first wire sample; safety comes from the actual runtime. */
  public function initializePressMission():Void {
    var motion = host.project.machineMotion(), configured = motion == null ? null : motion.pressBrake;
    if (configured == null || configured.bending == null) return;
    var programStep = 0, active = false;
    for (step in host.mission.steps) if (step.kind == "bend") {
      var job = step.bend;
      if (job == null) throw "Bending mission has no typed startup request image";
      programStep = job.programStep;
      active = true;
      break;
    }
    for (step in host.mission.steps) if (step.kind == "regrip") active = true;
    if (!active) return;
    var write = host.signals.valueWriter();
    if (write == null) throw "Bending mission has no typed startup request writer";
    var snapshot = host.robot.robot.snapshot();
    var safe = snapshot.faultCode == 0 && snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_READY;
    var device = new PressBrakeDevice(host.signals.read, write);
    device.request(new PressBrakeRobotRequest(false, false, false, programStep, false, false, false, safe));
  }

  /** Handling channel allowed to release its tool right now during a bend or regrip, or null. */
  public function releasingChannel(activeStep:SceneArtifactMissionStep):Null<String> {
    var regrip = lastRegrip;
    if (activeStep.kind == "regrip" && regrip != null && regrip.placingStock()) {
      var channel = host.handling.channelFor(activeStep);
      switch host.robot.runtime.channelValue(channel) {
        case Digital(false):
          return channel;
        case _:
      }
    }
    var bend = lastBend;
    if (activeStep.kind == "bend" && bend != null && bend.bendRunner().regripping()) {
      var channel = host.handling.channelFor(activeStep);
      switch host.robot.runtime.channelValue(channel) {
        case Digital(false):
          return channel;
        case _:
      }
    }
    return null;
  }

  public function bendSkill(step:SceneArtifactMissionStep):BendOperation {
    var provider = adapter;
    if (provider == null) throw "Bend mission has no installed press-brake bending adapter";
    var operation = provider.bendSkill(step, host);
    lastBend = operation;
    return operation;
  }

  public function regripSkill(step:SceneArtifactMissionStep):Regrip {
    var provider = adapter;
    if (provider == null) throw "Regrip mission has no installed press-brake bending adapter";
    var operation = provider.regripSkill(step, host);
    lastRegrip = operation;
    return operation;
  }

  public function reset():Void {
    lastBend = null;
    lastRegrip = null;
    initializePressMission();
  }
}

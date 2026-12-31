package materia.process.session;

import RobotKitRuntime;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.motion.kinematics.SixAxisConfiguration;
import materia.process.pressbrake.BendRunner;
import materia.process.pressbrake.PressBrakeChannels;
import materia.process.pressbrake.PressBrakeDevice;
import materia.process.pressbrake.PressBrakeRobotRequest;
import materia.process.skill.Regrip;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.localization.Localization;
import materia.robot.simulation.Simulation;
import materia.robot.skill.Skill;
import materia.sim.runtime.SessionBuildContext;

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
  var viaMove:(SceneArtifactMissionStep) -> Skill;
  var configurationFor:(SceneArtifactMissionStep) -> Null<SixAxisConfiguration>;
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
  public private(set) var lastBend:Null<BendOperation> = null;
  /** Latest physical regrip operation, retained for release ownership checks. */
  public private(set) var lastRegrip:Null<Regrip> = null;
  final adapter:Null<MissionBendingAdapter>;

  public function new(final host:MissionBendingHost, ?adapter:MissionBendingAdapter) {
    this.adapter = adapter;
  }

  /**
   * The process channels a robot cabinet's mission works its devices through: the press handshake when it bends.
   * Every other wired channel takes its value type from its terminal.
   */
  public static function processChannels(mission:Null<SceneArtifactMission>,
      control:SceneArtifactCellController):Null<Array<ProcessChannelDeclaration>> {
    if (mission == null || mission.controllerId != control.id
      || [for (step in mission.steps) if (step.kind == "bend") step].length == 0) {
      return null;
    }
    final requests = PressBrakeChannels.requestDeclarations();
    for (channel in requests) {
      if (!control.channels.contains(channel.id))
        throw 'Bending robot cabinet "${control.id}" has no wired output "${channel.id}"';
    }
    return requests;
  }

  /** Seed the robot-owned request image before the first wire sample; safety comes from the actual runtime. */
  public function initializePressMission():Void {
    final motion = host.project.machineMotion();
    final configured = motion?.pressBrake;
    if (configured == null || SheetBendingArtifact.pressBending(configured) == null) return;
    var programStep = 0;
    var active = false;
    for (step in host.mission.steps) {
      if (step.kind == "bend") {
        final job = SheetBendingArtifact.bend(step);
        if (job == null) throw "Bending mission has no typed startup request image";
        programStep = job.programStep;
        active = true;
        break;
      }
    }
    for (step in host.mission.steps) {
      if (step.kind == "regrip") active = true;
    }
    if (!active) return;
    final write = host.signals.valueWriter();
    if (write == null) throw "Bending mission has no typed startup request writer";
    final snapshot = host.robot.robot.snapshot();
    final safe = snapshot.faultCode == 0 && snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_READY;
    final device = PressBrakeDevice(host.signals.read, write);
    device.request(PressBrakeRobotRequest({programStep: programStep, safetyReady: safe}));
  }

  /** Handling channel allowed to release its tool right now during a bend or regrip, or null. */
  public function releasingChannel(activeStep:SceneArtifactMissionStep):Null<String> {
    final regrip = lastRegrip;
    if (activeStep.kind == "regrip" && regrip != null && regrip.placingStock()) {
      final channel = host.handling.channelFor(activeStep);
      if (host.robot.runtime.channelValue(channel) is Digital(false)) {
        return channel;
      }
    }
    final bend = lastBend;
    if (activeStep.kind == "bend" && bend != null && bend.bendRunner().regripping()) {
      final channel = host.handling.channelFor(activeStep);
      if (host.robot.runtime.channelValue(channel) is Digital(false)) {
        return channel;
      }
    }
    return null;
  }

  public function bendSkill(step:SceneArtifactMissionStep):BendOperation {
    final provider = adapter;
    if (provider == null) throw "Bend mission has no installed press-brake bending adapter";
    final operation = provider.bendSkill(step, host);
    lastBend = operation;
    return operation;
  }

  public function regripSkill(step:SceneArtifactMissionStep):Regrip {
    final provider = adapter;
    if (provider == null) throw "Regrip mission has no installed press-brake bending adapter";
    final operation = provider.regripSkill(step, host);
    lastRegrip = operation;
    return operation;
  }

  public function reset():Void {
    lastBend = null;
    lastRegrip = null;
    initializePressMission();
  }
}

package materia.machine.process.pressbrake;

import RobotKitRuntime;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.motion.kinematics.SixAxisConfiguration;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionProcessSkill;
import materia.process.session.MissionProcessSkill.MissionProcessHost;
import materia.process.session.MissionProcessSkill.MissionProcessSkillContributor;
import materia.process.session.MissionProcessSkill.MissionProcessSkillFactory;
import materia.process.session.MissionProcessSkill.MissionProgram;
import materia.process.pressbrake.BendRunner;
import materia.process.pressbrake.PressBrakeChannels;
import materia.process.pressbrake.PressBrakeDevice;
import materia.process.pressbrake.PressBrakeRobotRequest;
import materia.process.skill.Regrip;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.skill.Skill;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionKey;

/** One running press-brake bend operation, exposing its process runner for ownership checks and diagnostics. */
interface BendOperation extends Skill {
  function bendRunner():BendRunner;
}

/** Supplies press-brake bend and sheet-regrip skills backed by MachineKit's sheet-metal and stroke models. */
interface MissionBendingAdapter {
  function bendSkill(step:SceneArtifactMissionStep, host:MissionProcessHost):BendOperation;
  function regripSkill(step:SceneArtifactMissionStep, host:MissionProcessHost):Regrip;
}

/**
 * Press-brake bending and sheet regrip state for one mission robot: startup handshake image,
 * press-owned vacuum release permissions, and latest physical bend/regrip diagnostics.
 */
class MissionBending implements MissionProcessSkill {
  public static inline final ID = "bending";
  /** Latest physical bend operation, retained for measured process diagnostics. */
  public private(set) var lastBend:Null<BendOperation> = null;
  /** Latest physical regrip operation, retained for release ownership checks. */
  public private(set) var lastRegrip:Null<Regrip> = null;
  final adapter:Null<MissionBendingAdapter>;

  public function new(final host:MissionProcessHost, adapter:Null<MissionBendingAdapter>) {
    this.adapter = adapter;
  }

  /** The bending skill of a player's program, or null without one. */
  public static function of(player:MissionPlayer):Null<MissionBending> return player.processSkill(ID) as? MissionBending;

  /** The bending skill of a player's program; throws without one. */
  public static function require(player:MissionPlayer):MissionBending
    return of(player) ?? throw Exception("Mission has no bending skill");

  public function id():String return ID;

  public function handles(kind:String):Bool return kind == "bend" || kind == "regrip";

  public function skill(step:SceneArtifactMissionStep, configuration:Null<SixAxisConfiguration>):Skill
    return step.kind == "bend" ? bendSkill(step) : regripSkill(step);

  public function initialize():Void initializePressMission();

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
  function initializePressMission():Void {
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

  function bendSkill(step:SceneArtifactMissionStep):BendOperation {
    final provider = adapter;
    if (provider == null) throw "Bend mission has no installed press-brake bending adapter";
    final operation = provider.bendSkill(step, host);
    lastBend = operation;
    return operation;
  }

  function regripSkill(step:SceneArtifactMissionStep):Regrip {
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

private final class BendingFactory implements MissionProcessSkillFactory {
  public function new(final adapter:Null<MissionBendingAdapter>) {}

  public function usesHandling(step:SceneArtifactMissionStep):Bool return step.kind == "bend" || step.kind == "regrip";

  public function orientsHandlingTool(step:SceneArtifactMissionStep):Bool return step.kind == "regrip";

  public function create(host:MissionProcessHost):MissionProcessSkill return MissionBending(host, adapter);
}

/** Gives each mission program its bend and sheet-regrip skills. */
class MissionBendingContributor implements MissionProcessSkillContributor {
  /** Press-brake bending and sheet regrip adapter, when physical sheet stocks are present. */
  public static final ADAPTER = SessionKey<MissionBendingAdapter>("missions.bending",
    raw -> raw as? MissionBendingAdapter);

  public function new() {}

  public function channels(program:SceneArtifactMission,
      control:SceneArtifactCellController):Null<Array<ProcessChannelDeclaration>>
    return MissionBending.processChannels(program, control);

  public function prepare(build:SessionBuild, program:MissionProgram):MissionProcessSkillFactory
    return BendingFactory(build.get(ADAPTER));
}

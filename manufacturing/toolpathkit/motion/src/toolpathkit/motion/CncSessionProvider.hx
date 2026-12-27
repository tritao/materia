package toolpathkit.motion;

import processkit.session.AssemblyRobot;
import processkit.session.SessionBuild;
import processkit.session.SessionClaim.SessionClaimKind;
import processkit.session.SessionClaim.SessionClaims;
import processkit.session.SessionController;
import processkit.session.SessionKey;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;
import processkit.session.SimulationAssemblyParts;

private final class CncJobSlot {
  public final value:CncJob;

  public function new(value:CncJob) this.value = value;

  public static function wrap(value:CncJob):Any return CncJobSlot(value);
}

private final class SceneIdResolverSlot {
  public final value:(String) -> String;

  public function new(escaping value:(String) -> String) this.value = value;

  public static function wrap(escaping value:(String) -> String):Any return SceneIdResolverSlot(value);
}

private class PendingCnc {
  public var robot:Null<AssemblyRobot> = null;
  public var input:Null<(String) -> Null<motionkit.event.EventValue>> = null;

  public function new(public final robotId:String, public final interfaceManaged:Bool) {}
}

/** Runs the project's generated CNC job on the controller that owns it, once the stock it cuts exists. */
class CncSessionProvider implements SessionProvider {
  public static inline final ID = "cnc";
  /** CNC job supplied by the host document, when the project has one. */
  public static final JOB = SessionKey<CncJob>("cnc.job", raw -> (raw as? CncJobSlot)?.value, CncJobSlot.wrap);
  /** Maps an assembly occurrence id to its scene object id. */
  public static final RESOLVE_SCENE_ID = SessionKey<(String) -> String>("cnc.resolveSceneId",
    raw -> (raw as? SceneIdResolverSlot)?.value, SceneIdResolverSlot.wrap);
  static final PENDING = SessionKey<PendingCnc>("cnc.pending", raw -> raw as? PendingCnc);

  public function new() {}

  public function id():String return ID;

  /** The project's CNC program player, or null when the project has no CNC job. */
  public static function player(members:SessionMembers):Null<CncProgramPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? CncProgramPlayer
        ?? throw Exception("Expected CncProgramPlayer session member");
    }
    return null;
  }

  /** Why the project's CNC program stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    final cnc = player(members);
    return cnc?.failure;
  }

  /** The stock the project's CNC program is cutting, or null when it cuts none. */
  public static function stock(members:SessionMembers):Null<MachiningStock> {
    final cnc = player(members);
    return cnc?.stock;
  }

  /** The player of the project's G-code job, whatever the machine: CNC, print or hot-wire. */
  public static function toolpath(members:SessionMembers):Null<ToolpathPlayer> {
    final cnc = player(members);
    if (cnc != null) return cnc;
    final print = PrintSessionProvider.player(members);
    if (print != null) return print;
    for (member in members.membersOf("wire-cutting")) {
      if (member is ToolpathPlayer) return member;
    }
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {
    final job = build.get(JOB);
    if (job == null || !controller.owns(job.controllerId)) return;
    final control = controller.control;
    final interfaceManaged = control != null && control.kind == "cnc" && controller.controllerCount > 1;
    build.claim(controller.robotId, SessionClaimKind.Cnc);
    build.claim(SessionClaims.CELL, SessionClaimKind.Cnc);
    build.declareChannels(controller, CncProgramPlayer.processChannels(job, interfaceManaged));
    build.put(PENDING, PendingCnc(controller.robotId, interfaceManaged));
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    final pending = build.get(PENDING);
    if (pending == null || pending.robotId != controller.robotId) return;
    final id = controller.id();
    pending.robot = robot;
    pending.input = build.signals == null || id == null ? null : build.signals.inputFor(id);
  }

  public function environmentBuilt(build:SessionBuild):Void {
    final pending = build.get(PENDING);
    final job = build.get(JOB);
    final tools = build.tools;
    if (pending == null) return;
    final robot = pending.robot;
    final context = build.context;
    if (robot == null || job == null || tools == null || context == null)
      throw "CNC job lost its controller";
    final parts = SimulationAssemblyParts(build.simulation, [robot], tools.objectsByScene(), context,
      build.get(processkit.session.MissionSessionProvider.PART_CARRIERS));
    final player = CncProgramPlayer(job,
      robot,
      build.simulation,
      context,
      build.session,
      parts,
      pending.input,
      null,
      pending.interfaceManaged);
    if (pending.interfaceManaged) {
      final resolveSceneId = build.get(RESOLVE_SCENE_ID) ?? (id -> "project:" + id);
      final cutterOccurrence = job.toolPart ?? job.spindle;
      final cutter = robot.part(resolveSceneId(cutterOccurrence));
      for (stock in job.stocks)
        parts.get(resolveSceneId(stock)).excludeContactWith(cutter.robotIndex, cutter.linkIndex);
    }
    build.add(ID, player, SessionOrder.CNC);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}

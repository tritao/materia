package materia.toolpath.motion;

import materia.process.session.AssemblyRobot;
import materia.process.session.ProcessClaims;
import materia.process.session.ProcessSessionOrder;
import materia.process.session.RobotSessionBuild;
import materia.process.session.RobotSessionProvider;
import materia.process.session.SimulationAssemblyParts;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionClaim.SessionClaims;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SessionMembers;
import materia.toolpath.motion.DeclarativeCncPlayer.DeclarativeCncJob;

private final class CncJobSlot {
  public final value:CncJob;

  public function new(value:CncJob) this.value = value;

  public static function wrap(value:CncJob):Any return CncJobSlot(value);
}

private final class DeclarativeCncJobSlot {
  public final value:DeclarativeCncJob;

  public function new(value:DeclarativeCncJob) this.value = value;

  public static function wrap(value:DeclarativeCncJob):Any return DeclarativeCncJobSlot(value);
}

private final class SceneIdResolverSlot {
  public final value:(String) -> String;

  public function new(escaping value:(String) -> String) this.value = value;

  public static function wrap(escaping value:(String) -> String):Any return SceneIdResolverSlot(value);
}

private class PendingCnc {
  public var robot:Null<AssemblyRobot> = null;
  public var input:Null<(String) -> Null<materia.motion.event.EventValue>> = null;

  public function new(public final robotId:String, public final interfaceManaged:Bool) {}
}

private class PendingDeclarativeCnc {
  public var robot:Null<AssemblyRobot> = null;

  public function new(public final robotId:String, public final job:DeclarativeCncJob) {}
}

/** Runs the project's generated or declarative CNC job on the controller that owns it. */
class CncSessionProvider implements RobotSessionProvider {
  public static inline final ID = "cnc";
  public static inline final DECLARATIVE_ID = "cnc-declarative";
  /** CNC job supplied by the host document, when the project has one. */
  public static final JOB = SessionKey<CncJob>("cnc.job", raw -> (raw as? CncJobSlot)?.value, CncJobSlot.wrap);
  /** Declarative `.job.hxon` machining job supplied by an attached overlay document. */
  public static final DECLARATIVE_JOB = SessionKey<DeclarativeCncJob>("cnc.declarativeJob",
    raw -> (raw as? DeclarativeCncJobSlot)?.value, DeclarativeCncJobSlot.wrap);
  /** Maps an assembly occurrence id to its scene object id. */
  public static final RESOLVE_SCENE_ID = SessionKey<(String) -> String>("cnc.resolveSceneId",
    raw -> (raw as? SceneIdResolverSlot)?.value, SceneIdResolverSlot.wrap);
  static final PENDING = SessionKey<PendingCnc>("cnc.pending", raw -> raw as? PendingCnc);
  static final PENDING_DECLARATIVE = SessionKey<PendingDeclarativeCnc>("cnc.pendingDeclarative",
    raw -> raw as? PendingDeclarativeCnc);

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

  /** The project's declarative CNC job player, or null when none is active. */
  public static function declarativePlayer(members:SessionMembers):Null<DeclarativeCncPlayer> {
    for (member in members.membersOf(DECLARATIVE_ID)) {
      return member as? DeclarativeCncPlayer
        ?? throw Exception("Expected DeclarativeCncPlayer session member");
    }
    return null;
  }

  /** Why the project's CNC program stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    final cnc = player(members);
    if (cnc != null) return cnc.failure;
    return declarativePlayer(members)?.failure;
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
    final robots = RobotSessionBuild.of(build);
    final job = build.get(JOB);
    if (job != null && controller.owns(job.controllerId)) {
      final control = controller.control;
      final interfaceManaged = control != null && control.kind == "cnc" && controller.controllerCount > 1;
      build.claim(controller.robotId, ProcessClaims.CNC);
      build.claim(SessionClaims.CELL, ProcessClaims.CNC);
      robots.declareChannels(controller, CncProgramPlayer.processChannels(job, interfaceManaged));
      build.put(PENDING, PendingCnc(controller.robotId, interfaceManaged));
      return;
    }
    final declarative = build.get(DECLARATIVE_JOB);
    if (declarative != null && build.get(PENDING_DECLARATIVE) == null) {
      build.claim(controller.robotId, ProcessClaims.CNC);
      build.claim(SessionClaims.CELL, ProcessClaims.CNC);
      build.put(PENDING_DECLARATIVE, PendingDeclarativeCnc(controller.robotId, declarative));
    }
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    final robots = RobotSessionBuild.of(build);
    final pending = build.get(PENDING);
    if (pending != null && pending.robotId == controller.robotId) {
      final id = controller.id();
      pending.robot = robot;
      pending.input = robots.signals == null || id == null ? null : robots.signals.inputFor(id);
      return;
    }
    final pendingDecl = build.get(PENDING_DECLARATIVE);
    if (pendingDecl != null && pendingDecl.robotId == controller.robotId) {
      pendingDecl.robot = robot;
    }
  }

  public function environmentBuilt(build:SessionBuild):Void {
    final robots = RobotSessionBuild.of(build);
    final pending = build.get(PENDING);
    if (pending != null) {
      final job = build.get(JOB);
      final tools = robots.tools;
      final robot = pending.robot;
      final context = build.context;
      if (robot == null || job == null || tools == null || context == null)
        throw "CNC job lost its controller";
      final parts = SimulationAssemblyParts(robots.simulation, [robot], tools.objectsByScene(), context,
        build.get(materia.process.session.MissionSessionProvider.PART_CARRIERS));
      final player = CncProgramPlayer(job,
        robot,
        robots.simulation,
        context,
        build.session,
        parts,
        {cellInput: pending.input, interfaceManaged: pending.interfaceManaged});
      if (pending.interfaceManaged) {
        final resolveSceneId = build.get(RESOLVE_SCENE_ID) ?? (id -> "project:" + id);
        final cutterOccurrence = job.toolPart ?? job.spindle;
        final cutter = robot.part(resolveSceneId(cutterOccurrence));
        for (stock in job.stocks)
          parts.get(resolveSceneId(stock)).excludeContactWith(cutter.robotIndex, cutter.linkIndex);
      }
      build.add(ID, player, ProcessSessionOrder.CNC);
      return;
    }
    final pendingDecl = build.get(PENDING_DECLARATIVE);
    if (pendingDecl == null) return;
    final robot = pendingDecl.robot;
    if (robot == null) throw "Declarative CNC job lost its controller";
    build.add(DECLARATIVE_ID, DeclarativeCncPlayer(pendingDecl.job, robot, build.session, build.context),
      ProcessSessionOrder.CNC);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}

package materia.machine.process.foam;

import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutJob;
import materia.process.foam.WireCutJob;
import materia.process.session.AssemblyRobot;
import materia.process.session.ProcessClaims;
import materia.process.session.ProcessSessionOrder;
import materia.process.session.RobotSessionBuild;
import materia.process.session.RobotSessionProvider;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionClaim.SessionClaims;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SessionMembers;

private final class WireCutJobSlot {
  public final value:WireCutJob;

  public function new(value:WireCutJob) this.value = value;

  public static function wrap(value:WireCutJob):Any return WireCutJobSlot(value);
}

private final class DeclarativeWireCutJobSlot {
  public final value:DeclarativeWireCutJob;

  public function new(value:DeclarativeWireCutJob) this.value = value;

  public static function wrap(value:DeclarativeWireCutJob):Any return DeclarativeWireCutJobSlot(value);
}

private class PendingWire {
  public var robot:Null<AssemblyRobot> = null;

  public function new(public final robotId:String, public final job:WireCutJob) {}
}

private class PendingDeclarativeWire {
  public var robot:Null<AssemblyRobot> = null;

  public function new(public final robotId:String, public final job:DeclarativeWireCutJob) {}
}

/** Runs the project's generated or declarative hot-wire cutting job on the controller that owns it. */
class WireCutSessionProvider implements RobotSessionProvider {
  public static inline final ID = "wire-cutting";
  public static inline final DECLARATIVE_ID = "wire-cutting-declarative";
  /** Hot-wire cutting job supplied by the host document, when the project has one. */
  public static final JOB = SessionKey<WireCutJob>("wire-cutting.job",
    raw -> (raw as? WireCutJobSlot)?.value, WireCutJobSlot.wrap);
  /** Declarative `wireCutJob` overlay supplied by an attached `.job.hxon` document. */
  public static final DECLARATIVE_JOB = SessionKey<DeclarativeWireCutJob>("wire-cutting.declarativeJob",
    raw -> (raw as? DeclarativeWireCutJobSlot)?.value, DeclarativeWireCutJobSlot.wrap);
  /** Project assembly and runtime scene surface read during wire-cut build and playback. */
  public static final PROJECT = SessionKey<WireCutProjectSource>("wire-cutting.project",
    raw -> raw as? WireCutProjectSource);
  static final PENDING = SessionKey<PendingWire>("wire-cutting.pending", raw -> raw as? PendingWire);
  static final PENDING_DECLARATIVE = SessionKey<PendingDeclarativeWire>("wire-cutting.pendingDeclarative",
    raw -> raw as? PendingDeclarativeWire);

  public function new() {}

  public function id():String return ID;

  /** The project's wire-cutting program player, or null when the project has no wire job. */
  public static function player(members:SessionMembers):Null<WireCutProgramPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? WireCutProgramPlayer
        ?? throw Exception("Expected WireCutProgramPlayer session member");
    }
    return null;
  }

  /** The project's declarative hot-wire cutting player, or null when none is active. */
  public static function declarativePlayer(members:SessionMembers):Null<DeclarativeWireCutPlayer> {
    for (member in members.membersOf(DECLARATIVE_ID)) {
      return member as? DeclarativeWireCutPlayer
        ?? throw Exception("Expected DeclarativeWireCutPlayer session member");
    }
    return null;
  }

  /** Why the project's wire-cutting job stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    final wire = player(members);
    if (wire != null) return wire.failure;
    return declarativePlayer(members)?.failure;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {
    final job = build.get(JOB);
    if (job != null && controller.owns(job.specification.program.controllerId)) {
      build.claim(controller.robotId, ProcessClaims.WIRE_CUTTING);
      build.claim(SessionClaims.CELL, ProcessClaims.WIRE_CUTTING);
      build.put(PENDING, PendingWire(controller.robotId, job));
      return;
    }
    final declarative = build.get(DECLARATIVE_JOB);
    if (declarative != null && build.get(PENDING_DECLARATIVE) == null) {
      build.claim(controller.robotId, ProcessClaims.WIRE_CUTTING);
      build.claim(SessionClaims.CELL, ProcessClaims.WIRE_CUTTING);
      build.put(PENDING_DECLARATIVE, PendingDeclarativeWire(controller.robotId, declarative));
    }
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    final pending = build.get(PENDING);
    if (pending != null && pending.robotId == controller.robotId) {
      pending.robot = robot;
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
      final project = build.get(PROJECT);
      final tools = robots.tools;
      final robot = pending.robot;
      if (robot == null || project == null || tools == null) throw "Wire-cutting job lost its controller";
      final player = WireCutProgramPlayer(pending.job, robot, robots.simulation, project, build.session,
        tools.objectsByScene());
      build.add(ID, player, ProcessSessionOrder.WIRE_CUTTING);
      return;
    }
    final pendingDecl = build.get(PENDING_DECLARATIVE);
    if (pendingDecl == null) return;
    final robot = pendingDecl.robot;
    if (robot == null) throw "Declarative wire-cutting job lost its controller";
    build.add(DECLARATIVE_ID, DeclarativeWireCutPlayer(pendingDecl.job, robot, build.session),
      ProcessSessionOrder.WIRE_CUTTING);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}

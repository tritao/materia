package materia.machine.process.pressbrake;

import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeJob;
import materia.process.pressbrake.PressBrakeChannels;
import materia.process.session.AssemblyRobot;
import materia.process.session.ProcessClaims;
import materia.process.session.ProcessSessionOrder;
import materia.process.session.RobotSessionBuild;
import materia.process.session.RobotSessionProvider;
import materia.project.SceneArtifact.SceneArtifactPressBrake;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionClaim.SessionClaims;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SessionMembers;

private final class DeclarativePressBrakeJobSlot {
  public final value:DeclarativePressBrakeJob;

  public function new(value:DeclarativePressBrakeJob) this.value = value;

  public static function wrap(value:DeclarativePressBrakeJob):Any return DeclarativePressBrakeJobSlot(value);
}

private class PendingDeclarativePress {
  public var robot:Null<AssemblyRobot> = null;

  public function new(public final robotId:String, public final job:DeclarativePressBrakeJob) {}
}

/** Runs the project's authored or declarative press brake program on the controller that owns the press. */
class PressBrakeSessionProvider implements RobotSessionProvider {
  public static inline final ID = "press-brake";
  public static inline final DECLARATIVE_ID = "press-brake-declarative";
  /** Declarative `pressBrakeJob` overlay supplied by an attached `.job.hxon` document. */
  public static final DECLARATIVE_JOB = SessionKey<DeclarativePressBrakeJob>("press-brake.declarativeJob",
    raw -> (raw as? DeclarativePressBrakeJobSlot)?.value, DeclarativePressBrakeJobSlot.wrap);
  static final PENDING_DECLARATIVE = SessionKey<PendingDeclarativePress>("press-brake.pendingDeclarative",
    raw -> raw as? PendingDeclarativePress);

  public function id():String return ID;

  public function new() {}

  /** The live session's press player, or null when the project has no press. */
  public static function player(members:SessionMembers):Null<PressBrakeControllerPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? PressBrakeControllerPlayer
        ?? throw Exception("Expected PressBrakeControllerPlayer session member");
    }
    return null;
  }

  /** The project's declarative press-brake player, or null when none is active. */
  public static function declarativePlayer(members:SessionMembers):Null<DeclarativePressBrakePlayer> {
    for (member in members.membersOf(DECLARATIVE_ID)) {
      return member as? DeclarativePressBrakePlayer
        ?? throw Exception("Expected DeclarativePressBrakePlayer session member");
    }
    return null;
  }

  /** Why the project's press-brake job stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    final press = player(members);
    if (press != null) return press.failure;
    return declarativePlayer(members)?.failure;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {
    final robots = RobotSessionBuild.of(build);
    final press = config(build);
    if (press != null && controller.owns(press.controllerId)) {
      build.claim(controller.robotId, ProcessClaims.PRESS);
      build.claim(SessionClaims.CELL, ProcessClaims.PRESS);
      robots.declareChannels(controller, PressBrakeChannels.declarations(press.extraction != null));
      return;
    }
    final declarative = build.get(DECLARATIVE_JOB);
    if (declarative != null && build.get(PENDING_DECLARATIVE) == null) {
      build.claim(controller.robotId, ProcessClaims.PRESS);
      build.claim(SessionClaims.CELL, ProcessClaims.PRESS);
      build.put(PENDING_DECLARATIVE, PendingDeclarativePress(controller.robotId, declarative));
    }
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    final robots = RobotSessionBuild.of(build);
    final pendingDecl = build.get(PENDING_DECLARATIVE);
    if (pendingDecl != null && pendingDecl.robotId == controller.robotId) {
      pendingDecl.robot = robot;
      return;
    }
    if (!build.claimed(controller.robotId, ProcessClaims.PRESS)) return;
    final press = config(build);
    if (press == null) throw "Press controller lost its press";
    final signals = robots.signals;
    final controllerId = controller.id();
    if (signals == null || controllerId == null) throw "Press controller needs wired cell request inputs";
    build.add(ID,
      PressBrakeControllerPlayer(press, robot, build.session, signals.inputFor(controllerId)),
      ProcessSessionOrder.PRESS);
  }

  public function environmentBuilt(build:SessionBuild):Void {
    final press = config(build);
    if (press != null && !build.claimed(SessionClaims.CELL, ProcessClaims.PRESS)) {
      throw "Press program has no controller owning its axes";
    }
    final pendingDecl = build.get(PENDING_DECLARATIVE);
    if (pendingDecl == null) return;
    final robot = pendingDecl.robot;
    if (robot == null) throw "Declarative press-brake job lost its controller";
    build.add(DECLARATIVE_ID, DeclarativePressBrakePlayer(pendingDecl.job, robot, build.session),
      ProcessSessionOrder.PRESS);
  }

  public function sessionBuilt(build:SessionBuild):Void {}

  static function config(build:SessionBuild):Null<SceneArtifactPressBrake> {
    final context = build.context;
    final machine = context?.machineMotion();
    return machine?.pressBrake;
  }
}

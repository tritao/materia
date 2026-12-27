package machinekit.process.foam;

import processkit.foam.WireCutJob;
import processkit.session.AssemblyRobot;
import processkit.session.SessionBuild;
import processkit.session.SessionClaim.SessionClaimKind;
import processkit.session.SessionClaim.SessionClaims;
import processkit.session.SessionController;
import processkit.session.SessionKey;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;

private final class WireCutJobSlot {
  public final value:WireCutJob;

  public function new(value:WireCutJob) this.value = value;

  public static function wrap(value:WireCutJob):Any return WireCutJobSlot(value);
}

private class PendingWire {
  public var robot:Null<AssemblyRobot> = null;

  public function new(public final robotId:String, public final job:WireCutJob) {}
}

/** Runs the project's hot-wire cutting job on the controller that owns it, once its stock bodies exist. */
class WireCutSessionProvider implements SessionProvider {
  public static inline final ID = "wire-cutting";
  /** Hot-wire cutting job supplied by the host document, when the project has one. */
  public static final JOB = SessionKey<WireCutJob>("wire-cutting.job",
    raw -> (raw as? WireCutJobSlot)?.value, WireCutJobSlot.wrap);
  /** Project assembly and runtime scene surface read during wire-cut build and playback. */
  public static final PROJECT = SessionKey<WireCutProjectSource>("wire-cutting.project",
    raw -> raw as? WireCutProjectSource);
  static final PENDING = SessionKey<PendingWire>("wire-cutting.pending", raw -> raw as? PendingWire);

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

  /** Why the project's wire-cutting job stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    final wire = player(members);
    return wire?.failure;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {
    final job = build.get(JOB);
    if (job == null || !controller.owns(job.specification.program.controllerId)) return;
    build.claim(controller.robotId, SessionClaimKind.WireCutting);
    build.claim(SessionClaims.CELL, SessionClaimKind.WireCutting);
    build.put(PENDING, PendingWire(controller.robotId, job));
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    final pending = build.get(PENDING);
    if (pending == null || pending.robotId != controller.robotId) return;
    pending.robot = robot;
  }

  public function environmentBuilt(build:SessionBuild):Void {
    final pending = build.get(PENDING);
    if (pending == null) return;
    final project = build.get(PROJECT);
    final tools = build.tools;
    final robot = pending.robot;
    if (robot == null || project == null || tools == null) throw "Wire-cutting job lost its controller";
    final player = WireCutProgramPlayer(pending.job, robot, build.simulation, project, build.session,
      tools.objectsByScene());
    build.add(ID, player, SessionOrder.WIRE_CUTTING);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}

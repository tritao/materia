package app.simulation;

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

private class PendingWire {
  public final robotId:String;
  public final job:WireCutJob;
  public var robot:Null<AssemblyRobot> = null;

  public function new(robotId:String, job:WireCutJob) {
    this.robotId = robotId;
    this.job = job;
  }
}

/** Runs the project's hot-wire cutting job on the controller that owns it, once its stock bodies exist. */
class WireCutSessionProvider implements SessionProvider {
  public static inline final ID = "wire-cutting";
  static final PENDING = new SessionKey<PendingWire>("wire-cutting.pending", raw -> raw as? PendingWire);

  public function new() {}

  public function id():String return ID;

  /** The project's wire-cutting program player, or null when the project has no wire job. */
  public static function player(members:SessionMembers):Null<WireCutProgramPlayer> {
    for (member in members.membersOf(ID)) {
      return member as? WireCutProgramPlayer
        ?? throw new Exception("Expected WireCutProgramPlayer session member");
    }
    return null;
  }

  /** Why the project's wire-cutting job stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    var wire = player(members);
    return wire?.failure;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {
    var document = build.get(AppSessionProviders.DOCUMENT);
    var job = document?.wireJob;
    if (job == null || !controller.owns(job.specification.program.controllerId)) return;
    build.claim(controller.robotId, SessionClaimKind.WireCutting);
    build.claim(SessionClaims.CELL, SessionClaimKind.WireCutting);
    build.put(PENDING, new PendingWire(controller.robotId, job));
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    var pending = build.get(PENDING);
    if (pending == null || pending.robotId != controller.robotId) return;
    pending.robot = robot;
  }

  public function environmentBuilt(build:SessionBuild):Void {
    var pending = build.get(PENDING);
    if (pending == null) return;
    var document = build.get(AppSessionProviders.DOCUMENT), tools = build.tools;
    var robot = pending.robot;
    if (robot == null || document == null || tools == null) throw "Wire-cutting job lost its controller";
    var player = new WireCutProgramPlayer(pending.job, robot, build.simulation, document, build.session,
      tools.objectsByScene());
    build.add(ID, player, SessionOrder.WIRE_CUTTING);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}

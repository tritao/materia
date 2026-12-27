package machinekit.process.pressbrake;

import materia.project.SceneArtifact.SceneArtifactPressBrake;
import processkit.pressbrake.PressBrakeChannels;
import processkit.session.AssemblyRobot;
import processkit.session.SessionBuild;
import processkit.session.SessionClaim.SessionClaimKind;
import processkit.session.SessionClaim.SessionClaims;
import processkit.session.SessionController;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;

/** Runs the project's press brake program on the controller that owns the press. */
class PressBrakeSessionProvider implements SessionProvider {
  public static inline final ID = "press-brake";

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

  public function channels(build:SessionBuild, controller:SessionController):Void {
    final press = config(build);
    if (press == null || !controller.owns(press.controllerId)) return;
    build.claim(controller.robotId, SessionClaimKind.Press);
    build.claim(SessionClaims.CELL, SessionClaimKind.Press);
    build.declareChannels(controller, PressBrakeChannels.declarations(press.extraction != null));
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    if (!build.claimed(controller.robotId, SessionClaimKind.Press)) return;
    final press = config(build);
    if (press == null) throw "Press controller lost its press";
    final signals = build.signals;
    final controllerId = controller.id();
    if (signals == null || controllerId == null) throw "Press controller needs wired cell request inputs";
    build.add(ID,
      PressBrakeControllerPlayer(press, robot, build.session, signals.inputFor(controllerId)),
      SessionOrder.PRESS);
  }

  public function environmentBuilt(build:SessionBuild):Void {
    final press = config(build);
    if (press != null && !build.claimed(SessionClaims.CELL, SessionClaimKind.Press))
      throw "Press program has no controller owning its axes";
  }

  public function sessionBuilt(build:SessionBuild):Void {}

  static function config(build:SessionBuild):Null<SceneArtifactPressBrake> {
    final context = build.context;
    final machine = context?.machineMotion();
    return machine?.pressBrake;
  }
}

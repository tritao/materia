package processkit.session;

import processkit.session.SessionClaim.SessionClaimKind;

/** Plays the document's robot motion tracks on the robots they name, each of which it claims. */
class RobotMotionSessionProvider implements SessionProvider {
  public static inline final ID = "robot-motions";

  public function new() {}

  public function id():String return ID;

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {
    var context = build.context;
    var tracks = RobotMotionPlayer.resolve(context == null ? [] : context.robotMotions(), build.robotIds,
      build.robotModels);
    for (track in tracks) build.claim(track.robotId, SessionClaimKind.MotionTrack);
    if (tracks.length > 0) build.add(ID, new RobotMotionPlayer(build.world, build.session, tracks),
      SessionOrder.MOTIONS);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}

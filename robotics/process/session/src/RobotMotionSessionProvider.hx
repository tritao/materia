package materia.process.session;

import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionProvider;

/** Plays the document's robot motion tracks on the robots they name, each of which it claims. */
class RobotMotionSessionProvider implements SessionProvider {
  public static inline final ID = "robot-motions";

  public function new() {}

  public function id():String return ID;

  public function environmentBuilt(build:SessionBuild):Void {
    final robots = RobotSessionBuild.of(build);
    final context = build.context;
    final tracks = RobotMotionPlayer.resolve(context?.robotMotions() ?? [], robots.robotIds,
      robots.robotModels);
    for (track in tracks) build.claim(track.robotId, ProcessClaims.MOTION_TRACK);
    if (tracks.length > 0) {
      build.add(ID, RobotMotionPlayer(robots.world, build.session, tracks),
        ProcessSessionOrder.MOTIONS);
    }
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}

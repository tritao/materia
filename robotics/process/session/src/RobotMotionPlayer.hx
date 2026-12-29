package materia.process.session;

import materia.process.session.SessionCapabilities.SessionOwnerThread;
import materia.process.session.SessionCapabilities.SessionWorldBinding;
import materia.project.RobotMotionTrack;
import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.robot.model.RobotModel;
import materia.robot.world.RobotWorld;
import nativekit.sim.SimSession;

/**
 * Plays the document's robot motion tracks: before each tick, every tracked
 * joint is commanded to its track's position at the session's time. Tracks are
 * sampled from the session clock, so a reset session restarts them by itself.
 */
class RobotMotionPlayer implements SessionMember implements SessionWorldBinding implements SessionOwnerThread {

  public function new(final world:RobotWorld, final session:SimSession, final tracks:Array<RobotMotionTrack>) {}

  /** Rebind prepared tracks when their simulation is installed in the editor's world. */
  public function inWorld(world:RobotWorld):SessionMember return RobotMotionPlayer(world, session, tracks);

  /** Tracks command the robots through the owner's world. */
  public function needsOwnerThread():Bool return true;

  /**
   * Checks each track against the robots it names and returns the tracks with
   * their joint indexes resolved. Throws for a robot or joint that does not
   * exist, or a key outside the joint's limits.
   */
  public static function resolve(tracks:Array<RobotMotionTrack>,
      robotIds:Array<String>, models:Array<RobotModel>):Array<RobotMotionTrack> {
    final resolved:Array<RobotMotionTrack> = [];
    for (track in tracks) {
      final index = robotIds.indexOf(track.robotId);
      if (index < 0) throw 'Robot motion names unknown robot "${track.robotId}"';
      final joints = models[index].joints;
      var jointIndex = track.joint;
      if (track.jointId != null) {
        jointIndex = -1;
        for (i in 0...joints.length) {
          if (joints[i].id == track.jointId) {
            jointIndex = i;
            break;
          }
        }
        if (jointIndex < 0) throw 'Robot motion names unknown joint "${track.jointId}" of "${track.robotId}"';
      }
      if (jointIndex >= joints.length) throw 'Robot motion joint $jointIndex is missing from "${track.robotId}"';
      final limits = joints[jointIndex].limits;
      if (limits.lower < limits.upper) {
        for (key in track.keys) {
          if (key.position < limits.lower
            || key.position > limits.upper) {
            throw 'Robot motion exceeds joint $jointIndex limits';
          }
        }
      }
      resolved.push(jointIndex == track.joint ? track : RobotMotionTrack(track.robotId,
        jointIndex,
        track.loop,
        track.keys,
        track.jointId));
    }
    return resolved;
  }

  public function feed():Void {
    final commands = Map<String, Array<JointTarget>>();
    for (track in tracks) {
      var targets = commands.get(track.robotId);
      if (targets == null) {
        targets = [];
        commands.set(track.robotId, targets);
      }
      targets.push(JointTarget.position(track.joint, track.sample(session.simulationTime())));
    }
    for (id => value in commands) {
      final robot = world.robot(id);
      robot?.submit(RobotCommand.JointTargets(value, null));
    }
  }

  public function beforeReset():Void {}

  public function reset():Void {}

  public function present():Void {}
  /** Nothing to retire: the session's own release takes what this member holds. */
  public function dispose(?releases:Array<() -> Void>):Void {}
}

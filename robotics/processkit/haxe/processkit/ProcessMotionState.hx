package processkit;

import motionkit.robot.MotionSession;
import motionkit.robot.SessionState;

/** Recovery readiness belongs to the active motion owner, not the process device. */
class ProcessMotionState {
  final ready:Void->Bool;

  public function new(ready:Void->Bool) {
    if (ready == null) throw "Process motion state needs a recovery readiness provider";
    this.ready = ready;
  }

  public function readyForRecovery():Bool return ready();

  public static function planned(session:MotionSession):ProcessMotionState {
    if (session == null) throw "Planned process motion needs its session";
    return new ProcessMotionState(() -> (switch (session.state) {
      case SessionState.Held: true;
      default: false;
    }) || (switch (session.state) {
      case SessionState.Idle: true;
      default: false;
    }));
  }
}

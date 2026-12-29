package materia.process;

import materia.motion.robot.MotionSession;
import materia.motion.robot.SessionState;

/** Recovery readiness belongs to the active motion owner, not the process device. */
class ProcessMotionState {

  public function new(final ready:() -> Bool) {
    if (ready == null) throw "Process motion state needs a recovery readiness provider";
  }

  public function readyForRecovery():Bool return ready();

  public static function planned(session:MotionSession):ProcessMotionState {
    if (session == null) throw "Planned process motion needs its session";
    return ProcessMotionState(() -> (switch (session.state) {
      case SessionState.Held: true;
      default: false;
    }) || (switch (session.state) {
      case SessionState.Idle: true;
      default: false;
    }));
  }
}

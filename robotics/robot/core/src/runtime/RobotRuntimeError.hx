package materia.robot.runtime;

/** Preserves native status codes so callers can distinguish recoverable races. */
class RobotRuntimeError extends Exception {

  public function new(public final status:Int, public final operation:String) {
    super('$operation failed with RobotKit status $status');
  }
}

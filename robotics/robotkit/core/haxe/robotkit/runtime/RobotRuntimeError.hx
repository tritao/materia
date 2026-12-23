package robotkit.runtime;

/** Preserves native status codes so callers can distinguish recoverable races. */
class RobotRuntimeError extends Exception {
  public final status:Int;
  public final operation:String;

  public function new(status:Int, operation:String) {
    this.status = status;
    this.operation = operation;
    super('$operation failed with RobotKit status $status');
  }
}

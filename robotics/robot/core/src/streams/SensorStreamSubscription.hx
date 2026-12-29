package materia.robot.streams;
/** Idempotent owner-thread cancellation of a stream subscription. */
class SensorStreamSubscription {
  var cancelListener:Null<() -> Void>;
  public function new(cancel:() -> Void) cancelListener = cancel;
  public function cancel():Void {
    final action = cancelListener;
    cancelListener = null;
    if (action != null) action();
  }
}

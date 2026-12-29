package materia.robot.execution;

import std.Int64;
/** Output change scheduled in plan-relative trajectory time. */
class ProcessTimedEvent {
  public final holdPolicy:ProcessHoldPolicy;

  public function new(public final timeNs:Int64, public final channel:String, public final value:ProcessEventValue,
      ?holdPolicy:ProcessHoldPolicy) {
    if (timeNs == null || Int64.compare(timeNs, Int64.ofInt(0)) < 0) throw "Process event needs a non-negative time";
    ProcessEventCodec.validateId(channel);
    ProcessEventCodec.validateValue(value);
    this.holdPolicy = holdPolicy ?? ProcessHoldPolicy.Keep;
  }
}

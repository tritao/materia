package materia.motion.event;

import std.Int64;
/** Immutable process event lowered onto the trajectory clock. */
class TimedEvent {
  public final holdPolicy:HoldPolicy;

  public function new(public final timeNs:Int64, public final channel:String, public final value:EventValue,
      ?holdPolicy:HoldPolicy) {
    if (Int64.compare(timeNs, Int64.ofInt(0)) < 0) throw "Timed-event path time must be non-negative";
    if (channel == null || channel.trim() == "") throw "Timed event needs a non-empty channel ID";
    EventValueTools.validate(value, "Timed-event value");
    this.holdPolicy = holdPolicy ?? HoldPolicy.Keep;
  }
}

package materia.motion.event;

/** Immutable process event attached to authored path progress. */
class PathEvent {
  public final holdPolicy:HoldPolicy;

  public function new(public final distance:Float,
      public final channel:String,
      public final value:EventValue,
      public final leadSeconds:Float = 0.0,
      ?holdPolicy:HoldPolicy) {
    if (!Math.isFinite(distance) || distance < 0.0) throw "Path-event distance must be finite and non-negative";
    if (channel == null || channel.trim() == "") throw "Path event needs a non-empty channel ID";
    if (!Math.isFinite(leadSeconds) || leadSeconds < 0.0) throw "Path-event lead time must be finite and non-negative";
    EventValueTools.validate(value, "Path-event value");
    this.holdPolicy = holdPolicy ?? HoldPolicy.Keep;
  }
}

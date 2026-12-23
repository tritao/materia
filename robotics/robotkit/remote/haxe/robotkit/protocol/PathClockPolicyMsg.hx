package robotkit.protocol;

import robotkit.execution.PathClockPolicy;
import std.Int64;

/** Required publication-clock metadata; reconstructed through domain validation. */
@:wire class PathClockPolicyMsg {
  @:id(1) public var widthPeriods:Int;
  @:id(2) public var primaryDurationNs:Int64;
  @:id(3) public var derivativeMargin:Float;
  @:id(4) public var restartFromHeld:Bool;

  public function new() {
    widthPeriods = 0;
    primaryDurationNs = Int64.ofInt(0);
    derivativeMargin = 0.0;
    restartFromHeld = false;
  }

  public static function fromWorld(value:PathClockPolicy):PathClockPolicyMsg {
    var msg = new PathClockPolicyMsg();
    msg.widthPeriods = value.widthPeriods;
    msg.primaryDurationNs = value.primaryDurationNs;
    msg.derivativeMargin = value.derivativeMargin;
    msg.restartFromHeld = value.restartFromHeld;
    return msg;
  }

  public function toWorld():PathClockPolicy return new PathClockPolicy(widthPeriods,
    primaryDurationNs,
    derivativeMargin,
    restartFromHeld);
}

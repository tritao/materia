package motionkit.robot;

import robotkit.manipulation.Manipulator;
import robotkit.model.JointType;

/** Revolute joint limit margin and full-turn winding helpers shared across reach studies. */
class JointMargins {
  /** Minimum normalized distance of `q` from each joint's lower/upper limit over the first `count` joints. */
  public static function normalized(arm:Manipulator, q:Array<Float>, ?count:Int):Float {
    var limitCount = count == null ? q.length : count;
    var margin = 1.0;
    for (index in 0...limitCount) {
      var limit = arm.group.limitsOf(index);
      var span = limit.upper - limit.lower;
      if (span <= 0) return 0.0;
      margin = Math.min(margin, Math.min(q[index] - limit.lower, limit.upper - q[index]) / span);
    }
    return margin;
  }

  /** Returns `q.copy()` followed by each legal single-joint ±2π winding inside `minMargin`. */
  public static function equivalentTurns(arm:Manipulator, q:Array<Float>, minMargin:Float):Array<Array<Float>> {
    var result = [q.copy()];
    var joints = arm.jointIndices();
    var period = 2 * Math.PI;
    for (index in 0...q.length) {
      if (arm.robot.joints[joints[index]].type != JointType.Revolute) continue;
      var limit = arm.group.limitsOf(index);
      var margin = minMargin * (limit.upper - limit.lower);
      for (turn in [-1, 1]) {
        var candidate = q.copy();
        candidate[index] += turn * period;
        if (candidate[index] >= limit.lower + margin && candidate[index] <= limit.upper - margin)
          result.push(candidate);
      }
    }
    return result;
  }

  /** Shifts each revolute joint in `q` by an integer multiple of 2π to sit nearest `reference` within `minMargin`. */
  public static function preferNearbyTurns(arm:Manipulator,
      q:Array<Float>,
      reference:Array<Float>,
      minMargin:Float):Void {
    var joints = arm.jointIndices();
    var period = 2 * Math.PI;
    for (index in 0...q.length) {
      if (arm.robot.joints[joints[index]].type != JointType.Revolute) continue;
      var limit = arm.group.limitsOf(index);
      var span = limit.upper - limit.lower;
      var lower = limit.lower + minMargin * span;
      var upper = limit.upper - minMargin * span;
      var first = Math.ceil((lower - q[index]) / period);
      var last = Math.floor((upper - q[index]) / period);
      var selected = q[index];
      var distance = Math.abs(selected - reference[index]);
      for (turn in first...last + 1) {
        var candidate = q[index] + turn * period;
        if (Math.abs(candidate - reference[index]) < distance || selected < lower || selected > upper) {
          selected = candidate;
          distance = Math.abs(candidate - reference[index]);
        }
      }
      q[index] = selected;
    }
  }
}

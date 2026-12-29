package materia.motion.robot;

import materia.robot.manipulation.Manipulator;
import materia.robot.model.JointType;

/** Revolute joint limit margin and full-turn winding helpers shared across reach studies. */
class JointMargins {
  /** Minimum normalized distance of `q` from each joint's lower/upper limit over the first `count` joints. */
  public static function normalized(arm:Manipulator, q:Array<Float>, ?count:Int):Float {
    final limitCount = count ?? q.length;
    var margin = 1.0;
    for (index in 0...limitCount) {
      final limit = arm.group.limitsOf(index);
      final span = limit.upper - limit.lower;
      if (span <= 0) return 0.0;
      margin = Math.min(margin, Math.min(q[index] - limit.lower, limit.upper - q[index]) / span);
    }
    return margin;
  }

  /** Returns `q.copy()` followed by each legal single-joint ±2π winding inside `minMargin`. */
  public static function equivalentTurns(arm:Manipulator, q:Array<Float>, minMargin:Float):Array<Array<Float>> {
    final result = [q.copy()];
    final joints = arm.jointIndices();
    final period = 2 * Math.PI;
    for (index in 0...q.length) {
      if (arm.robot.joints[joints[index]].type != JointType.Revolute) continue;
      final limit = arm.group.limitsOf(index);
      final margin = minMargin * (limit.upper - limit.lower);
      for (turn in [-1, 1]) {
        final candidate = q.copy();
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
    final joints = arm.jointIndices();
    final period = 2 * Math.PI;
    for (index in 0...q.length) {
      if (arm.robot.joints[joints[index]].type != JointType.Revolute) continue;
      final limit = arm.group.limitsOf(index);
      final span = limit.upper - limit.lower;
      final lower = limit.lower + minMargin * span;
      final upper = limit.upper - minMargin * span;
      final first = Math.ceil((lower - q[index]) / period);
      final last = Math.floor((upper - q[index]) / period);
      var selected = q[index];
      var distance = Math.abs(selected - reference[index]);
      for (turn in first...last + 1) {
        final candidate = q[index] + turn * period;
        if (Math.abs(candidate - reference[index]) < distance || selected < lower || selected > upper) {
          selected = candidate;
          distance = Math.abs(candidate - reference[index]);
        }
      }
      q[index] = selected;
    }
  }
}

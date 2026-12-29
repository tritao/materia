package materia.robot.manipulation;

import materia.robot.model.JointId;
import materia.robot.model.JointLimits;

/**
 * An ordered, named selection of joints with their limits (e.g. an arm's
 * joints; see `Manipulator.group`). A joint whose limits have `lower >= upper` (the
 * `JointLimits` default, and the convention for unbounded/continuous
 * joints) is treated as unlimited and is never clamped.
 */
class JointGroup {
  public final jointIds:Array<JointId>;
  final limits:Array<JointLimits>;

  public function new(jointIds:Array<JointId>, limits:Array<JointLimits>) {
    if (jointIds == null || limits == null || jointIds.length == 0
      || jointIds.length != limits.length) {
      throw "Joint group requires matching, non-empty joint ID and limit lists";
    }
    final seen = Map<String, Bool>();
    for (id in jointIds) {
      if (id == null || id == "") throw "Joint group entries require a non-empty joint ID";
      if (seen.exists(id)) throw 'Joint group contains joint "$id" more than once';
      seen.set(id, true);
    }
    this.jointIds = jointIds.copy();
    this.limits = limits.copy();
  }

  public function count():Int return jointIds.length;

  public function limitsOf(index:Int):JointLimits {
    if (index < 0 || index >= limits.length) throw 'Joint group has no joint at index $index';
    return limits[index];
  }

  /** Clamps each value to its joint's limits; leaves unlimited joints (lower >= upper) untouched. */
  public function clamp(q:Array<Float>):Array<Float> {
    if (q == null || q.length
      != limits.length) {
      throw 'Joint group requires ${limits.length} values, got ${q?.length ?? 0}';
    }
    final result:Array<Float> = [];
    for (index in 0...q.length) {
      final limit = limits[index];
      var value = q[index];
      if (limit.lower < limit.upper) {
        if (value < limit.lower) value = limit.lower;
        if (value > limit.upper) value = limit.upper;
      }
      result.push(value);
    }
    return result;
  }
}

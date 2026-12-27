package motionkit.robot;

import motionkit.event.TimedEvent;
import motionkit.trajectory.ExecutionPlan;
import std.Int64;
import std.collections.ReadonlyArray;

/** Immutable after certification. Stores direction changes, rather than one
 * checker per sampling point, and no native plan/trajectory ownership.
 */
@:allow(motionkit.robot.PlanCheck) class PlanCheckHistory {
  final publicationIdentity:{};
  final planId:Int64;
  final modelRevision:Int64;
  final calibrationRevision:Int64;
  final trajectoryRevision:Int64;
  final duration:Float;
  final endNs:Int64;
  final events:ReadonlyArray<TimedEvent>;
  final changes:Array<Array<{time:Float, direction:Float}>>;

  function new(final initial:PlanCheck, plan:ExecutionPlan) {
    publicationIdentity = plan.publicationIdentity;
    planId = plan.planId;
    modelRevision = plan.modelRevision;
    calibrationRevision = plan.calibrationRevision;
    trajectoryRevision = plan.trajectoryRevision;
    duration = plan.durationSeconds;
    events = plan.events;
    final starts = plan.segmentStarts();
    final durations = plan.segmentDurations();
    if (starts.length() == 0) throw "PlanCheck history requires a nonempty certified plan";
    final last = starts.length() - 1;
    endNs = starts.get(last) + durations.get(last);
    changes = [for (_ in initial.lastDirection) []];
  }

  function record(time:Float, axis:Int, direction:Float):Void {
    changes[axis].push({time: time, direction: direction});
  }

  /** Caller owns a fresh mutable candidate; source history remains unchanged. */
  public function at(plan:ExecutionPlan, clock:Int64):PlanCheck {
    if (publicationIdentity != plan.publicationIdentity || Int64.compare(planId, plan.planId) != 0
      || Int64.compare(modelRevision,
      plan.modelRevision) != 0 || Int64.compare(calibrationRevision,
      plan.calibrationRevision) != 0 || Int64.compare(trajectoryRevision,
      plan.trajectoryRevision) != 0 || plan.durationSeconds != duration || Int64.compare(clock,
      Int64.ofInt(0)) < 0 || Int64.compare(clock,
      endNs) > 0) {
      throw "PlanCheck history does not cover the certified source clock";
    }
    final result = initial.checkpoint();
    final time = Int64.toFloat(clock) * 1e-9;
    for (event in events) {
      if (Int64.compare(event.timeNs, clock) > 0) break;
      result.gears.observe(event.channel, event.value);
    }
    for (axis in 0...changes.length) {
      final entries = changes[axis];
      var lo = 0;
      var hi = entries.length;
      while (lo < hi) {
        final mid = lo + ((hi - lo) / 2).toInt();
        if (entries[mid].time <= time) lo = mid + 1;
        else hi = mid;
      }
      if (lo > 0) result.lastDirection[axis] = entries[lo - 1].direction;
    }
    result.observePlanAnchor(plan, clock);
    return result;
  }
}

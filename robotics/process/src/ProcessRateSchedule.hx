package materia.process;

import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.PathEvent;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.CompiledProgram;

/** Channel, dose quantity per metre, terminal rate, and optional overlap policy for `ProcessRateSchedule`. */
typedef ProcessRateSpec = {
  channel:String,
  quantity:Float,
  endRate:Float,
  ?coveredPrefix:Float,
  ?maintenanceRate:Float
}

/** Constant quantity per authored metre, scheduled against the validated motion's clock. */
class ProcessRateSchedule {
  /** Schedule one final compiler section without compiling its motion again. */
  public static function timedSection(rate:ProcessRateSpec,
      distances:Array<Float>,
      times:Array<Float>,
      authored:Array<PathEvent>,
      last:Bool):Array<PathEvent> {
    final channel = rate.channel;
    final quantity = rate.quantity;
    final endRate = rate.endRate;
    final coveredPrefix = rate.coveredPrefix ?? 0.0;
    final maintenanceRate = rate.maintenanceRate ?? 0.0;
    var scheduled = section(channel, quantity, distances, times);
    final start = distances[0];
    final end = distances[distances.length - 1];
    if (!Math.isFinite(coveredPrefix)
      || coveredPrefix < 0) {
      throw "Covered process prefix must be finite and nonnegative";
    }
    if (last && coveredPrefix > end) throw "Covered process prefix lies beyond the path";
    if (coveredPrefix > start) {
      scheduled = overlap(scheduled, coveredPrefix, maintenanceRate);
      scheduled = [for (event in scheduled) if (event.distance < end) event];
    }
    for (event in authored) {
      if (event.channel != channel) scheduled.push(event);
      else if (event.distance != 0.0 && !(last && Math.abs(event.distance - end)
        <= 1e-12)) {
        throw "A continuous process rate schedule cannot replace internal process transitions";
      }
    }
    if (last) scheduled.push(PathEvent(end, channel, EventValue.Analog(endRate)));
    scheduled.sort((a, b) -> std.Comparison.compare(a.distance, b.distance));
    return scheduled;
  }
  /**
   * Each held rate deposits exactly the requested quantity over its timed interval.
   * Distances belong to the whole FollowPath operation; times belong to one native section.
   * Coalescing intervals bounds the event count while preserving their total quantity.
   */
  public static function section(channel:String,
      quantity:Float,
      distances:Array<Float>,
      times:Array<Float>,
      budget:Int = 240):Array<PathEvent> {
    if (!(quantity > 0.0) || !Math.isFinite(quantity)
      || budget < 1 || distances == null || times == null || distances.length != times.length
      || distances.length < 2) {
      throw "A process rate schedule needs quantity and a timed path section";
    }
    for (i in 0...distances.length) {
      if (!Math.isFinite(distances[i]) || !Math.isFinite(times[i]) || distances[i] < 0.0
        || times[i] < 0.0) {
        throw "A process rate schedule needs finite nonnegative distances and times";
      }
      if (i > 0 && (distances[i] <= distances[i - 1]
        || times[i] <= times[i - 1])) {
        throw "A process rate schedule needs increasing distances and times";
      }
    }
    final events:Array<PathEvent> = [];
    final stride = Math.ceil((distances.length - 1) / budget);
    var first = 0;
    while (first < distances.length - 1) {
      final last = Math.min(first + stride, distances.length - 1).toInt();
      final rate = quantity * (distances[last] - distances[first]) / (times[last] - times[first]);
      events.push(PathEvent(distances[first], channel, EventValue.Analog(rate), 0.0, HoldPolicy.RestoreOnResume));
      first = last;
    }
    return events;
  }

  /** Schedule a continuously active process; other channels and the engagement stay intact. */
  public static function apply(program:MotionProgram,
      compiled:CompiledProgram,
      op:Int,
      rate:ProcessRateSpec):MotionProgram {
    final channel = rate.channel;
    final quantity = rate.quantity;
    final endRate = rate.endRate;
    final coveredPrefix = rate.coveredPrefix ?? 0.0;
    final maintenanceRate = rate.maintenanceRate ?? 0.0;
    var scheduled:Array<PathEvent> = [];
    for (block in compiled.blocks) {
      for (i in 0...block.plans.length) {
        if (block.opIndices[i]
          == op) {
          scheduled = scheduled.concat(section(channel,
            quantity,
            block.pathDistances[i],
            block.pathTimes[i]));
        }
      }
    }
    if (scheduled.length == 0) throw "The process path has no validated timing";
    final ops = program.ops.copy();
    switch ops[op] {
      case FollowPath(path, frame, feed, events):
        if (coveredPrefix > path.length()) throw "Covered process prefix lies beyond the path";
        if (coveredPrefix > 0.0) scheduled = overlap(scheduled, coveredPrefix, maintenanceRate);
        for (event in events) {
          if (event.channel != channel) scheduled.push(event);
          else if (event.distance > 0.0 && event.distance
            < path.length()) {
            throw "A continuous process rate schedule cannot replace internal process transitions";
          }
        }
        scheduled.push(PathEvent(path.length(), channel, EventValue.Analog(endRate)));
        scheduled.sort((a, b) -> std.Comparison.compare(a.distance, b.distance));
        ops[op] = MotionOp.FollowPath(path, frame, feed, scheduled);
      case _:
        throw "A process rate schedule requires a FollowPath operation";
    }
    return MotionProgram(ops, program.configuration);
  }

  /** Keep a process engaged over already deposited material, restoring the normal dose exactly at its end. */
  public static function overlap(events:Array<PathEvent>, until:Float, maintenanceRate:Float):Array<PathEvent> {
    if (events == null || events.length == 0
      || !Math.isFinite(until) || until <= 0.0 || !Math.isFinite(maintenanceRate) || maintenanceRate
      <= 0.0) {
      throw "Process overlap needs scheduled events, a positive prefix and a maintenance rate";
    }
    final result:Array<PathEvent> = [];
    var normal = events[0];
    var restored = false;
    for (event in events) {
      if (event.distance < until) {
        normal = event;
        result.push(PathEvent(event.distance,
          event.channel,
          EventValue.Analog(maintenanceRate),
          event.leadSeconds,
          event.holdPolicy));
      } else {
        if (!restored && event.distance > until) {
          result.push(PathEvent(until,
            normal.channel,
            normal.value,
            0.0,
            normal.holdPolicy));
        }
        restored = true;
        result.push(event);
      }
    }
    if (!restored) result.push(PathEvent(until, normal.channel, normal.value, 0.0, normal.holdPolicy));
    return result;
  }
}

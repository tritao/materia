package motionkit.robot;

import TrajectoryCore;
import motionkit.event.TimedEvent;
import motionkit.path.PathTimeLaw;
import motionkit.robot.ProgramCompiler.PendingMotion;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import std.Int64;

/** Normal-planner rest start of already materialized geometry. The source is
 * copied, never regenerated or shaped again. The caller retains the original
 * program windows until restartHeld admits this separately certified revision.
 */
class PublishedPathRestart {
  public static function prepare(sources:Array<ExecutionPlan>,
      sourceNs:Int64,
      settings:PublishedPathClockSettings,
      tolerance:Float,
      maxSamples:Int = 8192):Null<PendingMotion> {
    if (sources == null || sources.length == 0 || settings == null || !Math.isFinite(tolerance) || tolerance <= 0
      || maxSamples < 2) throw "Held restart needs retained publications, deployment timing and bounded lowering";
    var source = sources[0];
    if (source == null || Int64.compare(sourceNs, Int64.ofInt(0)) < 0 || Int64.compare(sourceNs,
      Trajectory.nanoseconds(source.durationSeconds)) >= 0) throw "Held restart needs an unconsumed source interval";
    var contexts:Array<PathExecutionContext> = [];
    var geometry:Array<Trajectory> = [], distances:Array<Trajectory> = [];
    var joined:Null<Trajectory> = null, map:Null<Trajectory> = null, clockMotion:Null<Trajectory> = null;
    var clock:Null<PathTimeLaw> = null, motion:Null<Trajectory> = null, progress:Null<Trajectory> = null;
    var resultContext:Null<PathExecutionContext> = null;
    function release():Void {
      for (value in contexts) value.dispose();
      for (value in geometry) value.dispose();
      for (value in distances) value.dispose();
      var j = joined;
      if (j != null) j.dispose();
      var m = map;
      if (m != null) m.dispose();
      var cm = clockMotion;
      if (cm != null) cm.dispose();
      var c = clock;
      if (c != null) c.dispose();
      var mo = motion;
      if (mo != null) mo.dispose();
      var p = progress;
      if (p != null) p.dispose();
      var rc = resultContext;
      if (rc != null) rc.dispose();
    }
    try {
      var sourceEvents:Array<{at:Float, event:TimedEvent}> = [];
      var sourceSeconds = 0.0;
      var budgets:Array<RetimingErrorBudget> = [];
      for (index in 0...sources.length) {
        var plan = sources[index];
        if (plan == null
          || index > 0 && sources[index - 1].endsAtRest) throw "Held restart cannot cross an authored rest boundary";
        var owned = plan.retainContext();
        if (owned == null || !Std.isOfType(owned, PathExecutionContext)) {
          if (owned != null) owned.dispose();
          throw "Held restart needs materialized path progress";
        }
        var context:PathExecutionContext = cast owned;
        contexts.push(context);
        var first = contexts[0];
        if (context.path != first.path
          || context.opIndex != first.opIndex || context.distanceOffset != first.distanceOffset
          || context.shaped != first.shaped) throw "Held restart windows must belong to the same exact process path";
        if (context.retimingBudget == null || context.retimingBudget.jointCount()
          != plan.jointCount) throw "Held restart source has no reserved lowering-error budget";
        budgets.push(context.retimingBudget);
        var begin = index == 0 ? sourceNs : Int64.ofInt(0);
        var full = plan.copyTrajectory();
        try geometry.push(full.sliceTicks(begin, full.durationNanoseconds()));
        catch (error:Dynamic) {
          full.dispose();
          throw error;
        }
        full.dispose();
        var distance = context.copyDistance();
        try distances.push(distance.sliceTicks(begin, distance.durationNanoseconds()));
        catch (error:Dynamic) {
          distance.dispose();
          throw error;
        }
        distance.dispose();
        for (event in plan.events) if (index > 0 || Int64.compare(event.timeNs, begin) > 0) sourceEvents.push({
          at: sourceSeconds + Int64.toFloat(Int64.sub(event.timeNs, begin)) * 1e-9,
          event: event
        });
        sourceSeconds += geometry[geometry.length - 1].durationSeconds();
      }
      var first = contexts[0];
      var budget = RetimingErrorBudget.combine(budgets);
      tolerance = budget.nextTolerance(tolerance);
      var spent = budget.spend(tolerance);
      var endsAtRest = sources[sources.length - 1].endsAtRest;
      var ramp = settings.restartBounds();
      // Publication planning already reserves this normal rest-start ramp
      // followed by the outer executor filter. Final certificates remain strict.
      var acceleration = ramp.acceleration, jerk = ramp.jerk;
      var rampDistance = 1
        <= acceleration * acceleration / jerk ? Math.sqrt(1 / jerk) : (1 / acceleration + acceleration / jerk) / 2;
      if (!endsAtRest && sourceSeconds < rampDistance) {
        release();
        return null;
      }
      joined = Trajectory.concatenate(geometry);
      map = Trajectory.concatenate(distances);
      clockMotion = Trajectory.generateStateToState([0.0],
        [0.0],
        [0.0],
        [sourceSeconds],
        [1.0],
        [acceleration],
        [jerk],
        false,
        [endsAtRest ? 0.0 : 1.0]);
      var scalarLimits = new motionkit.trajectory.ValidationLimits(1, source.modelRevision, source.calibrationRevision);
      scalarLimits.position(0, 0, sourceSeconds);
      scalarLimits.velocity(0, 1);
      scalarLimits.acceleration(0, acceleration);
      scalarLimits.jerk(0, jerk);
      var scalar = clockMotion.validate(scalarLimits);
      for (check in [
        TrajectoryCoreConstants.MK_CHECK_POSITION,
        TrajectoryCoreConstants.MK_CHECK_VELOCITY,
        TrajectoryCoreConstants.MK_CHECK_ACCELERATION,
        TrajectoryCoreConstants.MK_CHECK_JERK
      ]) if (scalar.checks[check].status
        != TrajectoryCoreConstants.MK_CHECK_PASSED) throw "Held restart scalar position/V/A/J certificate refused";
      clock = PathTimeLaw.fromTrajectory(clockMotion);
      motion = joined.retimed(clock, tolerance);
      progress = map.retimed(clock, 1e-12);
      var events = [for (item in sourceEvents) new TimedEvent(Trajectory.nanoseconds(clock.distanceToTime(item.at)),
        item.event.channel,
        item.event.value,
        item.event.holdPolicy)];
      var duration = motion.durationSeconds();
      var times = [0.0, duration];
      for (segment in motion.segments()) {
        var start = Int64.toFloat(segment.timeFromStartNs) * 1e-9;
        var width = Int64.toFloat(segment.durationNs) * 1e-9;
        times.push(start);
        times.push(start + width / 2);
        times.push(start + width);
      }
      // Inspect original geometric samples at their actual new clock, as the
      // ordinary affine compiler does, rather than sampling a long cut at 1 kHz.
      var firstDistance = map.evaluate(0).positions[0], lastDistance = map.evaluate(sourceSeconds).positions[0];
      if (first.curve != null) for (distance in first.curve.s) if (distance > firstDistance
        && distance < lastDistance) {
        var low = 0.0, high = sourceSeconds;
        for (_ in 0...56) {
          var middle = (low + high) / 2;
          if (map.evaluate(middle).positions[0] < distance) low = middle;
          else high = middle;
        }
        times.push(clock.distanceToTime((low + high) / 2));
      }
      times.sort((a, b) -> a < b ? -1 : a > b ? 1 : 0);
      var unique:Array<Float> = [];
      for (time in times) if (unique.length == 0 || time > unique[unique.length - 1]) unique.push(time);
      times = unique;
      if (times.length > maxSamples) throw "Held restart exceeds its task sample budget";
      var positions = [for (time in times) progress.evaluate(time).positions[0]];
      var start = motion.evaluate(0.0), end = motion.evaluate(duration);
      var pending = new PendingMotion(first.opIndex,
        start.positions,
        end.positions,
        motion,
        events,
        first.path,
        positions,
        times,
        first.referencePolyline(),
        first.blendTolerance,
        [positions[0], positions[positions.length - 1]],
        positions,
        times);
      pending.startVelocity = start.velocities;
      pending.startAcceleration = start.accelerations;
      pending.continues = !endsAtRest;
      pending.filtered = true;
      pending.filteredShaped = first.shaped;
      pending.feed = first.feed;
      pending.distanceOffset = first.distanceOffset;
      // Recheck actual materialized geometry rather than inheriting a producer's
      // clearance certificate or the history of an unexecuted nominal clock.
      pending.geometryCurve = first.curve;
      resultContext = new PathExecutionContext(progress,
        first.path,
        first.curve,
        first.distanceOffset,
        first.feed,
        first.opIndex,
        first.shaped,
        first.referencePolyline(),
        first.blendTolerance,
        spent);
      progress = null;
      var retained = resultContext;
      pending.retainContext = executed -> retained.retain();
      pending.accept = plan -> retained.dispose();
      pending.abandon = () -> retained.dispose();
      resultContext = null;
      motion = null;
      release();
      return pending;
    } catch (error:Dynamic) {
      release();
      throw error;
    }
  }
}

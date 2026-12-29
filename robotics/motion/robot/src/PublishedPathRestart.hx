package materia.motion.robot;

import TrajectoryCore;
import materia.motion.event.TimedEvent;
import materia.motion.path.PathTimeLaw;
import materia.motion.robot.ProgramCompiler.PendingMotion;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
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
      || maxSamples < 2) {
      throw "Held restart needs retained publications, deployment timing and bounded lowering";
    }
    final source = sources[0];
    if (source == null || Int64.compare(sourceNs, Int64.ofInt(0)) < 0 || Int64.compare(sourceNs,
      Trajectory.nanoseconds(source.durationSeconds)) >= 0) {
      throw "Held restart needs an unconsumed source interval";
    }
    final contexts:Array<PathExecutionContext> = [];
    final geometry:Array<Trajectory> = [];
    final distances:Array<Trajectory> = [];
    var joined:Null<Trajectory> = null;
    var map:Null<Trajectory> = null;
    var clockMotion:Null<Trajectory> = null;
    var clock:Null<PathTimeLaw> = null;
    var motion:Null<Trajectory> = null;
    var progress:Null<Trajectory> = null;
    var resultContext:Null<PathExecutionContext> = null;
    function release():Void {
      for (value in contexts) value.dispose();
      for (value in geometry) value.dispose();
      for (value in distances) value.dispose();
      final j = joined;
      j?.dispose();
      final m = map;
      m?.dispose();
      final cm = clockMotion;
      cm?.dispose();
      final c = clock;
      c?.dispose();
      final mo = motion;
      mo?.dispose();
      final p = progress;
      p?.dispose();
      final rc = resultContext;
      rc?.dispose();
    }
    try {
      final sourceEvents:Array<{at:Float, event:TimedEvent}> = [];
      var sourceSeconds = 0.0;
      final budgets:Array<RetimingErrorBudget> = [];
      for (index in 0...sources.length) {
        final plan = sources[index];
        if (plan == null
          || (index > 0 && sources[index - 1].endsAtRest)) {
          throw "Held restart cannot cross an authored rest boundary";
        }
        final owned = plan.retainContext();
        final context = owned as? PathExecutionContext;
        if (context == null) {
          owned?.dispose();
          throw "Held restart needs materialized path progress";
        }
        contexts.push(context);
        final first = contexts[0];
        if (context.path != first.path
          || context.opIndex != first.opIndex || context.distanceOffset != first.distanceOffset
          || context.shaped != first.shaped) {
          throw "Held restart windows must belong to the same exact process path";
        }
        if (context.retimingBudget == null || context.retimingBudget.jointCount()
          != plan.jointCount) {
          throw "Held restart source has no reserved lowering-error budget";
        }
        budgets.push(context.retimingBudget);
        final begin = index == 0 ? sourceNs : Int64.ofInt(0);
        final full = plan.copyTrajectory();
        {
          defer full.dispose();
          geometry.push(full.sliceTicks(begin, full.durationNanoseconds()));
        }
        final distance = context.copyDistance();
        {
          defer distance.dispose();
          distances.push(distance.sliceTicks(begin, distance.durationNanoseconds()));
        }
        for (event in plan.events) {
          if (index > 0 || Int64.compare(event.timeNs, begin) > 0) {
            sourceEvents.push({
              at: sourceSeconds + Int64.toFloat(Int64.sub(event.timeNs, begin)) * 1e-9,
              event: event
            });
          }
        }
        sourceSeconds += geometry[geometry.length - 1].durationSeconds();
      }
      final first = contexts[0];
      final budget = RetimingErrorBudget.combine(budgets);
      tolerance = budget.nextTolerance(tolerance);
      final spent = budget.spend(tolerance);
      final endsAtRest = sources[sources.length - 1].endsAtRest;
      final ramp = settings.restartBounds();
      // Publication planning already reserves this normal rest-start ramp
      // followed by the outer executor filter. Final certificates remain strict.
      final acceleration = ramp.acceleration;
      final jerk = ramp.jerk;
      final rampDistance = 1
        <= acceleration * acceleration / jerk ? Math.sqrt(1 / jerk) : (1 / acceleration + acceleration / jerk) / 2;
      if (!endsAtRest && sourceSeconds < rampDistance) {
        release();
        return null;
      }
      joined = Trajectory.concatenate(geometry);
      map = Trajectory.concatenate(distances);
      clockMotion = Trajectory.generateStateToState({position: [0.0], velocity: [0.0], acceleration: [0.0]},
        [sourceSeconds],
        {velocity: [1.0], acceleration: [acceleration], jerk: [jerk]},
        {phase: false, targetVelocity: [endsAtRest ? 0.0 : 1.0]});
      final scalarLimits = materia.motion.trajectory.ValidationLimits(1, source.modelRevision,
        source.calibrationRevision);
      scalarLimits.position(0, 0, sourceSeconds);
      scalarLimits.velocity(0, 1);
      scalarLimits.acceleration(0, acceleration);
      scalarLimits.jerk(0, jerk);
      final scalar = clockMotion.validate(scalarLimits);
      for (check in [
        TrajectoryCoreConstants.MK_CHECK_POSITION,
        TrajectoryCoreConstants.MK_CHECK_VELOCITY,
        TrajectoryCoreConstants.MK_CHECK_ACCELERATION,
        TrajectoryCoreConstants.MK_CHECK_JERK
      ]) {
        if (scalar.checks[check].status
          != TrajectoryCoreConstants.MK_CHECK_PASSED) {
          throw "Held restart scalar position/V/A/J certificate refused";
        }
      }
      clock = PathTimeLaw.fromTrajectory(clockMotion);
      motion = joined.retimed(clock, tolerance);
      progress = map.retimed(clock, 1e-12);
      final events = [for (item in sourceEvents) TimedEvent(Trajectory.nanoseconds(clock.distanceToTime(item.at)),
        item.event.channel,
        item.event.value,
        item.event.holdPolicy)];
      final duration = motion.durationSeconds();
      var times = [0.0, duration];
      for (segment in motion.segments()) {
        final start = Int64.toFloat(segment.timeFromStartNs) * 1e-9;
        final width = Int64.toFloat(segment.durationNs) * 1e-9;
        times.push(start);
        times.push(start + width / 2);
        times.push(start + width);
      }
      // Inspect original geometric samples at their actual new clock, as the
      // ordinary affine compiler does, rather than sampling a long cut at 1 kHz.
      final firstDistance = map.evaluate(0).positions[0];
      final lastDistance = map.evaluate(sourceSeconds).positions[0];
      if (first.curve != null) {
        for (distance in first.curve.s) {
          if (distance > firstDistance
            && distance < lastDistance) {
            var low = 0.0;
            var high = sourceSeconds;
            for (_ in 0...56) {
              final middle = (low + high) / 2;
              if (map.evaluate(middle).positions[0] < distance) low = middle;
              else high = middle;
            }
            times.push(clock.distanceToTime((low + high) / 2));
          }
        }
      }
      times.sort((a, b) -> std.Comparison.compare(a, b));
      final unique:Array<Float> = [];
      for (time in times) {
        if (unique.length == 0 || time > unique[unique.length - 1]) unique.push(time);
      }
      times = unique;
      if (times.length > maxSamples) throw "Held restart exceeds its task sample budget";
      final positions = [for (time in times) progress.evaluate(time).positions[0]];
      final start = motion.evaluate(0.0);
      final end = motion.evaluate(duration);
      final pending = PendingMotion(first.opIndex,
        start.positions,
        end.positions,
        motion,
        events,
        first.path,
        {
          distances: positions,
          times: times,
          authoredPolyline: first.referencePolyline(),
          blendTolerance: first.blendTolerance,
          taskSampleDistances: [positions[0], positions[positions.length - 1]],
          checkDistances: positions,
          checkTimes: times
        }) {
          startVelocity = start.velocities,
          startAcceleration = start.accelerations,
          continues = !endsAtRest,
          filtered = true,
          filteredShaped = first.shaped,
          feed = first.feed,
          distanceOffset = first.distanceOffset
        };
      // Recheck actual materialized geometry rather than inheriting a producer's
      // clearance certificate or the history of an unexecuted nominal clock.
      pending.geometryCurve = first.curve;
      resultContext = PathExecutionContext(progress,
        {
          path: first.path,
          curve: first.curve,
          distanceOffset: first.distanceOffset,
          feed: first.feed,
          authoredPolyline: first.referencePolyline(),
          blendTolerance: first.blendTolerance
        },
        {
          opIndex: first.opIndex,
          shaped: first.shaped,
          retimingBudget: spent
        });
      progress = null;
      final retained = resultContext;
      pending.retainContext = executed -> retained.retain();
      pending.accept = plan -> retained.dispose();
      pending.abandon = () -> retained.dispose();
      resultContext = null;
      motion = null;
      release();
      return pending;
    } catch (error:Exception) {
      release();
      throw error;
    }
  }
}

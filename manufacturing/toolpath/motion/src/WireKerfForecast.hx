package materia.toolpath.motion;

import materia.motion.robot.CompiledProgram;
import materia.motion.robot.WireAxisKinematics;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.motion.WireMotionKerf.WireStationKerf;
import materia.toolpath.path.Provenance;

struct WireKerfObservation {
  public final planIndex:Int;
  public final timeSeconds:Float;
  /** Common ruled distance within the original authored move, metres. */
  public final sourceDistance:Float;
  public final source:Provenance;
  public final phase:WireMotionContext;
  public final wires:Array<WireStationKerf>;
}

typedef WireKerfForecastOptions = {
  ?stepSeconds:Float,
  ?maxSamples:Int,
  ?initialJoints:Array<Float>
}

/** Sample actual compiled motion through the shared quasi-steady kerf law.
    Samples include both ends and an interior point of every cutting phase, with a bounded
    time step and total count. Cold/rapid phases are excluded; incomplete
    phase metadata refuses. This is an explicit sampled forecast, not a
    continuous deviation certificate or a transient dwell melt-back model.
    The caller supplies calibrated effective W/m for each phase/wire. */
class WireKerfForecast {
  public static function sample(compiled:CompiledProgram, solver:WireAxisKinematics, binding:WireBinding,
      sources:ToolpathSourceMap, material:HotWireMaterial, powerPerLength:(WireMotionContext) -> Array<Float>,
      ?options:WireKerfForecastOptions):Array<WireKerfObservation> {
    final stepSeconds = options?.stepSeconds ?? 0.05;
    final maxSamples = options?.maxSamples ?? 100000;
    final initialJoints = options?.initialJoints;
    if (compiled == null || solver == null || binding == null || binding.process == null || sources == null
      || material == null || powerPerLength == null || !Math.isFinite(stepSeconds) || stepSeconds <= 0
      || maxSamples < 1) {
      throw "Wire kerf forecast needs compiled motion, process phases, material, power model and bounded sampling";
    }
    // Stationary output/dwell phases produce no cutting observations. In-stock
    // dwells refuse: this forecast has no transient melt-back law.
    WireCompiledClearance.validate(compiled, solver, binding, sources, initialJoints);
    final result:Array<WireKerfObservation> = [];
    var index = 0;
    final geometry = WireTrajectoryChecks.installedWires(binding)[0];
    final reversed = geometry.stationA > geometry.stationB;
    for (block in compiled.blocks) {
      for (i in 0...block.plans.length) {
        final plan = block.plans[i];
        final op = block.opIndices[i];
        final times = block.pathTimes[i];
        final distances = block.pathDistances[i];
        if (WireCompiledClearance.isStationary(sources, op)) {
          index++;
          continue;
        }
        if (times.length == 0 || times.length != distances.length)
          throw "Wire kerf forecast needs the compiled path/time map";
        for (j in 0...times.length) {
          if (!Math.isFinite(times[j]) || !Math.isFinite(distances[j]) || times[j] < -1e-12
            || times[j] > plan.durationSeconds + 1e-9 || distances[j] < 0
            || (j > 0 && (times[j] < times[j - 1] || distances[j] < distances[j - 1]))) {
            throw "Wire kerf forecast has an invalid compiled path/time map";
          }
        }
        final phases:Array<{from:Float, to:Float, startDistance:Float, endDistance:Float,
          context:WireMotionContext}> = [];
        for (entry in sources.entries) {
          final wireContext = entry.wire;
          if (entry.opIndex == op && wireContext != null) {
            if (!Math.isFinite(entry.startDistance) || !Math.isFinite(entry.endDistance) || entry.startDistance < 0
              || entry.endDistance < entry.startDistance || !Math.isFinite(wireContext.watts)
              || wireContext.watts < 0) {
              throw "Wire kerf forecast has an invalid process phase";
            }
            final from = timeAt(times, distances, entry.startDistance, plan.durationSeconds);
            final to = timeAt(times, distances, entry.endDistance, plan.durationSeconds);
            if (to > from) {
              phases.push({
                from: from,
                to: to,
                startDistance: entry.startDistance,
                endDistance: entry.endDistance,
                context: wireContext
              });
            }
          }
        }
        phases.sort((a, b) -> std.Comparison.compare(a.from, b.from));
        var through = 0.0;
        for (phase in phases) {
          if (phase.from > through + 1e-12) throw "Wire kerf forecast has incomplete process phase coverage";
          if (phase.from < through - 1e-12) throw "Wire kerf forecast has overlapping process phases";
          through = phase.to;
        }
        if (through < plan.durationSeconds - 1e-12) throw "Wire kerf forecast has incomplete process phase coverage";
        for (phase in phases) {
          final context = phase.context;
          if (context.rapid() || context.watts <= 0) continue;
          final steps = Math.max(2, Math.ceil((phase.to - phase.from) / stepSeconds));
          if (!Math.isFinite(steps) || steps + 1 > maxSamples - result.length)
            throw "Wire kerf forecast sample budget exhausted";
          final stepCount = steps.toInt();
          final powers = powerPerLength(context);
          for (j in 0...stepCount + 1) {
            final at = j == stepCount ? phase.to : phase.from + (phase.to - phase.from) * j / steps;
            final state = plan.evaluate(at);
            final distance = Math.max(0, Math.min(phase.endDistance - phase.startDistance,
              distanceAt(times, distances, at, plan.durationSeconds) - phase.startDistance));
            result.push(WireKerfObservation(planIndex: index,
              timeSeconds: at,
              sourceDistance: distance,
              source: context.source,
              phase: context,
              wires: WireMotionKerf.at(state.positions, state.velocities, solver, binding, material, powers,
              reversed ? [context.stock.maxY, context.stock.minY] : [context.stock.minY, context.stock.maxY])));
          }
        }
        index++;
      }
    }
    return result;
  }

  static function timeAt(times:Array<Float>, distances:Array<Float>, distance:Float, duration:Float):Float {
    if (distance <= distances[0]) return 0;
    if (distance >= distances[distances.length - 1]) return duration;
    for (i in 1...distances.length) {
      if (distance <= distances[i]) {
        final length = distances[i] - distances[i - 1];
        final fraction = length > 0 ? (distance - distances[i - 1]) / length : 0;
        return times[i - 1] + fraction * (times[i] - times[i - 1]);
      }
    }
    return duration;
  }

  static function distanceAt(times:Array<Float>, distances:Array<Float>, time:Float, duration:Float):Float {
    if (time <= 0) return distances[0];
    if (time >= duration) return distances[distances.length - 1];
    for (i in 1...times.length) {
      if (time <= times[i]) {
        final dt = times[i] - times[i - 1];
        final fraction = dt > 0 ? (time - times[i - 1]) / dt : 0;
        return distances[i - 1] + fraction * (distances[i] - distances[i - 1]);
      }
    }
    return distances[distances.length - 1];
  }
}

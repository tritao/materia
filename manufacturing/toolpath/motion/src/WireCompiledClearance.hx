package materia.toolpath.motion;

import materia.motion.kinematics.WireKinematics;
import materia.motion.planner.JointPathPolynomial;
import materia.motion.robot.CompiledProgram;
import materia.motion.robot.WireAxisKinematics;
import materia.spatial.Vec3;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.WireSweptClearance;
import std.Int64;

/** Actual timed motion, not nominal chords. Each polynomial's guide curves
    lie inside Bernstein hulls. Their distances from endpoint chords bound a
    tube around the four-corner wire sweep; subdivision proves clearance or
    reports refusal. Phase boundaries retain their own source/heat state. */
class WireCompiledClearance {
  /** Cold setup motion has no cutting permission. Certify the entire timed
      polynomial against every installed wire and every stock/fixture box.
      Homing may use declared overtravel, so its binding need not carry the
      ordinary program travel bounds (the native homing validator owns those). */
  public static function coldSegment(power:Array<Array<Float>>, binding:WireBinding, boxes:Array<Fixture>,
      radius:Float, maxDepth:Int = 24, maxCells:Int = 100000):Int {
    if (boxes == null || !Math.isFinite(radius) || radius < 0 || maxDepth < 0 || maxDepth > 40 || maxCells < 1)
      throw "Cold wire clearance needs geometry and bounded certificate budgets";
    final mechanics = WireTrajectoryChecks.logicalSegment(power, binding, maxDepth, maxCells);
    final failure = mechanics.failure;
    if (failure != null) throw failure.code + ": " + failure.message;
    final rows = [for (row in power) [for (i in 0...6) i < row.length ? row[i] : 0.0]];
    final control = JointPathPolynomial.bernstein(rows);
    var cells = mechanics.cells;
    for (wire in WireTrajectoryChecks.installedWires(binding)) {
      for (box in boxes) {
        if (box == null) throw "Cold wire clearance has a null obstacle";
        final stack = [{control: control, depth: 0}];
        while (stack.length > 0) {
          final cell = stack.pop();
          if (cell == null) break;
          if (++cells > maxCells) throw "WIRE_CLEARANCE_BUDGET: cold wire certificate exhausted its cell budget";
          if (clear(cell.control, wire, box, radius)) continue;
          if (cell.depth >= maxDepth)
            throw 'WIRE_COLD_CLEARANCE: wire ${wire.springId} cannot be certified clear of "${box.name}"';
          final split = JointPathPolynomial.split(cell.control);
          stack.push({control: split[1], depth: cell.depth + 1});
          stack.push({control: split[0], depth: cell.depth + 1});
        }
      }
    }
    return cells;
  }

  public static function validate(compiled:CompiledProgram, solver:WireAxisKinematics, binding:WireBinding,
      sources:ToolpathSourceMap, ?initialJoints:Array<Float>):Int {
    final process = binding.process;
    if (process == null) throw "Compiled wire clearance needs its process envelope";
    final wires = WireTrajectoryChecks.installedWires(binding);
    var cells = validateDwells(compiled, solver, binding, sources, initialJoints);
    // Motion-only clock: explicit dwells were already credited in each
    // context, and waited output readiness is a runtime barrier guarantee.
    final epochs:Map<Int, Float> = Map();
    var elapsed = 0.0;
    for (block in compiled.blocks) {
      for (i in 0...block.plans.length) {
        final plan = block.plans[i];
        final times = block.pathTimes[i];
        final distances = block.pathDistances[i];
        if (times.length > 0 && times.length == distances.length) {
          for (entry in sources.entries) {
            final context = entry.wire;
            if (context == null || context.stationary() || entry.opIndex != block.opIndices[i]) continue;
            final a = timeAt(times, distances, entry.startDistance, plan.durationSeconds);
            final b = timeAt(times, distances, entry.endDistance, plan.durationSeconds);
            if (b <= a) continue;
            final old = epochs.get(context.heatEpoch);
            final now = elapsed + a;
            if (old == null || now < old) epochs.set(context.heatEpoch, now);
          }
        }
        if (!isStationary(sources, block.opIndices[i])) elapsed += plan.durationSeconds;
      }
    }
    elapsed = 0;
    for (block in compiled.blocks) {
      for (i in 0...block.plans.length) {
        final plan = block.plans[i];
        final op = block.opIndices[i];
        final times = block.pathTimes[i];
        final distances = block.pathDistances[i];
        final segments = plan.segments();
        final controls = [
          for (segment in segments)
            JointPathPolynomial.bernstein(WireTrajectoryChecks.normalizedPower(segment.coefficients,
            Int64.toFloat(segment.durationNs) * 1e-9, solver))
        ];
        final envelopes = [for (wire in wires) envelope(controls, wire)];
        final covered:Array<{from:Float, to:Float}> = [];
        for (entry in sources.entries) {
          final context = entry.wire;
          if (entry.opIndex != op || context == null) continue;
          if (context.stationary()) {
            for (segment in segments) {
              for (row in segment.coefficients) {
                for (degree in 1...row.length) {
                  if (row[degree] != 0) {
                    throw WireProcessError("WIRE_STATIONARY_PHASE", context.source,
                      "Stationary process metadata covers a moving polynomial");
                  }
                }
              }
            }
          }
          if (!context.stationary() && (times.length == 0 || distances.length != times.length))
            throw WireProcessError("WIRE_TIME_MAP", context.source, "Compiled wire phase has no path/time map");
          final from = context.stationary() ? 0.0 : timeAt(times, distances, entry.startDistance, plan.durationSeconds);
          final to = context.stationary() ? plan.durationSeconds : timeAt(times, distances, entry.endDistance,
            plan.durationSeconds);
          if (to <= from) continue;
          covered.push({from: from, to: to});
          if (!context.stationary() && context.ready && !context.rapid() && context.fixtures.length == 0) continue;
          final boxes = [for (box in context.fixtures) {box: box, from: from, to: to}];
          var stockUntil = context.outputOnly && context.watts == 0 ? from : to;
          if (!context.stationary() && !context.rapid() && context.watts > 0) {
            if (context.ready) {
              stockUntil = from;
            }
            else {
              final epochStart = epochs.get(context.heatEpoch);
              if (epochStart == null)
                throw WireProcessError("WIRE_TIME_MAP", context.source, "Wire heat epoch has no compiled time");
              stockUntil = Math.min(to, epochStart + context.settlingRemaining - elapsed);
            }
          }
          if (stockUntil > from) boxes.push({box: context.stock, from: from, to: stockUntil});
          // A whole-plan Bernstein enclosure can reject a distant obstacle
          // once, independent of the number of short timing polynomials. It
          // includes all phases, so restricting it could only tighten the proof.
          final pending:Array<Array<{box:Fixture, from:Float, to:Float}>> = [];
          for (w in 0...wires.length) {
            final remaining:Array<{box:Fixture, from:Float, to:Float}> = [];
            for (target in boxes) {
              if (++cells > process.maxCells) {
                throw WireProcessError("WIRE_CLEARANCE_BUDGET", context.source,
                  "Compiled clearance cell budget exhausted", from);
              }
              if (!envelopeClear(envelopes[w], target.box, process.maxKerf / 2)) remaining.push(target);
            }
            pending.push(remaining);
          }
          for (s in 0...segments.length) {
            final segment = segments[s];
            final start = Int64.toFloat(segment.timeFromStartNs) * 1e-9;
            final duration = Int64.toFloat(segment.durationNs) * 1e-9;
            for (w in 0...wires.length) {
              final wire = wires[w];
              for (target in pending[w]) {
                final interval = clipTimes(start, duration, target.from, target.to);
                final box = target.box;
                if (interval == null) continue;
                final low = start + interval.from * duration;
                final high = start + interval.to * duration;
                final control = restrict(controls[s], interval.from, interval.to);
                final stack = [{control: control, from: low, to: high, depth: 0}];
                while (stack.length > 0) {
                  final cell = stack.pop();
                  if (cell == null) break;
                  cells++;
                  if (cells > process.maxCells) {
                    throw WireProcessError("WIRE_CLEARANCE_BUDGET", context.source,
                      "Compiled clearance cell budget exhausted", cell.from);
                  }
                  var certified:Bool;
                  try certified = clear(cell.control, wire, box, process.maxKerf / 2)
                  catch (error:Exception)
                    throw WireProcessError("WIRE_CLEARANCE_NUMERIC", context.source, '$error', cell.from);
                  if (certified) continue;
                  if (cell.depth >= process.maxDepth) {
                    final code = if (box == context.stock)(if (context.dwell) "WIRE_DWELL_STOCK"
                      else if (context.outputOnly) "WIRE_STATIONARY_HEAT" else if (context.rapid()) "WIRE_RAPID_STOCK"
                      else if (context.watts > 0) "WIRE_HEAT_UNSETTLED" else "WIRE_HEAT_OFF") else "WIRE_FIXTURE";
                    throw WireProcessError(code, context.source,
                      'Compiled wire ${wire.springId} cannot be certified clear of "${box.name}"',
                      (cell.from + cell.to) / 2);
                  }
                  final split = JointPathPolynomial.split(cell.control);
                  final middle = (cell.from + cell.to) / 2;
                  stack.push({control: split[1], from: middle, to: cell.to, depth: cell.depth + 1});
                  stack.push({control: split[0], from: cell.from, to: middle, depth: cell.depth + 1});
                }
              }
            }
          }
        }
        covered.sort((a, b) -> std.Comparison.compare(a.from, b.from));
        var through = 0.0;
        var source = sources.provenanceAt(op, distances.length == 0 ? 0 : distances[0]);
        if (source == null) source = materia.toolpath.path.Provenance(0, 0, 0);
        for (interval in covered) {
          if (interval.from > through + 1e-12) {
            throw WireProcessError("WIRE_PROCESS_COVERAGE", source,
              "Compiled motion has an uncovered process phase", through);
          }
          through = Math.max(through, interval.to);
        }
        if (through < plan.durationSeconds - 1e-12) {
          throw WireProcessError("WIRE_PROCESS_COVERAGE", source,
            "Compiled motion has no complete process phase coverage", through);
        }
        if (!isStationary(sources, op)) elapsed += plan.durationSeconds;
      }
    }
    return cells;
  }

  /** A native dwell is a host barrier and can have no execution plan at all.
      Certify its exact held pose as well as any output packet before it. */
  public static function validateDwells(compiled:CompiledProgram, solver:WireAxisKinematics, binding:WireBinding,
      sources:ToolpathSourceMap, initialJoints:Null<Array<Float>>):Int {
    final process = binding.process;
    if (process == null) throw "Dwell clearance needs a wire process envelope";
    var cells = 0;
    for (entry in sources.entries) {
      final context = entry.wire;
      if (context == null || !context.dwell) continue;
      var q = initialJoints;
      for (block in compiled.blocks) {
        for (i in 0...block.plans.length) {
          if (block.opIndices[i] <= entry.opIndex)
            q = block.plans[i].evaluate(block.plans[i].durationSeconds).positions;
        }
      }
      if (q == null) {
        throw WireProcessError("WIRE_DWELL_POSE", context.source,
          "Dwell certification needs its initial held joint configuration");
      }
      final logical = solver.logical(q);
      final power = [for (value in logical) [value]];
      final mechanical = WireTrajectoryChecks.logicalSegment(power, binding, process.maxDepth, process.maxCells);
      cells += mechanical.cells;
      if (cells > process.maxCells) {
        throw WireProcessError("WIRE_CLEARANCE_BUDGET", context.source,
          "Dwell certificate cell budget exhausted", 0);
      }
      final failure = mechanical.failure;
      if (failure != null) throw WireProcessError(failure.code, context.source, failure.message, 0);
      final control = JointPathPolynomial.bernstein([for (value in logical) [value, 0.0, 0.0, 0.0, 0.0, 0.0]]);
      for (wire in WireTrajectoryChecks.installedWires(binding)) {
        for (fixture in context.fixtures) {
          if (!clear(control, wire, fixture, process.maxKerf / 2)) {
            throw WireProcessError("WIRE_FIXTURE", context.source,
              'Stationary wire ${wire.springId} intersects fixture "${fixture.name}"', 0);
          }
        }
        if (!clear(control, wire, context.stock, process.maxKerf / 2)) {
          throw WireProcessError("WIRE_DWELL_STOCK", context.source,
            "Dwell inside stock needs a qualified transient melt-back model", 0);
        }
      }
    }
    return cells;
  }

  public static function isStationary(sources:ToolpathSourceMap, op:Int):Bool {
    for (entry in sources.entries) {
      final wire = entry.wire;
      if (entry.opIndex == op && wire != null && wire.stationary()) return true;
    }
    return false;
  }

  /** Every guide curve lies in its Bernstein hull; the wire is the linear
      interpolation of its two guides. The union's AABB encloses the complete
      physical wire for every polynomial, including extrema between samples. */
  static function envelope(controls:Array<Array<Array<Float>>>, wire:WireKinematics):Array<Float> {
    final bounds = [
      Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY,
      Math.min(wire.left.plane, wire.right.plane), Math.max(wire.left.plane, wire.right.plane), 1.0
    ];
    for (value in [wire.left.x0, wire.right.x0, wire.left.z0, wire.right.z0])
      bounds[6] = Math.max(bounds[6], Math.abs(value));
    for (control in controls) {
      for (i in 0...6) {
        // Preserve input scale even when a large guide offset cancels its
        // logical coordinate to a small physical position.
        for (row in control) bounds[6] = Math.max(bounds[6], Math.abs(row[i]));
        for (value in [wire.left.x0 + control[0][i], wire.right.x0 + control[2][i]]) {
          bounds[0] = Math.min(bounds[0], value);
          bounds[1] = Math.max(bounds[1], value);
        }
        for (value in [wire.left.z0 + control[1][i], wire.right.z0 + control[3][i]]) {
          bounds[2] = Math.min(bounds[2], value);
          bounds[3] = Math.max(bounds[3], value);
        }
      }
    }
    return bounds;
  }

  static function envelopeClear(bounds:Array<Float>, box:Fixture, radius:Float):Bool {
    final coordinates = [box.minX, box.maxX, box.minZ, box.maxZ, box.minY, box.maxY];
    var scale = 1.0;
    for (value in bounds.concat(coordinates)) {
      if (!Math.isFinite(value)) return false;
      scale = Math.max(scale, Math.abs(value));
    }
    // Inflate for arithmetic uncertainty; this only makes the broad-phase
    // refusal more conservative and never expands cutting permission.
    final margin = radius + 64 * 2.220446049250313e-16 * scale;
    for (axis in 0...3) {
      if (bounds[2 * axis + 1] + margin < coordinates[2 * axis]
        || bounds[2 * axis] - margin > coordinates[2 * axis + 1]) {
        return true;
      }
    }
    return false;
  }

  static function clear(control:Array<Array<Float>>, wire:WireKinematics, box:Fixture, radius:Float):Bool {
    final dy = wire.right.plane - wire.left.plane;
    final curves:Array<Array<Vec3>> = [];
    final low = Math.max(box.minY - radius, Math.min(wire.left.plane, wire.right.plane));
    final high = Math.min(box.maxY + radius, Math.max(wire.left.plane, wire.right.plane));
    if (low > high) return true;
    for (y in [low, high]) {
      final t = (y - wire.left.plane) / dy;
      curves.push([
        for (i in 0...6)
          Vec3((1 - t) * (wire.left.x0 + control[0][i]) + t * (wire.right.x0 + control[2][i]), y,
          (1 - t) * (wire.left.z0 + control[1][i]) + t * (wire.right.z0 + control[3][i]))
      ]);
    }
    var deviation = 0.0;
    for (curve in curves) {
      final a = curve[0];
      final b = curve[5];
      final dx = b.x - a.x;
      final dz = b.z - a.z;
      final squared = dx * dx + dz * dz;
      for (point in curve) {
        final t = squared > 0 ? Math.max(0, Math.min(1, ((point.x - a.x) * dx + (point.z - a.z) * dz) / squared)) : 0;
        deviation = Math.max(deviation,
          Math.sqrt(Math.pow(point.x - a.x - t * dx, 2) + Math.pow(point.z - a.z - t * dz, 2)));
      }
    }
    return WireSweptClearance.hullClear([curves[0][0], curves[1][0], curves[0][5], curves[1][5]], box,
      radius + deviation);
  }

  static function splitAt(control:Array<Array<Float>>, fraction:Float):Array<Array<Array<Float>>> {
    final left:Array<Array<Float>> = [];
    final right:Array<Array<Float>> = [];
    for (row in control) {
      var level = row.copy();
      final a = [level[0]];
      final b = [level[5]];
      for (_ in 1...6) {
        level = [for (i in 0...level.length - 1)(1 - fraction) * level[i] + fraction * level[i + 1]];
        a.push(level[0]);
        b.unshift(level[level.length - 1]);
      }
      left.push(a);
      right.push(b);
    }
    return [left, right];
  }

  /** Intersect in the normalized segment domain. Adding a nanosecond
      duration to a long absolute clock, then subtracting it, can produce
      a fraction greater than one even for a complete segment. Local [0,1]
      intersection keeps exact full-segment bounds without a looser guard. */
  static function clipTimes(start:Float, duration:Float, from:Float, to:Float):Null<{from:Float, to:Float}> {
    if (!Math.isFinite(start) || !Math.isFinite(duration) || duration <= 0 || !Math.isFinite(from)
      || !Math.isFinite(to) || to < from) {
      throw "Compiled wire time interval is invalid";
    }
    final low = Math.max(0, (from - start) / duration), high = Math.min(1, (to - start) / duration);
    return high <= low ? null : {from: low, to: high};
  }

  public static function restrict(control:Array<Array<Float>>, from:Float, to:Float):Array<Array<Float>> {
    if (!Math.isFinite(from) || !Math.isFinite(to) || from < -1e-12 || to > 1 + 1e-12 || to < from - 1e-12)
      throw "Compiled wire polynomial interval is invalid";
    final a = Math.max(0, Math.min(1, from));
    final b = Math.max(a, Math.min(1, to));
    final left = b < 1 ? splitAt(control, b)[0] : control;
    return a > 0 && b > 0 ? splitAt(left, a / b)[1] : left;
  }

  static function timeAt(times:Array<Float>, distances:Array<Float>, distance:Float, duration:Float):Float {
    if (distance <= distances[0]) return 0;
    if (distance >= distances[distances.length - 1]) return duration;
    for (i in 1...distances.length) {
      if (distance <= distances[i]) {
        final length = distances[i] - distances[i - 1];
        final f = length > 0 ? (distance - distances[i - 1]) / length : 0;
        return times[i - 1] + f * (times[i] - times[i - 1]);
      }
    }
    return times[times.length - 1];
  }
}

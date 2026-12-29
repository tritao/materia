package materia.toolpath.motion;

import materia.motion.kinematics.WireKinematics;
import materia.motion.kinematics.WireSetKinematics;
import materia.motion.planner.JointPathPolynomial;
import materia.motion.robot.CompiledProgram;
import materia.motion.robot.WireAxisKinematics;
import materia.toolpath.path.Provenance;
import std.Int64;
import std.collections.ReadonlyArray;

typedef WireMechanicalFailure = {code:String, message:String, fraction:Float};
typedef WireMechanicalReport = {cells:Int, failure:Null<WireMechanicalFailure>};

/** Continuous certificates for actual timed tower polynomials. Bernstein
    hulls bound travel and guide separation; unresolved cells are subdivided,
    never silently accepted. Floating-point slack is numerical, not a process
    tolerance. The native joint validator independently checks model limits. */
class WireTrajectoryChecks {
  static final EPS = 2.220446049250313e-16;

  public static function installedWires(binding:WireBinding):ReadonlyArray<WireKinematics> {
    final set = binding.kinematics as? WireSetKinematics;
    if (set != null) {
      return set.wires;
    }
    if (binding.kinematics is WireKinematics) return [binding.kinematics];
    throw "Compiled spring certification needs installed wire guide geometry";
  }

  /** Four tower-coordinate power polynomials over normalized u in [0,1].
      Public for independent synthetic-trajectory checks without a controller. */
  public static function logicalSegment(power:Array<Array<Float>>, binding:WireBinding, maxDepth:Int = 24,
      maxCells:Int = 100000):WireMechanicalReport {
    if (binding == null || power == null || power.length != 4 || maxDepth < 0 || maxDepth > 40 || maxCells < 1)
      throw "Wire polynomial certificate needs four rows and positive bounded budgets";
    final rows:Array<Array<Float>> = [];
    for (row in power) {
      if (row == null || row.length < 1 || row.length > 6)
        throw "Wire certificate supports polynomials through degree five";
      for (value in row) {
        if (!Math.isFinite(value)) throw "Wire polynomial coefficients must be finite";
      }
      rows.push([for (i in 0...6) i < row.length ? row[i] : 0.0]);
    }
    final wires = installedWires(binding);
    var cells = 0;
    final boundLower = binding.lower;
    final boundUpper = binding.upper;
    final stack = [{control: JointPathPolynomial.bernstein(rows), depth: 0, from: 0.0, to: 1.0}];
    while (stack.length > 0) {
      final cell = stack.pop();
      if (cell == null) break;
      cells++;
      if (cells > maxCells) {
        return {
          cells: cells,
          failure: {
            code: "WIRE_CERTIFICATE_BUDGET",
            message: "Compiled wire certificate cell budget exhausted",
            fraction: (cell.from + cell.to) / 2
          }
        };
      }
      final control = cell.control;
      var scale = 1.0;
      for (row in control) {
        for (value in row) {
          if (!Math.isFinite(value)) {
            return {
              cells: cells,
              failure: {
                code: "WIRE_CERTIFICATE_NUMERIC",
                message: "Nonfinite Bernstein control value",
                fraction: cell.from
              }
            };
          }
          scale = Math.max(scale, Math.abs(value));
        }
      }
      final roundoff = 256 * EPS * scale;
      var reason:Null<String> = null;
      var code = "WIRE_TRAVEL";
      for (end in [0, 5]) {
        final q = [for (row in control) row[end]];
        final fraction = end == 0 ? cell.from : cell.to;
        if (boundLower != null && boundUpper != null) {
          for (i in 0...4) {
            if (q[i] < boundLower[i] - roundoff || q[i] > boundUpper[i] + roundoff) {
              return {
                cells: cells,
                failure: {
                  code: "WIRE_TRAVEL",
                  message: 'Tower ${binding.axisIds[i]} is outside installed travel',
                  fraction: fraction
                }
              };
            }
          }
        }
        for (wire in wires) {
          final problem = wire.springProblem(q);
          if (problem != null)
            return {cells: cells, failure: {code: "WIRE_SPRING", message: problem, fraction: fraction}};
        }
      }
      if (boundLower != null && boundUpper != null) {
        for (i in 0...4) {
          for (value in control[i]) {
            if (value < boundLower[i] - roundoff || value > boundUpper[i] + roundoff)
              reason = 'Cannot bound tower ${binding.axisIds[i]} inside installed travel';
          }
        }
      }
      for (wire in wires) {
        var minX = Math.POSITIVE_INFINITY;
        var maxX = Math.NEGATIVE_INFINITY;
        var minZ = Math.POSITIVE_INFINITY;
        var maxZ = Math.NEGATIVE_INFINITY;
        final dy = wire.right.plane - wire.left.plane;
        var upper = 0.0;
        for (i in 0...6) {
          final dx = wire.right.x0 - wire.left.x0 + control[2][i] - control[0][i];
          final dz = wire.right.z0 - wire.left.z0 + control[3][i] - control[1][i];
          minX = Math.min(minX, dx);
          maxX = Math.max(maxX, dx);
          minZ = Math.min(minZ, dz);
          maxZ = Math.max(maxZ, dz);
          upper = Math.max(upper, dx * dx + dy * dy + dz * dz);
        }
        function minimumSquared(low:Float, high:Float):Float
          return low <= 0 && high >= 0 ? 0 : Math.min(low * low, high * high);
        final lower = dy * dy + minimumSquared(minX, maxX) + minimumSquared(minZ, maxZ);
        final minimum = wire.wireLength * wire.wireLength;
        final maximum = Math.pow(wire.wireLength + wire.springStroke, 2);
        final epsilon = 256 * EPS * Math.max(Math.max(scale * scale, upper), maximum);
        if (!Math.isFinite(lower) || !Math.isFinite(upper) || !Math.isFinite(epsilon)) {
          return {
            cells: cells,
            failure: {
              code: "WIRE_CERTIFICATE_NUMERIC",
              message: "Compiled guide separation arithmetic overflow",
              fraction: cell.from
            }
          };
        }
        if (lower < minimum - epsilon || upper > maximum + epsilon) {
          code = "WIRE_SPRING";
          reason = 'Cannot certify spring ${wire.springId} inside its slack/stroke limits';
        }
      }
      if (reason == null) continue;
      if (cell.depth >= maxDepth) {
        return {
          cells: cells,
          failure: {
            code: code,
            message: reason + " (subdivision depth exhausted)",
            fraction: (cell.from + cell.to) / 2
          }
        };
      }
      final split = JointPathPolynomial.split(control);
      final middle = (cell.from + cell.to) / 2;
      stack.push({control: split[1], depth: cell.depth + 1, from: middle, to: cell.to});
      stack.push({control: split[0], depth: cell.depth + 1, from: cell.from, to: middle});
    }
    return {cells: cells, failure: null};
  }

  public static function validate(compiled:CompiledProgram, solver:WireAxisKinematics, binding:WireBinding,
      sources:ToolpathSourceMap, maxDepth:Int = 24, maxCells:Int = 100000):Int {
    if (compiled == null || solver == null || binding == null || sources == null || maxDepth < 0 || maxDepth > 40
      || maxCells < 1) {
      throw "Compiled wire check needs its model, source map and bounded budgets";
    }
    var cells = 0;
    for (block in compiled.blocks) {
      for (index in 0...block.plans.length) {
        final plan = block.plans[index];
        final op = block.opIndices[index];
        for (segment in plan.segments()) {
          final seconds = Int64.toFloat(segment.durationNs) * 1e-9;
          final start = Int64.toFloat(segment.timeFromStartNs) * 1e-9;
          final power = normalizedPower(segment.coefficients, seconds, solver);
          final result = logicalSegment(power, binding, maxDepth, cells < maxCells ? maxCells - cells : 1);
          cells += result.cells;
          var failure = result.failure;
          if (cells > maxCells && failure == null) {
            failure = {
              code: "WIRE_CERTIFICATE_BUDGET",
              message: "Compiled wire certificate cell budget exhausted",
              fraction: 0.0
            };
          }
          if (failure != null) {
            final time = start + seconds * failure.fraction;
            final distance = distanceAt(block.pathTimes[index], block.pathDistances[index], time);
            var source = sources.provenanceAt(op, distance);
            if (source == null) source = Provenance(0, 0, 0);
            throw WireProcessError(failure.code, source, failure.message, time);
          }
        }
      }
    }
    return cells;
  }

  public static function normalizedPower(coefficients:Array<Array<Float>>, seconds:Float,
      solver:WireAxisKinematics):Array<Array<Float>> {
    final power:Array<Array<Float>> = [];
    for (axis in solver.axes) {
      final row = coefficients[axis.jointIndices[0]];
      final scale = axis.jointScale(0);
      power.push([
        for (i in 0...6)
          ((i < row.length ? row[i] : 0) - (i == 0 ? axis.jointOffset(0) : 0)) / scale * Math.pow(seconds, i)
      ]);
    }
    return power;
  }

  static function distanceAt(times:Array<Float>, distances:Array<Float>, time:Float):Float {
    if (times.length == 0 || times.length != distances.length) return 0;
    if (time <= times[0]) return distances[0];
    for (i in 1...times.length) {
      if (time <= times[i]) {
        final dt = times[i] - times[i - 1];
        final f = dt > 0 ? (time - times[i - 1]) / dt : 0;
        return distances[i - 1] + f * (distances[i] - distances[i - 1]);
      }
    }
    return distances[distances.length - 1];
  }
}

package materia.motion.robot;

import materia.motion.axis.MotionAxis;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.path.PosePath;
import materia.motion.path.PosePositionBound;
import materia.motion.path.PosePrimitive;
import materia.motion.path.RuledPathPrimitive;
import materia.motion.planner.JointPathPolynomial;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingBackend;
import materia.motion.planner.StreamingPathTimingBackend;
import materia.motion.robot.ProgramCompiler.PendingMotion;

/** Spend only the path allowance not already used by geometry and native lowering: the tool point's on Cartesian axes,
    and on a wire machine that of whichever station is further off. */
class PathMergeBudget {
  /** One immutable section's proof, including a proved absence of remaining budget. */
  public final budget:Null<MergeErrorBudget>;

  /** Whether a machine's axes map a joint error to a bounded tool error, whatever its position. */
  public static function supports(solver:KinematicsSolver):Bool
    return (solver is AxisKinematics) || (solver is WireAxisKinematics);

  public function new(solver:KinematicsSolver,
      timing:PathTimingBackend,
      path:PosePath,
      curve:JointPathSamples,
      seconds:Float,
      projection:Null<CouplingProjection>) {
    final profiling = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    final wall = profiling ? std.time.Clock.unixTime() : 0.0;
    final cpu = profiling ? std.time.Clock.processCpuTime() : 0.0;
    budget = calculate(solver, timing, path, curve, seconds, projection);
    if (profiling) {
      println("PROCESS_PATH_STAGE "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("stage", std.json.JsonValue.Text("geometry_merge_budget")),
          std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - wall)),
          std.json.JsonField("cpuSeconds", std.json.JsonValue.Number(std.time.Clock.processCpuTime() - cpu))
        ]))));
    }
  }

  public static function derive(solver:KinematicsSolver,
      timing:PathTimingBackend,
      pending:PendingMotion,
      seconds:Float,
      projection:Null<CouplingProjection>):Null<MergeErrorBudget> {
    if (pending.authoredPolyline != null) return null;
    return calculate(solver, timing, pending.path, pending.geometryCurve, seconds, projection);
  }

  static function interpolationBound(primitive:PosePrimitive, wire:Null<WireAxisKinematics>,
      control:Array<Array<Float>>, from:Float, to:Float):Null<Float> {
    var bound:Float;
    if (wire == null) {
      if (!(primitive is PosePositionBound)) return null;
      bound = primitive.positionErrorBound(control, from, to);
    } else {
      if (!(primitive is RuledPathPrimitive)) return null;
      final ordinates = [for (k in 0...6) wire.wire.stationPoints([for (row in control) row[k]])];
      bound = primitive.stationErrorBound([for (axis in 0...6) [for (ordinate in ordinates) ordinate[axis]]], from, to);
    }
    return Math.isFinite(bound) && bound >= 0 ? bound : null;
  }

  /** The furthest either station moves when every tower axis moves by at most one unit. */
  static function stationGain(wire:WireAxisKinematics):Float {
    final origin = wire.wire.stationPoints([0.0, 0, 0, 0]);
    final reach = [for (_ in 0...6) 0.0];
    for (i in 0...4) {
      final moved = wire.wire.stationPoints([for (axis in 0...4) axis == i ? 1.0 : 0.0]);
      for (axis in 0...6) reach[axis] += Math.abs(moved[axis] - origin[axis]);
    }
    return Math.sqrt(Math.max(reach[0] * reach[0] + reach[1] * reach[1] + reach[2] * reach[2],
      reach[3] * reach[3] + reach[4] * reach[4] + reach[5] * reach[5]));
  }

  static function calculate(solver:KinematicsSolver,
      timing:PathTimingBackend,
      path:Null<PosePath>,
      curve:Null<JointPathSamples>,
      seconds:Float,
      projection:Null<CouplingProjection>):Null<MergeErrorBudget> {
    if (path == null || curve == null || !(timing is StreamingPathTimingBackend)) return null;
    var used = 0.0;
    var allowed = Math.POSITIVE_INFINITY;
    if (path.authoredGeometry != null) {
      if (path.geometryDeviationBound == null) return null;
      used = path.geometryDeviationBound;
      allowed = path.blendTolerance;
    } else {
      for (primitive in path.primitives) {
        allowed = Math.min(allowed,
          Math.min(primitive.startWaypoint().positionTolerance, primitive.endWaypoint().positionTolerance));
      }
    }
    final wire = solver as? WireAxisKinematics;
    var axes:Array<MotionAxis>;
    if (wire != null) axes = wire.axes;
    else if (solver is AxisKinematics) axes = [solver.x, solver.y, solver.z];
    else return null;
    var interpolation = 0.0;
    var at = 0;
    for (span in 0...curve.s.length - 1) {
      while (at + 1 < path.primitives.length && curve.s[span] >= path.startOf(at) + path.primitives[at].length()) at++;
      final primitive = path.primitives[at];
      final length = primitive.length();
      var local = curve.s[span] - path.startOf(at);
      var end = curve.s[span + 1] - path.startOf(at);
      if (local < -1e-12 || end > length + 1e-12) return null;
      local = Math.max(0, local);
      end = Math.min(length, end);
      final control =
        [for (axis in axes) [for (value in JointPathPolynomial.bernsteinJoint(curve,
        span,
        axis.jointIndices[0]))(value - axis.jointOffset(0)) / axis.jointScale(0)]];
      final bound = interpolationBound(primitive, wire, control, local, end);
      if (bound == null) return null;
      interpolation = Math.max(interpolation, bound);
    }
    final tolerances = timing.loweringJointTolerances(curve.jointCount);
    final errors = [for (axis in axes) tolerances[axis.jointIndices[0]] / Math.abs(axis.jointScale(0))];
    var largest = 0.0;
    for (error in errors) largest = Math.max(largest, error);
    if (!Math.isFinite(largest) || largest <= 0) return null;
    // Scaling avoids squaring subnormal or very large per-axis errors.
    // The arithmetic reserve below also covers this three-coordinate norm.
    var squares = 0.0;
    for (error in errors) squares += (error / largest) * (error / largest);
    // Cartesian axes are square to each other. Tower axes add up at a station.
    final gain = wire == null ? Math.sqrt(3.0) : stationGain(wire);
    if (!Math.isFinite(gain) || gain <= 0) return null;
    final lowering = largest * (wire == null ? Math.sqrt(squares) : gain);
    var remaining = allowed - used - interpolation - lowering;
    remaining -= 512 * 2.220446049250313e-16 * (allowed + used + interpolation + lowering + path.length());
    if (!Math.isFinite(remaining) || remaining <= 0) return null;
    final count = solver.jointCount();
    final position = [for (_ in 0...count) 0.0];
    final owned = [for (_ in 0...count) false];
    // The box of axis errors that stays within `remaining` of the path.
    for (axis in axes) {
      for (slot in 0...axis.jointIndices.length) {
        final joint = axis.jointIndices[slot];
        position[joint] = remaining / gain * Math.abs(axis.jointScale(slot));
        owned[joint] = true;
      }
    }
    // The distance-driven joint receives the same additional path-phase allowance,
    // expressed in its own units through the actual ramp profile (including overshoot).
    final drive = path.drive;
    if (drive != null) {
      position[drive.joint] = drive.maximumRate() * remaining;
      owned[drive.joint] = true;
    }
    if (projection != null) {
      for (follower in projection.followers) {
        var sum = 0.0;
        for (term in projection.termsOf(follower)) sum += Math.abs(term.ratio) * position[term.leader];
        position[follower] = owned[follower] ? Math.min(position[follower], sum) : sum;
      }
    }
    return MergeErrorBudget(position, seconds);
  }
}

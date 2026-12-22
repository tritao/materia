package motionkit.robot;

import motionkit.path.PosePath;
import motionkit.path.PosePositionBound;
import motionkit.planner.JointPathPolynomial;
import motionkit.planner.JointPathSamples;
import motionkit.planner.PathTimingBackend;
import motionkit.planner.StreamingPathTimingBackend;
import motionkit.robot.ProgramCompiler.PendingMotion;

/** Spend only the Cartesian path allowance not already used by geometry and native lowering. */
class PathMergeBudget {
  /** One immutable section's proof, including a proved absence of remaining budget. */
  public final budget:Null<MergeErrorBudget>;

  public function new(solver:AxisKinematics,
      timing:PathTimingBackend,
      path:PosePath,
      curve:JointPathSamples,
      seconds:Float,
      projection:Null<CouplingProjection>) {
    var profiling = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    var wall = profiling ? std.time.Clock.unixTime() : 0.0, cpu = profiling ? std.time.Clock.processCpuTime() : 0.0;
    budget = calculate(solver, timing, path, curve, seconds, projection);
    if (profiling) println("PROCESS_PATH_STAGE "
      + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("stage", std.json.JsonValue.Text("geometry_merge_budget")),
        new std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - wall)),
        new std.json.JsonField("cpuSeconds", std.json.JsonValue.Number(std.time.Clock.processCpuTime() - cpu))
      ]))));
  }

  public static function derive(solver:AxisKinematics,
      timing:PathTimingBackend,
      pending:PendingMotion,
      seconds:Float,
      projection:Null<CouplingProjection>):Null<MergeErrorBudget> {
    if (pending.authoredPolyline != null) return null;
    return calculate(solver, timing, pending.path, pending.geometryCurve, seconds, projection);
  }

  static function calculate(solver:AxisKinematics,
      timing:PathTimingBackend,
      path:Null<PosePath>,
      curve:Null<JointPathSamples>,
      seconds:Float,
      projection:Null<CouplingProjection>):Null<MergeErrorBudget> {
    if (path == null || curve == null || !Std.isOfType(timing, StreamingPathTimingBackend)) return null;
    var used = 0.0, allowed = Math.POSITIVE_INFINITY;
    if (path.authoredGeometry != null) {
      if (path.geometryDeviationBound == null) return null;
      used = path.geometryDeviationBound;
      allowed = path.blendTolerance;
    } else for (primitive in path.primitives) allowed = Math.min(allowed,
      Math.min(primitive.startWaypoint().positionTolerance, primitive.endWaypoint().positionTolerance));
    var interpolation = 0.0, at = 0;
    for (span in 0...curve.s.length - 1) {
      while (at + 1 < path.primitives.length && curve.s[span] >= path.startOf(at) + path.primitives[at].length()) at++;
      var primitive = path.primitives[at], length = primitive.length();
      if (!Std.isOfType(primitive, PosePositionBound)) return null;
      var local = curve.s[span] - path.startOf(at), end = curve.s[span + 1] - path.startOf(at);
      if (local < -1e-12 || end > length + 1e-12) return null;
      local = Math.max(0, local);
      end = Math.min(length, end);
      var cartesian =
        [for (axis in [solver.x, solver.y, solver.z])[for (value in JointPathPolynomial.bernsteinJoint(curve,
        span,
        axis.jointIndices[0]))(value - axis.jointOffset(0)) / axis.jointScale(0)]];
      var bound = (cast primitive:PosePositionBound).positionErrorBound(cartesian, local, end);
      if (!Math.isFinite(bound) || bound < 0) return null;
      interpolation = Math.max(interpolation, bound);
    }
    var nativeTiming:StreamingPathTimingBackend = cast timing;
    var tolerances = nativeTiming.loweringJointTolerances(curve.jointCount);
    var errors = [for (axis in [solver.x,
      solver.y, solver.z]) tolerances[axis.jointIndices[0]] / Math.abs(axis.jointScale(0))];
    var largest = 0.0;
    for (error in errors) largest = Math.max(largest, error);
    if (!Math.isFinite(largest) || largest <= 0) return null;
    // Scaling avoids squaring subnormal or very large per-axis errors.
    // The arithmetic reserve below also covers this three-coordinate norm.
    var squares = 0.0;
    for (error in errors) squares += (error / largest) * (error / largest);
    var lowering = largest * Math.sqrt(squares);
    var remaining = allowed - used - interpolation - lowering;
    remaining -= 512 * 2.220446049250313e-16 * (allowed + used + interpolation + lowering + path.length());
    if (!Math.isFinite(remaining) || remaining <= 0) return null;
    var count = solver.jointCount(), position = [for (_ in 0...count) 0.0], owned = [for (_ in 0...count) false];
    // An inscribed XYZ box has Euclidean radius `remaining` in the tool frame.
    for (axis in [solver.x, solver.y, solver.z]) for (slot in 0...axis.jointIndices.length) {
      var joint = axis.jointIndices[slot];
      position[joint] = remaining / Math.sqrt(3.0) * Math.abs(axis.jointScale(slot));
      owned[joint] = true;
    }
    // The distance-driven joint receives the same additional path-phase allowance,
    // expressed in its own units through the actual ramp profile (including overshoot).
    var drive = path.drive;
    if (drive != null) {
      position[drive.joint] = drive.maximumRate() * remaining;
      owned[drive.joint] = true;
    }
    if (projection != null) for (follower in projection.followers) {
      var sum = 0.0;
      for (term in projection.termsOf(follower)) sum += Math.abs(term.ratio) * position[term.leader];
      position[follower] = owned[follower] ? Math.min(position[follower], sum) : sum;
    }
    return new MergeErrorBudget(position, seconds);
  }
}

package materia.motion.robot;

import materia.motion.path.PosePath;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingSnapshot;
import materia.motion.trajectory.ExecutionPlanContext;
import materia.motion.trajectory.Trajectory;
import materia.spatial.Transform3;
import std.Int64;

/** Materialized path geometry and feed metadata for a published execution context. */
typedef PathExecutionGeometry = {
  path:Null<PosePath>,
  curve:Null<JointPathSamples>,
  distanceOffset:Float,
  feed:Float,
  ?authoredPolyline:Array<Transform3>,
  ?blendTolerance:Float
}

/** Operation and budget metadata for a published execution context. */
typedef PathExecutionMetadata = {
  opIndex:Int,
  shaped:Bool,
  ?retimingBudget:RetimingErrorBudget
}

/** Output-clock interval and shaping lag for flattening a timing snapshot. */
typedef PathCaptureWindow = {
  beginNs:Int64,
  endNs:Int64,
  lagNs:Int64
}

/** Flat progress metadata for one materialized publication. Geometry is owned
 * by ExecutionPlan, not reconstructed from the generating path on restart.
 * No previous plan, planner, generating limits or filter history is retained.
 */
class PathExecutionContext implements ExecutionPlanContext implements std.Disposable {
  public final path:Null<PosePath>;
  public final curve:Null<JointPathSamples>;
  public final distanceOffset:Float;
  public final feed:Float;
  public final opIndex:Int;
  public final shaped:Bool;
  public final blendTolerance:Float;
  /** Immutable reserved/consumed geometry allowance in each joint's own units. */
  public final retimingBudget:Null<RetimingErrorBudget>;
  final authoredPolyline:Null<Array<Transform3>>;
  var disposed = false;
  var checkHistory:Null<PlanCheckHistory>;

  /** Owns normalized distance coefficients on success only. */
  public function new(final distance:Trajectory,
      geometry:PathExecutionGeometry,
      metadata:PathExecutionMetadata) {
    if (distance == null || geometry == null || metadata == null) {
      throw "Path publication needs scalar progress, exact geometry metadata and finite bounds";
    }
    final path = geometry.path;
    final curve = geometry.curve;
    final distanceOffset = geometry.distanceOffset;
    final feed = geometry.feed;
    final authoredPolyline = geometry.authoredPolyline;
    final blendTolerance = geometry.blendTolerance ?? 0.0;
    final opIndex = metadata.opIndex;
    final shaped = metadata.shaped;
    final retimingBudget = metadata.retimingBudget;
    if (distance.jointCount() != 1 || (path == null) != (curve == null)
      || !Math.isFinite(distanceOffset) || !Math.isFinite(feed) || (path == null ? feed != 0 : feed <= 0)
      || (retimingBudget != null && curve != null && retimingBudget.jointCount()
      != curve.jointCount)) {
      throw "Path publication needs scalar progress, exact geometry metadata and finite bounds";
    }
    this.path = path;
    this.curve = curve;
    this.distanceOffset = distanceOffset;
    this.feed = feed;
    this.opIndex = opIndex;
    this.shaped = shaped;
    this.blendTolerance = blendTolerance;
    this.retimingBudget = retimingBudget;
    this.authoredPolyline = authoredPolyline?.copy();
  }

  /** A free joint move has exact materialized geometry but no Cartesian
   * process-distance coordinate. Keep its operation/check ownership on restart.
   */
  public static function joint(durationNs:Int64,
      opIndex:Int, shaped:Bool, ?retimingBudget:RetimingErrorBudget):PathExecutionContext {
    final distance = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: durationNs,
      coefficients: [[0.0]]
    }]);
    try return PathExecutionContext(distance,
      {path: null, curve: null, distanceOffset: 0, feed: 0},
      {opIndex: opIndex, shaped: shaped, retimingBudget: retimingBudget});
    catch (error:Exception) {
      distance.dispose();
      throw error;
    }
  }

  /** Flatten the existing lag/clamp progress convention while its timing
   * producer is alive. Constant leading/final tails preserve the output clock.
   */
  public static function capture(timing:PathTimingSnapshot,
      window:PathCaptureWindow,
      geometry:PathExecutionGeometry,
      metadata:PathExecutionMetadata):PathExecutionContext {
    if (timing == null || window == null || Int64.compare(window.beginNs, window.endNs) >= 0
      || Int64.compare(window.lagNs, Int64.ofInt(0)) < 0) {
      throw "Path publication needs a positive output-clock interval";
    }
    final begin = Int64.sub(window.beginNs, window.lagNs);
    final end = Int64.sub(window.endNs, window.lagNs);
    final parts:Array<Trajectory> = [];
    function constant(duration:Int64, at:Int64):Void {
      if (Int64.compare(duration, Int64.ofInt(0)) <= 0) return;
      final value = timing.distancesAt([at])[0];
      parts.push(Trajectory.fromSegments([{
        timeFromStartNs: Int64.ofInt(0),
        durationNs: duration,
        coefficients: [[value]]
      }]));
    }
    try {
      if (Int64.compare(begin, timing.beginNs) < 0) {
        constant(Int64.sub(Int64.compare(end, timing.beginNs) < 0 ? end : timing.beginNs, begin),
          timing.beginNs);
      }
      final low = Int64.compare(begin, timing.beginNs) > 0 ? begin : timing.beginNs;
      final high = Int64.compare(end, timing.endNs) < 0 ? end : timing.endNs;
      if (Int64.compare(low, high) < 0) parts.push(timing.copyTrajectory(low, high));
      if (Int64.compare(end, timing.endNs) > 0) {
        constant(Int64.sub(end,
          Int64.compare(begin, timing.endNs) > 0 ? begin : timing.endNs),
          timing.endNs);
      }
      final flattened = Trajectory.concatenate(parts);
      for (part in parts) part.dispose();
      try return PathExecutionContext(flattened, geometry, metadata);
      catch (error:Exception) {
        flattened.dispose();
        throw error;
      }
    } catch (error:Exception) {
      for (part in parts) part.dispose();
      throw error;
    }
  }

  internal function attachCheckHistory(value:PlanCheckHistory):Void {
    live();
    if (checkHistory != null) throw "Path check history already attached";
    checkHistory = value;
  }
  public function checkerAt(plan:materia.motion.trajectory.ExecutionPlan, clock:Int64):Null<PlanCheck> {
    live();
    return checkHistory?.at(plan, clock);
  }
  public function copyDistance():Trajectory {
    live();
    return distance.sliceTicks(Int64.ofInt(0), distance.durationNanoseconds());
  }
  public function distanceAt(clockNs:Int64):Float {
    live();
    return distance.evaluate(Int64.toFloat(clockNs) * 1e-9).positions[0];
  }
  public function retain():ExecutionPlanContext {
    final copy = copyDistance();
    try {
      final result = PathExecutionContext(copy,
        {
          path: path,
          curve: curve,
          distanceOffset: distanceOffset,
          feed: feed,
          authoredPolyline: authoredPolyline,
          blendTolerance: blendTolerance
        },
        {
          opIndex: opIndex,
          shaped: shaped,
          retimingBudget: retimingBudget
        });
      result.checkHistory = checkHistory;
      return result;
    } catch (error:Exception) {
      copy.dispose();
      throw error;
    }
  }
  public function referencePolyline():Null<Array<Transform3>> {
    live();
    return authoredPolyline?.copy();
  }
  public function dispose():Void {
    if (!disposed) {
      disposed = true;
      distance.dispose();
    }
  }
  function live():Void {
    if (disposed) throw "Certified path context has been disposed";
  }
}

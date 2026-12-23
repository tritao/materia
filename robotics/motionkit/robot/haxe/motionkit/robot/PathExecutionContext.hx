package motionkit.robot;

import motionkit.path.PosePath;
import motionkit.planner.JointPathSamples;
import motionkit.planner.PathTimingSnapshot;
import motionkit.trajectory.ExecutionPlanContext;
import motionkit.trajectory.Trajectory;
import spatialkit.Transform3;
import std.Int64;

/** Flat progress metadata for one materialized publication. Geometry is owned
 * by ExecutionPlan, not reconstructed from the generating path on restart.
 * No previous plan, planner, generating limits or filter history is retained.
 */
class PathExecutionContext implements ExecutionPlanContext implements std.Disposable {
  final distance:Trajectory;
  public final path:Null<PosePath>;
  public final curve:Null<JointPathSamples>;
  public final distanceOffset:Float;
  public final feed:Float;
  public final opIndex:Int;
  public final blendTolerance:Float;
  public final shaped:Bool;
  /** Immutable reserved/consumed geometry allowance in each joint's own units. */
  public final retimingBudget:Null<RetimingErrorBudget>;
  final authoredPolyline:Null<Array<Transform3>>;
  var disposed = false;
  var checkHistory:Null<PlanCheckHistory>;

  /** Owns normalized distance coefficients on success only. */
  public function new(distance:Trajectory,
      path:Null<PosePath>,
      curve:Null<JointPathSamples>,
      distanceOffset:Float,
      feed:Float,
      opIndex:Int,
      shaped:Bool,
      ?authoredPolyline:Array<Transform3>,
      blendTolerance:Float = 0.0,
      ?retimingBudget:RetimingErrorBudget) {
    if (distance == null || distance.jointCount() != 1 || (path == null) != (curve == null)
      || !Math.isFinite(distanceOffset) || !Math.isFinite(feed) || (path == null ? feed != 0 : feed <= 0)
      || retimingBudget != null && curve != null && retimingBudget.jointCount()
      != curve.jointCount) throw "Path publication needs scalar progress, exact geometry metadata and finite bounds";
    this.distance = distance;
    this.path = path;
    this.curve = curve;
    this.distanceOffset = distanceOffset;
    this.feed = feed;
    this.opIndex = opIndex;
    this.shaped = shaped;
    this.retimingBudget = retimingBudget;
    this.authoredPolyline = authoredPolyline == null ? null : authoredPolyline.copy();
    this.blendTolerance = blendTolerance;
  }

  /** A free joint move has exact materialized geometry but no Cartesian
   * process-distance coordinate. Keep its operation/check ownership on restart.
   */
  public static function joint(durationNs:Int64,
      opIndex:Int, shaped:Bool, ?retimingBudget:RetimingErrorBudget):PathExecutionContext {
    var distance = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: durationNs,
      coefficients: [[0.0]]
    }]);
    try return new PathExecutionContext(distance, null, null, 0, 0, opIndex, shaped, null, 0, retimingBudget);
    catch (error:Exception) {
      distance.dispose();
      throw error;
    }
  }

  /** Flatten the existing lag/clamp progress convention while its timing
   * producer is alive. Constant leading/final tails preserve the output clock.
   */
  public static function capture(timing:PathTimingSnapshot,
      beginNs:Int64,
      endNs:Int64,
      lagNs:Int64,
      path:PosePath,
      curve:JointPathSamples,
      distanceOffset:Float,
      feed:Float,
      opIndex:Int,
      shaped:Bool,
      ?authoredPolyline:Array<Transform3>,
      blendTolerance:Float = 0.0,
      ?retimingBudget:RetimingErrorBudget):PathExecutionContext {
    if (timing == null || Int64.compare(beginNs, endNs) >= 0 || Int64.compare(lagNs,
      Int64.ofInt(0)) < 0) throw "Path publication needs a positive output-clock interval";
    var begin = Int64.sub(beginNs, lagNs), end = Int64.sub(endNs, lagNs);
    var parts:Array<Trajectory> = [];
    function constant(duration:Int64, at:Int64):Void {
      if (Int64.compare(duration, Int64.ofInt(0)) <= 0) return;
      var value = timing.distancesAt([at])[0];
      parts.push(Trajectory.fromSegments([{
        timeFromStartNs: Int64.ofInt(0),
        durationNs: duration,
        coefficients: [[value]]
      }]));
    }
    try {
      if (Int64.compare(begin, timing.beginNs) < 0)
        constant(Int64.sub(Int64.compare(end, timing.beginNs) < 0 ? end : timing.beginNs, begin),
          timing.beginNs);
      var low = Int64.compare(begin, timing.beginNs) > 0 ? begin : timing.beginNs;
      var high = Int64.compare(end, timing.endNs) < 0 ? end : timing.endNs;
      if (Int64.compare(low, high) < 0) parts.push(timing.copyTrajectory(low, high));
      if (Int64.compare(end, timing.endNs) > 0) constant(Int64.sub(end,
        Int64.compare(begin, timing.endNs) > 0 ? begin : timing.endNs),
        timing.endNs);
      var flattened = Trajectory.concatenate(parts);
      for (part in parts) part.dispose();
      try return new PathExecutionContext(flattened,
        path,
        curve,
        distanceOffset,
        feed,
        opIndex,
        shaped,
        authoredPolyline,
        blendTolerance,
        retimingBudget);
      catch (error:Exception) {
        flattened.dispose();
        throw error;
      }
    } catch (error:Exception) {
      for (part in parts) part.dispose();
      throw error;
    }
  }

  @:allow(motionkit.robot.PlanCertification) function attachCheckHistory(value:PlanCheckHistory):Void {
    live();
    if (checkHistory != null) throw "Path check history already attached";
    checkHistory = value;
  }
  public function checkerAt(plan:motionkit.trajectory.ExecutionPlan, clock:Int64):Null<PlanCheck> {
    live();
    return checkHistory == null ? null : checkHistory.at(plan, clock);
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
    var copy = copyDistance();
    try {
      var result = new PathExecutionContext(copy,
        path,
        curve,
        distanceOffset,
        feed,
        opIndex,
        shaped,
        authoredPolyline,
        blendTolerance,
        retimingBudget);
      result.checkHistory = checkHistory;
      return result;
    } catch (error:Exception) {
      copy.dispose();
      throw error;
    }
  }
  public function referencePolyline():Null<Array<Transform3>> {
    live();
    return authoredPolyline == null ? null : authoredPolyline.copy();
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

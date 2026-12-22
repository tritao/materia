package motionkit.planner;

import TrajectoryCore;

import MotionKitNative;
import motionkit.kinematics.AffineJointMap;
import motionkit.path.NativeJointPath;

/** Jerk-limited affine timing through the shared native preview and lowering owner. */
class AffinePathTiming implements StreamingPathTimingBackend {
  public function boundsJerk():Bool return true;
  public final loweringTolerance:Float;
  final jointTolerances:Null<Array<Float>>;
  final distanceShaper:Null<motionkit.trajectory.ShaperImpulses>;
  final shapingStageBudget:Int;
  final shapingRefinementPasses:Int;
  /** Without a solver map, the tolerance is independently in each joint's units.
      With a map it bounds Euclidean TCP interpolation error in metres. */
  public function new(loweringTolerance:Float = 1e-6,
      ?map:AffineJointMap,
      ?distanceShaper:motionkit.trajectory.ShaperImpulses,
      shapingStageBudget:Int = 8192,
      shapingRefinementPasses:Int = 8) {
    if (!Math.isFinite(loweringTolerance)
      || loweringTolerance <= 0) throw "Affine lowering tolerance must be finite and positive";
    this.loweringTolerance = loweringTolerance;
    if (shapingStageBudget <= 0 || shapingStageBudget > 8192) throw "Invalid scalar shaping stage budget";
    if (shapingRefinementPasses <= 0 || shapingRefinementPasses > 64) throw "Invalid scalar shaping refinement budget";
    this.distanceShaper = distanceShaper;
    this.shapingStageBudget = shapingStageBudget;
    this.shapingRefinementPasses = shapingRefinementPasses;
    if (map == null) jointTolerances = null;
    else {
      var inverse:Array<Float> = [], forward:Array<Float> = [];
      for (joint in 0...map.jointCount()) for (axis in 0...3) {
        inverse.push(map.columns[axis][joint]);
        forward.push(map.forwardRows[axis][joint]);
      }
      var budget = MotionKitNative.mk_affine_lowering_budgets(inverse,
        forward,
        loweringTolerance,
        loweringTolerance,
        map.jointCount());
      if (budget.status != TrajectoryCoreConstants.MK_OK) throw "Affine Cartesian lowering budget is not representable";
      jointTolerances = budget.out_tolerances;
    }
  }
  public function loweringJointTolerances(jointCount:Int):Array<Float> {
    if (jointCount <= 0 || (jointTolerances != null
      && jointCount < jointTolerances.length)) throw "Affine lowering budget does not match the path's joint count";
    // Appended virtual motor rows do not enter FK. Retain their independent
    // joint-space accuracy cap; physical rows use the proved Cartesian budget.
    return [for (joint in 0...jointCount) jointTolerances != null
      && joint < jointTolerances.length ? jointTolerances[joint] : loweringTolerance];
  }
  public function prepareStream(path:JointPathSamples,
      limits:PathTimingLimits,
      maxPendingWindows:Int,
      ?loweringTolerances:Array<Float>):PathTimingStream {
    if (path == null || limits == null || limits.maxJerk.length
      != path.jointCount) throw "Affine timing requires stated per-joint jerk limits and provenance";
    var native = new NativeJointPath(path);
    try {
      var tolerances = PathLoweringBudget.select(loweringJointTolerances(path.jointCount), loweringTolerances);
      var stream = native.prepareTimingStream(limits,
        tolerances,
        maxPendingWindows,
        MotionKitNativeConstants.MK_PATH_TIMING_AFFINE_JERK);
      if (distanceShaper != null) try stream.shapeDistance(distanceShaper, shapingStageBudget, shapingRefinementPasses);
      catch (error:Exception) {
        stream.dispose();
        throw error;
      }
      native.dispose();
      return stream;
    } catch (error:Exception) {
      native.dispose();
      throw error;
    }
  }
  public function time(path:JointPathSamples, limits:PathTimingLimits):TimedPath return prepareStream(path,
    limits,
    path.s.length - 1).drain();
}

package motionkit.planner;

import motionkit.path.NativeJointPath;

/** Reachability timing using the native TOPP-RA Seidel LP backend. */
class ToppraPathTiming implements StreamingPathTimingBackend {
  public function boundsJerk():Bool return false;
  public final loweringTolerance:Float;
  /**
    Paths timed in more than one window, and how many times their windows' boundary speeds had to be lowered before
    they could be timed (each lowering costs speed; three are a rest at every boundary). Diagnostics of this instance's
    plans, for a caller that times on one thread.
  **/
  public var windowedPaths(default, null):Int = 0;
  public var boundaryLowerings(default, null):Int = 0;

  public function new(?loweringTolerance:Float = 1e-6) {
    if (!Math.isFinite(loweringTolerance)
      || loweringTolerance <= 0.0) throw "TOPP-RA lowering tolerance must be finite and positive";
    this.loweringTolerance = loweringTolerance;
  }

  public function prepareStream(path:JointPathSamples,
      limits:PathTimingLimits,
      maxPendingWindows:Int,
      ?loweringTolerances:Array<Float>):PathTimingStream {
    validate(path, limits);
    var nativePath = new NativeJointPath(path);
    try {
      var stream = nativePath.prepareTimingStream(limits,
        PathLoweringBudget.select(loweringJointTolerances(path.jointCount), loweringTolerances),
        maxPendingWindows);
      stream.windowObserver = windows -> {
        if (windows > 1) windowedPaths++;
      };
      nativePath.dispose();
      return stream;
    } catch (error:Exception) {
      nativePath.dispose();
      throw error;
    }
  }

  public function loweringJointTolerances(jointCount:Int):Array<Float> {
    if (jointCount <= 0) throw "TOPP-RA lowering needs a positive joint count";
    return [for (_ in 0...jointCount) loweringTolerance];
  }

  static function validate(path:JointPathSamples, limits:PathTimingLimits):Void {
    if (path == null || limits == null) throw "TOPP-RA needs a path and limits";
    if (limits.maxVelocity.length != path.jointCount) throw "TOPP-RA joint-limit count does not match the path";
    if (limits.speedCaps.length != 0
      && limits.speedCaps.length != path.s.length - 1) throw "TOPP-RA needs one speed cap per path span";
  }

  /** Whole-path timing is the same stream drained to completion, retaining its exact distance laws. */
  public function time(path:JointPathSamples, limits:PathTimingLimits):TimedPath {
    return prepareStream(path, limits, path.s.length - 1).drain();
  }
}

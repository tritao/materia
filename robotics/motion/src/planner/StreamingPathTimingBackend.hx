package materia.motion.planner;

/** Timing candidates enter the same guarded preview/certification/publication owner. */
interface StreamingPathTimingBackend extends PathTimingBackend {
  function prepareStream(path:JointPathSamples,
      limits:PathTimingLimits,
      maxPendingWindows:Int,
      ?loweringTolerances:Array<Float>):PathTimingStream;
  /** Positive interpolation error in each joint's own units, matching native lowering. */
  function loweringJointTolerances(jointCount:Int):Array<Float>;
}

package materia.motion.planner;

interface PathTimingBackend {
  /** The final execution certificate must retain the caller's jerk claims. */
  function boundsJerk():Bool;
  /** Times q(s), lowers it, and retains the same distance-to-time law. */
  function time(path:JointPathSamples, limits:PathTimingLimits):TimedPath;
}

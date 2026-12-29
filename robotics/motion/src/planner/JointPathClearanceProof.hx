package materia.motion.planner;

/** Immutable evidence for a particular curve and a bounded lowering error. */
interface JointPathClearanceProof {
  function covers(path:JointPathSamples, tolerance:Array<Float>):Bool;
}

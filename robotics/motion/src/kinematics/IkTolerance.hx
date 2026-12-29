package materia.motion.kinematics;

/** Accuracy and deterministic numerical-solver policy for one IK request. */
class IkTolerance {

  public function new(public final position:Float = 1e-4,
      public final orientation:Float = 1e-3,
      public final maxIterations:Int = 100,
      public final damping:Float = 0.02,
      public final candidateSeparation:Float = 1e-3) {
    if (!Math.isFinite(position) || position <= 0.0) throw "IK position tolerance must be finite and positive";
    if (!Math.isFinite(orientation) || orientation <= 0.0) throw "IK orientation tolerance must be finite and positive";
    if (maxIterations <= 0) throw "IK iteration budget must be positive";
    if (!Math.isFinite(damping) || damping <= 0.0) throw "IK damping must be finite and positive";
    if (!Math.isFinite(candidateSeparation)
      || candidateSeparation <= 0.0) {
      throw "IK candidate separation must be finite and positive";
    }
  }
}

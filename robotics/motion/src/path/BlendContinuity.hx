package materia.motion.path;

/** Geometric continuity required at a moving process-path junction. */
enum BlendContinuity {
  /** Continuous velocity direction; acceleration may step, as in TOPP-RA. */
  Tangent;
  /** Continuous curvature, required by finite axis jerk at nonzero speed. */
  Curvature;
}

package materia.cad.parametric;

/** A feature failed while a document was being recomputed. */
class RecomputeError extends Exception {
  public final referenceState:Null<ReferenceState>;

  public function new(public final feature:FeatureId, public final cause:Exception) {
    var state:Null<ReferenceState> = null;
    final parametric = cause as? ParametricError;
    if (parametric != null) {
      state = parametric.referenceState;
    }
    referenceState = state;
    final stateSuffix = state == null ? "" : " [" + '$state' + "]";
    super("feature " + feature.toInt() + " failed" + stateSuffix + ": " + '$cause');
  }
}

/** Typed outcomes for non-throwing `Document.tryRecompute`. */
enum RecomputeOutcomeError {
  FeatureFailed(error:RecomputeError);
  Cancelled(error:EvaluationCancelled);
  InvalidDocument(error:ParametricError);
  ObserverFailed(error:Exception);
}

package cadkit.parametric;

import cadkit.parametric.FeatureId;

/** A feature failed while a document was being recomputed. */
class RecomputeError extends Exception {
  public final feature:FeatureId;
  public final cause:Exception;
  public final referenceState:Null<ReferenceState>;

  public function new(feature:FeatureId, cause:Exception) {
    this.feature = feature;
    this.cause = cause;
    var state:Null<ReferenceState> = null;
    if ((cause is ParametricError)) {
      var parametric = cast(cause, ParametricError);
      state = parametric.referenceState;
    }
    referenceState = state;
    var stateSuffix = state == null ? "" : " [" + '$state' + "]";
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

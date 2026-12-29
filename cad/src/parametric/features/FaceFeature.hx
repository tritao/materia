package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.TopologyResolver;
import std.collections.ReadonlyArray;

/** Extracts an owning face profile, persisting a fingerprint after first evaluation. */
class FaceFeature extends Feature {
  private var fingerprint:Null<TopologyFingerprint>;

  public function new(public final source:Feature, public final index:Int, ?savedFingerprint:TopologyFingerprint) {
    super();
    if (index < 0) throw ParametricError("face index must not be negative");
    fingerprint = savedFingerprint;
  }

  override public function serializationType():String {
    return "face";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final result = selectFace(context.shape(source));
    return EvaluationResult.fromShape(result);
  }

  /** The persisted profile key; null until an index-only feature is evaluated. */
  public function fingerprintData():Null<TopologyFingerprint> {
    return fingerprint;
  }

  private function selectFace(sourceShape:Shape):Shape {
    if (fingerprint == null) {
      final face = sourceShape.faces().at(index);
      defer face.close();
      final result = face.cloneShape();
      try fingerprint = TopologyFingerprint.capture(result) catch (error:Exception) {
        result.close();
        throw error;
      }
      return result;
    }

    final resolution = TopologyResolver.resolve(sourceShape, fingerprint, CadKit.ShapeKind.Face);
    if (resolution.state == ReferenceState.Ambiguous) throw ParametricError("face profile remap is ambiguous");
    if (resolution.state != ReferenceState.Resolved)
      throw ParametricError("face profile could not be remapped with sufficient confidence");
    return sourceShape.subshape(CadKit.ShapeKind.Face, resolution.index);
  }
}

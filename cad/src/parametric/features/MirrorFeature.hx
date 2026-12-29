package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Reflects a source across a plane, optionally retaining or fusing the source. */
class MirrorFeature extends Feature {
  public final planeNormal:Vector;
  public final mode:String;

  public function new(public final source:Feature, public final planeOrigin:Vector, planeNormal:Vector,
      mode:String = "copy") {
    super();
    final canonicalMode = switch PartFeatureSemantics.parseMirrorMode(mode) {
      case Ok(parsed): PartFeatureSemantics.mirrorModeToken(parsed);
      case Err(reason): throw ParametricError(reason);
    };
    this.planeNormal = planeNormal.normalized();
    this.mode = canonicalMode;
  }

  override public function serializationType():String {
    return "mirror";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final sourceShape = context.shape(source);
    final reflection = sourceShape.mirrorOperation(planeOrigin.native(), planeNormal.native());
    if (mode == "copy") return EvaluationResult.fromOperation(reflection);
    var reflected:Null<Shape> = null;
    try {
      // The reflected copy is told apart from the original by `m:` (plans/TOPOLOGICAL_NAMING.md).
      reflected = Shape.instance(reflection.resultShape(), "m");
      if (mode == "fuse") {
        final fused = sourceShape.fuseOperation(reflected);
        reflected.close();
        reflection.close();
        return EvaluationResult.fromOperation(fused);
      }
      final compound = Shape.compound([sourceShape, reflected]);
      reflected.close();
      reflection.close();
      return EvaluationResult.fromShape(compound);
    } catch (error:Exception) {
      reflected?.close();
      reflection.close();
      throw error;
    }
  }
}

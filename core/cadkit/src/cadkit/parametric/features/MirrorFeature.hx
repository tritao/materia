package cadkit.parametric.features;

import CadKit;
import cadkit.Shape;
import cadkit.ir.PartFeatureSemantics;
import cadkit.modeling.Vector;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Reflects a source across a plane, optionally retaining or fusing the source. */
class MirrorFeature extends Feature {
  public final source:Feature;
  public final planeOrigin:Vector;
  public final planeNormal:Vector;
  public final mode:String;

  public function new(source:Feature, planeOrigin:Vector, planeNormal:Vector, mode:String = "copy") {
    super();
    final canonicalMode = switch PartFeatureSemantics.parseMirrorMode(mode) {
      case Ok(parsed): PartFeatureSemantics.mirrorModeToken(parsed);
      case Err(reason): throw new ParametricError(reason);
    };
    this.source = source;
    this.planeOrigin = planeOrigin;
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
    var sourceShape = context.shape(source);
    var reflection = sourceShape.mirrorOperation(planeOrigin.native(), planeNormal.native());
    if (mode == "copy") return EvaluationResult.fromOperation(reflection);
    var reflected:Null<Shape> = null;
    try {
      // The reflected copy is told apart from the original by `m:` (plans/TOPOLOGICAL_NAMING.md).
      reflected = Shape.instance(reflection.resultShape(), "m");
      if (mode == "fuse") {
        var fused = sourceShape.fuseOperation(reflected);
        reflected.close();
        reflection.close();
        return EvaluationResult.fromOperation(fused);
      }
      var compound = Shape.compound([sourceShape, reflected]);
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

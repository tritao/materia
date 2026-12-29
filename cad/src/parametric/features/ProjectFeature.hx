package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import std.collections.ReadonlyArray;

/** Directional projection; the native projection API does not supply operation history. */
class ProjectFeature extends Feature {
  public var x:Parameter {
    get return parameter("project.x");
  }
  public var y:Parameter {
    get return parameter("project.y");
  }
  public var z:Parameter {
    get return parameter("project.z");
  }

  public function new(public final source:Feature, public final target:Feature, direction:Vector) {
    super();
    Parameter(this, "project.x", direction.x, Math.NEGATIVE_INFINITY);
    Parameter(this, "project.y", direction.y, Math.NEGATIVE_INFINITY);
    Parameter(this, "project.z", direction.z, Math.NEGATIVE_INFINITY);
  }

  override public function serializationType():String {
    return "project";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id, target.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source, target];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    return EvaluationResult.fromShape(Shape.fromOwnedHandle(CadKit.projectChecked(context.shape(source).borrowHandle(),
      context.shape(target).borrowHandle(),
      Vector(x.value, y.value, z.value).native())));
  }
}

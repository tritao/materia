package materia.cad.parametric.features;

import CadKit;
import materia.cad.Geometry;
import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.modeling.Model;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureGraphLowerer;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

class LoftFeature extends Feature {
  private final sections:Array<Feature>;

  /** `spine` is an open path from the first section to the last, which the solid follows. */
  public function new(sections:Array<Feature>, public final ruled:Bool = false,
      public final ?spine:ConstrainedSketchFeature) {
    super();
    if (spine != null && !spine.openPath) throw ParametricError("a loft's spine must be an open path");
    if (spine != null && ruled) throw ParametricError("a loft along a spine cannot be ruled");
    if (sections.length < 2) throw ParametricError("loft requires two or more sections");
    this.sections = sections.copy();
  }

  override public function serializationType():String {
    return "loft";
  }

  override public function dependencies():Array<FeatureId> {
    final ids:Array<FeatureId> = [];
    for (section in sections) ids.push(section.id);
    if (spine != null) ids.push(spine.id);
    return ids;
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return spine == null ? sections : sections.concat([spine]);
  }

  public function sectionFeatures():ReadonlyArray<Feature> {
    return sections;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final shapes:Array<Shape> = [];
    defer {
      for (shape in shapes) shape.close();
    }
    for (section in sections) shapes.push(WireFeature.singleWire(context.shape(section)));
    if (spine != null) {
      final path = FeatureGraphLowerer.pathFromSolved(spine.sketch(), spine.solvedForEvaluation(context),
        spine.workplaneForEvaluation(context), "spine");
      return EvaluationResult.fromOperation(Operation(CadKit.loftAlongOperationChecked(Model.refs(shapes),
        [for (point in path.points) Geometry.vec3(point.x, point.y, point.z)]),
        shapes));
    }
    return EvaluationResult.fromOperation(Operation(CadKit.loftOperationChecked(Model.refs(shapes), 1,
      ruled ? 1 : 0),
      shapes));
  }
}

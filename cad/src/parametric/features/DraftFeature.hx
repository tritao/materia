package materia.cad.parametric.features;

import materia.cad.Operation;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import std.collections.ReadonlyArray;

/** Taper a wall around its intersection with the plane pull · point = offset. */
class DraftFeature extends Feature {
  public final pull:Vector;
  public var offset:Parameter {
    get return parameter("draft.offset");
  }
  public var angle:Parameter {
    get return parameter("draft.angle");
  }

  public function new(public final source:Feature, public final selection:SelectionRecipe, pull:Vector, offset:Float,
      angle:Float) {
    super();
    if (selection.kind != "face" || selection.expectedCount != 1) throw ParametricError("Choose one wall to draft");
    this.pull = pull.normalized();
    Parameter(this, "draft.offset", offset, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "draft.angle", angle, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
  }

  override public function serializationType():String return "draft";
  override public function dependencies():Array<FeatureId> return [source.id];
  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final shape = context.shape(source);
    final faces = selection.resolve(shape);
    defer {
      for (face in faces) face.close();
    }
    if (shape.subshapeCount(CadKit.ShapeKind.Solid) != 1) throw ParametricError("Draft requires one solid");
    final solid = shape.subshape(CadKit.ShapeKind.Solid, 0);
    defer solid.close();
    return EvaluationResult.fromOperation(Operation(CadKit.draftOperationChecked(solid.borrowHandle(),
      faces[0].borrowHandle(), pull.native(), offset.value, angle.value), [shape]));
  }
}

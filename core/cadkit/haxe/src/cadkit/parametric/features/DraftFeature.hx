package cadkit.parametric.features;

import cadkit.Operation;
import cadkit.modeling.Vector;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;
import cadkit.parametric.SelectionRecipe;
import std.collections.ReadonlyArray;

/** Taper a wall around its intersection with the plane pull · point = offset. */
class DraftFeature extends Feature {
  public final source:Feature;
  public final selection:SelectionRecipe;
  public final pull:Vector;
  public var offset:Parameter {
    get return parameter("draft.offset");
  }
  public var angle:Parameter {
    get return parameter("draft.angle");
  }

  public function new(source:Feature, selection:SelectionRecipe, pull:Vector, offset:Float, angle:Float) {
    super();
    if (selection.kind != "face" || selection.expectedCount != 1) throw new ParametricError("Choose one wall to draft");
    this.source = source;
    this.selection = selection;
    this.pull = pull.normalized();
    new Parameter(this, "draft.offset", offset, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    new Parameter(this, "draft.angle", angle, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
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
    if (shape.subshapeCount(CadKit.ShapeKind.Solid) != 1) throw new ParametricError("Draft requires one solid");
    final solid = shape.subshape(CadKit.ShapeKind.Solid, 0);
    defer solid.close();
    return EvaluationResult.fromOperation(new Operation(CadKit.draftOperationChecked(solid.borrowHandle(),
      faces[0].borrowHandle(), pull.native(), offset.value, angle.value), [shape]));
  }
}

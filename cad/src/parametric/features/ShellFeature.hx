package materia.cad.parametric.features;

import CadKit;
import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.modeling.Model;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import std.collections.ReadonlyArray;

class ShellFeature extends Feature {
  public final thickness:Parameter;

  public function new(public final source:Feature, thickness:Float, public final selection:SelectionRecipe) {
    super();
    if (selection.kind != "face") throw ParametricError("shell requires a face selection");
    this.thickness = Parameter(this, "shell.thickness", thickness, Math.NEGATIVE_INFINITY, false,
      Math.POSITIVE_INFINITY, ParameterKind.Length);
  }

  override public function serializationType():String {
    return "shell";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var shape = context.shape(source);
    final faces = selection.resolve(shape);
    var solid:Null<Shape> = null;
    defer {
      solid?.close();
      for (face in faces) face.close();
    }
    if (shape.kind() != CadKit.ShapeKind.Solid) {
      if (shape.subshapeCount(CadKit.ShapeKind.Solid)
        != 1) {
        throw ParametricError("shell requires exactly one solid");
      }
      solid = shape.subshape(CadKit.ShapeKind.Solid, 0);
      shape = solid;
    }
    final result = EvaluationResult.fromOperation(Operation(CadKit.shellOperationChecked(shape.borrowHandle(),
      Model.refs(faces), thickness.value),
      [context.shape(source)]));
    return result;
  }
}

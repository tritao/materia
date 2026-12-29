package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Centered XY grid of independent copies. Count is fixed; spacing is editable.
 * Produces a compound, not a boolean union. Copies do not claim history across regenerations.
 */
class GridFeature extends Feature {
  public var spacingX:Parameter {
    get return parameter("grid.spacingX");
  }
  public var spacingY:Parameter {
    get return parameter("grid.spacingY");
  }

  public function new(public final source:Feature, public final columns:Int, public final rows:Int, spacingX:Float,
      spacingY:Float) {
    super();
    if (columns < 1 || rows < 1) throw ParametricError("grid counts must be positive");
    Parameter(this, "grid.spacingX", spacingX, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "grid.spacingY", spacingY, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
  }

  override public function serializationType():String {
    return "grid";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final copies:Array<Shape> = [];
    defer {
      for (copy in copies) copy.close();
    }
    for (row in 0...rows) {
      for (column in 0...columns) {
        copies.push(Shape.instance(context.shape(source)
          .translate(Vector((column - (columns - 1) / 2) * spacingX.value,
          (row - (rows - 1) / 2) * spacingY.value).native()),
          "i" + column + "." + row));
      }
    }
    final result = EvaluationResult.fromShape(Shape.compound(copies));
    return result;
  }
}

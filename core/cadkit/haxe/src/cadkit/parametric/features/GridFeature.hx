package cadkit.parametric.features;

import CadKit;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Centered XY grid of independent copies. Count is fixed; spacing is editable.
 * Produces a compound, not a boolean union. Copies do not claim history across regenerations.
 */
class GridFeature extends Feature {
  public final source:Feature;
  public final columns:Int;
  public final rows:Int;
  public var spacingX:Parameter {
    get return parameter("grid.spacingX");
  }
  public var spacingY:Parameter {
    get return parameter("grid.spacingY");
  }

  public function new(source:Feature, columns:Int, rows:Int, spacingX:Float, spacingY:Float) {
    super();
    if (columns < 1 || rows < 1) throw new ParametricError("grid counts must be positive");
    this.source = source;
    this.columns = columns;
    this.rows = rows;
    new Parameter(this, "grid.spacingX", spacingX, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "grid.spacingY", spacingY, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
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
    var copies:Array<Shape> = [];
    defer {
      for (copy in copies) copy.close();
    }
    for (row in 0...rows) {
      for (column in 0...columns) {
        copies.push(Shape.instance(context.shape(source)
          .translate(new Vector((column - (columns - 1) / 2) * spacingX.value,
          (row - (rows - 1) / 2) * spacingY.value).native()),
          "i" + column + "." + row));
      }
    }
    var result = EvaluationResult.fromShape(Shape.compound(copies));
    return result;
  }
}

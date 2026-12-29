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

/** Centered copies along one arbitrary direction and an optional second axis. */
class LinearPatternFeature extends Feature {
  public final direction:Vector;
  public final secondDirection:Null<Vector>;
  public var count:Parameter {
    get return parameter("linear.count");
  }
  public var spacing:Parameter {
    get return parameter("linear.spacing");
  }
  public var secondCount:Parameter {
    get return parameter("linear.secondCount");
  }
  public var secondSpacing:Parameter {
    get return parameter("linear.secondSpacing");
  }

  public function new(public final source:Feature,
      countValue:Float,
      spacingValue:Float,
      direction:Vector,
      secondCountValue:Float = 1,
      secondSpacingValue:Float = 1,
      ?secondDirection:Vector) {
    super();
    this.direction = normalizedDirection(direction, "linear pattern direction");
    this.secondDirection = secondDirection == null ? null : normalizedDirection(secondDirection,
      "linear pattern second direction");
    if (this.secondDirection == null && secondCountValue
      != 1) {
      throw ParametricError("linear pattern needs a second direction when its second count exceeds one");
    }
    if (this.secondDirection != null && Math.abs(this.direction.dot(this.secondDirection))
      > 1 - 1e-10) {
      throw ParametricError("linear pattern directions must not be parallel");
    }
    Parameter(this, "linear.count", countValue, 0, true, 10000, ParameterKind.Count);
    Parameter(this, "linear.spacing", spacingValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "linear.secondCount", secondCountValue, 0, true, 10000, ParameterKind.Count);
    Parameter(this,
      "linear.secondSpacing",
      secondSpacingValue,
      0,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
  }

  override public function serializationType():String {
    return "linear-pattern";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final copies:Array<Shape> = [];
    final firstCount = count.value.toInt();
    final otherCount = secondCount.value.toInt();
    final otherDirection:Vector = secondDirection ?? Vector();
    defer {
      for (copy in copies) copy.close();
    }
    for (other in 0...otherCount) {
      final secondOffset = (other - (otherCount - 1) / 2) * secondSpacing.value;
      for (index in 0...firstCount) {
        final firstOffset = (index - (firstCount - 1) / 2) * spacing.value;
        final translation = direction.scale(firstOffset).add(otherDirection.scale(secondOffset));
        copies.push(Shape.instance(context.shape(source).translate(translation.native()),
          otherCount > 1 ? "i" + index + "." + other : "i" + index));
      }
    }
    final result = EvaluationResult.fromShape(Shape.compound(copies));
    return result;
  }

  private static function normalizedDirection(value:Vector, label:String):Vector {
    if (value == null || value.length() <= 1e-12) throw ParametricError(label + " must be finite and nonzero");
    return value.normalized();
  }
}

package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Axis;
import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Axis frame, orientation flag, and optional start angle for `PolarPatternFeature`. */
typedef PolarAxisSpec = {
  origin:Vector,
  direction:Vector,
  radialDirection:Vector,
  ?orientInstances:Bool,
  ?startAngle:Float
}

/** Copies a source around an arbitrary axis without duplicating full-circle endpoints. */
class PolarPatternFeature extends Feature {
  public final axisOrigin:Vector;
  public final axisDirection:Vector;
  public final radialDirection:Vector;
  public final orientInstances:Bool;
  public var count:Parameter {
    get return parameter("polar.count");
  }
  public var radius:Parameter {
    get return parameter("polar.radius");
  }
  public var startAngle:Parameter {
    get return parameter("polar.startAngle");
  }
  public var angularSpan:Parameter {
    get return parameter("polar.angularSpan");
  }

  public function new(public final source:Feature,
      countValue:Float,
      radiusValue:Float,
      angularSpanValue:Float,
      axis:PolarAxisSpec) {
    super();
    this.axisOrigin = axis.origin;
    this.axisDirection = normalized(axis.direction, "polar pattern axis");
    final projected =
      axis.radialDirection.subtract(this.axisDirection.scale(axis.radialDirection.dot(this.axisDirection)));
    this.radialDirection = normalized(projected, "polar pattern radial direction");
    this.orientInstances = axis.orientInstances ?? true;
    Parameter(this, "polar.count", countValue, 0, true, 10000, ParameterKind.Count);
    // Minimums are exclusive: a radius of 0, which turns the source about the axis where it stands, must pass.
    Parameter(this, "polar.radius", radiusValue, -1e-12, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "polar.startAngle", axis.startAngle ?? 0.0, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
    Parameter(this, "polar.angularSpan", angularSpanValue, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
  }

  override public function serializationType():String {
    return "polar-pattern";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final copies:Array<Shape> = [];
    final instanceCount = count.value.toInt();
    final span = angularSpan.value;
    final fullCircle = Math.abs(Math.abs(span) - 2 * Math.PI) < 1e-10;
    final divisor = if (fullCircle) instanceCount else if (instanceCount > 1) instanceCount - 1 else 1;
    final axis = Axis(axisOrigin, axisDirection);
    defer {
      for (copy in copies) copy.close();
    }
    for (index in 0...instanceCount) {
      final angle = startAngle.value + span * index / divisor;
      final rotatedRadial = rotateVector(radialDirection, axisDirection, angle).scale(radius.value);
      var placement = Location.translation(rotatedRadial);
      if (orientInstances) placement = placement.compose(Location.rotation(axis, angle));
      copies.push(Shape.instance(placement.apply(context.shape(source)), "i" + index));
    }
    final result = EvaluationResult.fromShape(Shape.compound(copies));
    return result;
  }

  private static function normalized(value:Vector, label:String):Vector {
    if (value == null || value.length() <= 1e-12) throw ParametricError(label + " must be finite and nonzero");
    return value.normalized();
  }

  private static function rotateVector(value:Vector, axis:Vector, angle:Float):Vector {
    return value.scale(Math.cos(angle)).add(axis.cross(value).scale(Math.sin(angle))).add(axis.scale(axis.dot(value)
      * (1 - Math.cos(angle))));
  }
}

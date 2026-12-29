package materia.cad.parametric.features;

import materia.cad.Shape;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;

/**
 * A cylinder on an axis line between two stations along it: radius, `from` and `to` are length parameters; the axis (a point
 * and a direction) is exact. Bores, bosses and hole tools along any direction are one feature.
 */
class CylinderAlongFeature extends Feature {
  public final axis:Vector;
  public var radius:Parameter {
    get return parameter("cylinder.radius");
  }
  public var from:Parameter {
    get return parameter("cylinder.from");
  }
  public var to:Parameter {
    get return parameter("cylinder.to");
  }

  public function new(public final origin:Vector, axis:Vector, radius:Float, from:Float, to:Float) {
    super();
    if (axis.length() < 1e-12) throw ParametricError("cylinder axis must not be zero");
    this.axis = axis.normalized();
    Parameter(this, "cylinder.radius", radius, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "cylinder.from", from, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "cylinder.to", to, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
  }

  /** A cylinder up +Z from the origin to `height`. */
  public static function upZ(radius:Float,
      height:Float):CylinderAlongFeature return CylinderAlongFeature(Vector(), Vector.Z(), radius, 0, height);

  override public function serializationType():String return "cylinder-along";

  /** A unit vector perpendicular to the axis, fixed by the axis alone so the frame is reproducible. */
  public function crossAxis():Vector {
    final helper = Math.abs(axis.z) < 0.9 ? Vector.Z() : Vector.X();
    return helper.subtract(axis.scale(helper.dot(axis))).normalized();
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final length = to.value - from.value;
    if (!(radius.value > 0 && length > 0))
      throw ParametricError('cylinder needs a positive radius and to > from: r ${radius.value}, $length');
    final cylinder = Shape.cylinder(radius.value, length);
    defer cylinder.close();
    final start = origin.add(axis.scale(from.value));
    final placed = Location(Plane(start, crossAxis(), axis)).apply(cylinder);
    return EvaluationResult.fromShape(placed);
  }
}

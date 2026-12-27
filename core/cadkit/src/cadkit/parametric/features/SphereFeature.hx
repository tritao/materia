package cadkit.parametric.features;

import cadkit.Shape;
import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;

/**
 * A sphere about an exact centre; its radius is a length parameter. The surface is the kernel's analytic sphere (poles on
 * Z), which booleans against cylinders and planes meeting it tangentially handle far better than a revolved arc.
 */
class SphereFeature extends Feature {
  public final radius:Parameter;

  public function new(public final centre:Vector, radius:Float) {
    super();
    this.radius = Parameter(this, "sphere.radius", radius, 0.0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
  }

  override public function serializationType():String return "sphere";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    if (!(radius.value > 0)) throw ParametricError('a sphere needs a positive radius: ${radius.value}');
    final sphere = Shape.sphere(radius.value);
    defer sphere.close();
    final placed = Location(Plane(centre, Vector.X(), Vector.Z())).apply(sphere);
    return EvaluationResult.fromShape(placed);
  }
}

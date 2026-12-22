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
  public final centre:Vector;
  public final radius:Parameter;

  public function new(centre:Vector, radius:Float) {
    super();
    this.centre = centre;
    this.radius = new Parameter(this, "sphere.radius", radius, 0.0, false, 1e300, ParameterKind.Length);
  }

  override public function serializationType():String return "sphere";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    if (!(radius.value > 0)) throw new ParametricError('a sphere needs a positive radius: ${radius.value}');
    var sphere = Shape.sphere(radius.value);
    try {
      var placed = new Location(new Plane(centre, Vector.X(), Vector.Z())).apply(sphere);
      sphere.close();
      return EvaluationResult.fromShape(placed);
    } catch (error:Exception) {
      sphere.close();
      throw error;
    }
  }
}

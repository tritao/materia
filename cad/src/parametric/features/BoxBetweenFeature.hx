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

/** An axis-aligned box between two corners, each extent a length parameter (bindable to named dimensions). */
class BoxBetweenFeature extends Feature {
  public var x0:Parameter {
    get return parameter("box.x0");
  }
  public var x1:Parameter {
    get return parameter("box.x1");
  }
  public var y0:Parameter {
    get return parameter("box.y0");
  }
  public var y1:Parameter {
    get return parameter("box.y1");
  }
  public var z0:Parameter {
    get return parameter("box.z0");
  }
  public var z1:Parameter {
    get return parameter("box.z1");
  }

  public function new(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float) {
    super();
    extent("box.x0", x0);
    extent("box.x1", x1);
    extent("box.y0", y0);
    extent("box.y1", y1);
    extent("box.z0", z0);
    extent("box.z1", z1);
  }

  function extent(name:String, value:Float):Parameter return Parameter(this, name, value, Math.NEGATIVE_INFINITY,
    false, Math.POSITIVE_INFINITY,
    ParameterKind.Length);

  override public function serializationType():String return "box-between";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final dx = x1.value - x0.value;
    final dy = y1.value - y0.value;
    final dz = z1.value - z0.value;
    if (!(dx > 0 && dy > 0 && dz > 0))
      throw ParametricError('box needs each upper bound above its lower: $dx x $dy x $dz');
    final box = Shape.box(dx, dy, dz);
    defer box.close();
    final placed = Location(Plane(Vector(x0.value, y0.value, z0.value), Vector.X(), Vector.Z())).apply(box);
    return EvaluationResult.fromShape(placed);
  }
}

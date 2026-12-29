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
 * An axis-aligned block by its sizes, placed against the origin: on each axis it starts at the origin (`min`), is centred on
 * it (`centre`) or ends at it (`max`). A plate centred in x and y on its own frame, resting on z = 0, is
 * `block(length, width, thickness)` with the default alignment; the sizes are length parameters.
 */
class BlockFeature extends Feature {
  static function __init__():Void materia.cad.parametric.CadKitFeatureTypes.register();

  public static inline final MIN = "min";
  public static inline final CENTRE = "centre";
  public static inline final MAX = "max";

  public var x:Parameter {
    get return parameter("block.x");
  }
  public var y:Parameter {
    get return parameter("block.y");
  }
  public var z:Parameter {
    get return parameter("block.z");
  }
  public final align:Array<String>;

  public function new(x:Float, y:Float, z:Float, ?align:Array<String>) {
    super();
    this.align = align?.copy() ?? [CENTRE, CENTRE, MIN];
    if (this.align.length != 3) throw ParametricError("a block needs one alignment per axis");
    for (a in this.align) {
      if (a != MIN && a != CENTRE
        && a != MAX) {
        throw ParametricError("unknown block alignment: " + a);
      }
    }
    Parameter(this, "block.x", x, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "block.y", y, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "block.z", z, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
  }

  /** A block from the origin to (`x`, `y`, `z`): every axis starts at the origin. */
  public static function corner(x:Float, y:Float, z:Float):BlockFeature return BlockFeature(x, y, z,
    [MIN, MIN, MIN]);

  override public function serializationType():String return "block";

  static function start(size:Float,
      align:String):Float return if (align == MIN) 0 else if (align == CENTRE) -size / 2 else -size;

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    if (!(x.value > 0 && y.value > 0 && z.value > 0))
      throw ParametricError('block needs positive sizes: ${x.value} x ${y.value} x ${z.value}');
    final box = Shape.box(x.value, y.value, z.value);
    defer box.close();
    final corner = Vector(start(x.value, align[0]), start(y.value, align[1]), start(z.value, align[2]));
    final placed = Location(Plane(corner, Vector.X(), Vector.Z())).apply(box);
    return EvaluationResult.fromShape(placed);
  }
}

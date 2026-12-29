package materia.cad.sketch.edit;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.spatial.LengthUnit;

/**
  Where a sketch is in the scene: sketch coordinates, in the sketch's unit,
  to the part's millimetres through the sketch plane, then to world metres through the part's placement
  (a rotation quaternion and a translation). Drawing, picking, snapping and the grid all go through this
  one object, so none of them can disagree about units or about where the part is.
 */
class SketchSpace {
  /** Millimetres per sketch unit. */
  public final millimetresPerUnit:Float;
  /** The part's rotation as x, y, z, w; identity by default. */
  private final rotation:Array<Float>;
  private final translation:Vector;

  public function new(public final plane:Plane, units:String = "mm", ?translation:Vector, ?rotation:Array<Float>) {
    final factor = LengthUnit.tryMillimetresPerUnit(units);
    if (factor == null)
      throw "unsupported sketch length unit: " + units;
    this.millimetresPerUnit = factor;
    this.translation = translation ?? Vector();
    this.rotation = rotation == null ? [0.0, 0.0, 0.0, 1.0] : normalize(rotation);
  }

  /** World metres of the sketch point (x, y). */
  public function toWorld(x:Float, y:Float):Vector {
    final part = plane.toWorld(Vector(x * millimetresPerUnit, y * millimetresPerUnit, 0));
    return rotate(rotation, part.scale(LengthUnit.METRES_PER_MM)).add(translation);
  }

  /** The sketch plane's unit normal in the world. */
  public function worldNormal():Vector
    return rotate(rotation, plane.normal);

  /** The sketch coordinates of a world point, and its distance from the sketch plane in world metres. */
  public function toLocal(world:Vector):{x:Float, y:Float, offset:Float} {
    final part = rotate(inverse(rotation), world.subtract(translation)).scale(LengthUnit.MM_PER_METRE);
    final local = plane.toLocal(part);
    return {
      x: local.x / millimetresPerUnit,
      y: local.y / millimetresPerUnit,
      offset: LengthUnit.mmToMetres(local.z)
    };
  }

  /** Where a world ray meets the sketch plane, in sketch coordinates, or null when it is parallel or points away. */
  public function rayToLocal(origin:Vector, direction:Vector):Null<{x:Float, y:Float}> {
    final normal = rotate(rotation, plane.normal);
    final denominator = normal.dot(direction);
    if (Math.abs(denominator) < 1e-9)
      return null;
    final distance = toWorld(0, 0).subtract(origin).dot(normal) / denominator;
    if (distance < 0)
      return null;
    final hit = toLocal(origin.add(direction.scale(distance)));
    return {x: hit.x, y: hit.y};
  }

  /** Sketch units across one world metre: converts a size measured in the scene (a pixel's footprint) into one in the sketch. */
  public function unitsPerMetre():Float
    return 1.0 / (LengthUnit.METRES_PER_MM * millimetresPerUnit);

  private static function normalize(q:Array<Float>):Array<Float> {
    final length = Math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    if (length < 1e-12)
      throw "a rotation needs a nonzero quaternion";
    return [q[0] / length, q[1] / length, q[2] / length, q[3] / length];
  }

  private static function inverse(q:Array<Float>):Array<Float>
    return [-q[0], -q[1], -q[2], q[3]];

  private static function rotate(q:Array<Float>, v:Vector):Vector {
    final tx = 2 * (q[1] * v.z - q[2] * v.y);
    final ty = 2 * (q[2] * v.x - q[0] * v.z);
    final tz = 2 * (q[0] * v.y - q[1] * v.x);
    return Vector(v.x + q[3] * tx + q[1] * tz - q[2] * ty, v.y + q[3] * ty + q[2] * tx - q[0] * tz,
      v.z + q[3] * tz + q[0] * ty - q[1] * tx);
  }
}

package cadkit.sketch.edit;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.units.LengthUnits;

/**
	Where a sketch is in the scene: sketch coordinates, in the sketch's unit,
	to the part's millimetres through the sketch plane, then to world metres through the part's placement
	(a rotation quaternion and a translation). Drawing, picking, snapping and the grid all go through this
	one object, so none of them can disagree about units or about where the part is.
*/
class SketchSpace {
  /** World metres per part millimetre: CAD meshes are scaled this way when they enter the scene. */
  public static inline var METRES_PER_MILLIMETRE:Float = 0.001;

  public final plane:Plane;
  /** Millimetres per sketch unit. */
  public final millimetresPerUnit:Float;
  /** The part's rotation as x, y, z, w; identity by default. */
  private final rotation:Array<Float>;
  private final translation:Vector;

  public function new(plane:Plane, units:String = "mm", ?translation:Vector, ?rotation:Array<Float>) {
    var factor = LengthUnits.factorToMillimetres(units);
    if (factor == null)
      throw "unsupported sketch length unit: " + units;
    this.plane = plane;
    this.millimetresPerUnit = factor;
    this.translation = translation == null ? new Vector() : translation;
    this.rotation = rotation == null ? [0.0, 0.0, 0.0, 1.0] : normalize(rotation);
  }

  /** World metres of the sketch point (x, y). */
  public function toWorld(x:Float, y:Float):Vector {
    var part = plane.toWorld(new Vector(x * millimetresPerUnit, y * millimetresPerUnit, 0));
    return rotate(rotation, part.scale(METRES_PER_MILLIMETRE)).add(translation);
  }

  /** The sketch plane's unit normal in the world. */
  public function worldNormal():Vector
    return rotate(rotation, plane.normal);

  /** The sketch coordinates of a world point, and its distance from the sketch plane in world metres. */
  public function toLocal(world:Vector):{x:Float, y:Float, offset:Float} {
    var part = rotate(inverse(rotation), world.subtract(translation)).scale(1.0 / METRES_PER_MILLIMETRE);
    var local = plane.toLocal(part);
    return {x: local.x / millimetresPerUnit, y: local.y / millimetresPerUnit, offset: local.z * METRES_PER_MILLIMETRE};
  }

  /** Where a world ray meets the sketch plane, in sketch coordinates, or null when it is parallel or points away. */
  public function rayToLocal(origin:Vector, direction:Vector):Null<{x:Float, y:Float}> {
    var normal = rotate(rotation, plane.normal);
    var denominator = normal.dot(direction);
    if (Math.abs(denominator) < 1e-9)
      return null;
    var distance = toWorld(0, 0).subtract(origin).dot(normal) / denominator;
    if (distance < 0)
      return null;
    var hit = toLocal(origin.add(direction.scale(distance)));
    return {x: hit.x, y: hit.y};
  }

  /** Sketch units across one world metre: converts a size measured in the scene (a pixel's footprint) into one in the sketch. */
  public function unitsPerMetre():Float
    return 1.0 / (METRES_PER_MILLIMETRE * millimetresPerUnit);

  private static function normalize(q:Array<Float>):Array<Float> {
    var length = Math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    if (length < 1e-12)
      throw "a rotation needs a nonzero quaternion";
    return [q[0] / length, q[1] / length, q[2] / length, q[3] / length];
  }

  private static function inverse(q:Array<Float>):Array<Float>
    return [-q[0], -q[1], -q[2], q[3]];

  private static function rotate(q:Array<Float>, v:Vector):Vector {
    var tx = 2 * (q[1] * v.z - q[2] * v.y), ty = 2 * (q[2] * v.x - q[0] * v.z), tz = 2 * (q[0] * v.y - q[1] * v.x);
    return new Vector(v.x + q[3] * tx + q[1] * tz - q[2] * ty, v.y + q[3] * ty + q[2] * tx - q[0] * tz,
      v.z + q[3] * tz + q[0] * ty - q[1] * tx);
  }
}

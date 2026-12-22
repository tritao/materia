package bimkit;

import materia.hxd.MateriaUnits;
import std.expression.Context;
import std.expression.Value;

/** Dimensional unit context for CAD and BIM HXD documents (canonical mm and rad), backed by `MateriaUnits`. */
class BimHxdUnits {
  public static inline var LENGTH_DIMENSION:String = MateriaUnits.LENGTH_DIMENSION;
  public static inline var ANGLE_DIMENSION:String = MateriaUnits.ANGLE_DIMENSION;

  /** Build a fresh expression context matching CadKit's canonical mm and rad units. */
  public static function cadContext():Context return MateriaUnits.cadContext();

  /** Construct a length quantity value in canonical millimetres. */
  public static inline function length(mm:Float):Value return MateriaUnits.lengthMm(mm);

  /** Construct an angle quantity value in canonical radians. */
  public static inline function angle(rad:Float):Value return MateriaUnits.angle(rad);
}

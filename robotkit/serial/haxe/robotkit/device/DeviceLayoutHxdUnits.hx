package robotkit.device;

import materia.hxd.MateriaUnits;
import std.expression.Context;
import std.expression.Value;

/** Dimensional SI unit context for RobotKit device layout HXD documents, backed by `MateriaUnits`. */
class DeviceLayoutHxdUnits {
  public static inline var LENGTH_DIMENSION:String = MateriaUnits.LENGTH_DIMENSION;
  public static inline var ANGLE_DIMENSION:String = MateriaUnits.ANGLE_DIMENSION;
  public static inline var TIME_DIMENSION:String = MateriaUnits.TIME_DIMENSION;
  public static inline var FREQUENCY_DIMENSION:String = MateriaUnits.FREQUENCY_DIMENSION;

  /** Build a fresh SI expression context (canonical m, rad, s, Hz). */
  public static function siContext():Context return MateriaUnits.siContext();

  /** Construct a length quantity in canonical metres. */
  public static inline function length(metres:Float):Value return MateriaUnits.lengthM(metres);

  /** Construct an angle quantity in canonical radians. */
  public static inline function angle(radians:Float):Value return MateriaUnits.angle(radians);

  /** Construct a time quantity in canonical seconds. */
  public static inline function time(seconds:Float):Value return MateriaUnits.time(seconds);

  /** Construct a frequency quantity in canonical hertz. */
  public static inline function frequency(hz:Float):Value return MateriaUnits.frequency(hz);
}

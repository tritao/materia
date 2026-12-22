package robotkit.policy;

import materia.hxd.MateriaUnits;
import std.expression.Context;
import std.expression.Value;

/** Dimensional SI unit context for RobotKit policy HXD documents, backed by `MateriaUnits`. */
class PolicyHxdUnits {
  public static inline var TIME_DIMENSION:String = MateriaUnits.TIME_DIMENSION;
  public static inline var FREQUENCY_DIMENSION:String = MateriaUnits.FREQUENCY_DIMENSION;
  public static inline var LENGTH_DIMENSION:String = MateriaUnits.LENGTH_DIMENSION;
  public static inline var ANGLE_DIMENSION:String = MateriaUnits.ANGLE_DIMENSION;
  public static inline var STIFFNESS_DIMENSION:String = MateriaUnits.STIFFNESS_DIMENSION;
  public static inline var DAMPING_DIMENSION:String = MateriaUnits.DAMPING_DIMENSION;
  public static inline var LINEAR_VELOCITY_DIMENSION:String = MateriaUnits.LINEAR_VELOCITY_DIMENSION;
  public static inline var ANGULAR_VELOCITY_DIMENSION:String = MateriaUnits.ANGULAR_VELOCITY_DIMENSION;
  public static inline var LINEAR_ACCELERATION_DIMENSION:String = MateriaUnits.LINEAR_ACCELERATION_DIMENSION;
  public static inline var ANGULAR_ACCELERATION_DIMENSION:String = MateriaUnits.ANGULAR_ACCELERATION_DIMENSION;

  /** Build a fresh SI expression context (canonical s, Hz, m, rad, Nm/rad, Nms/rad, m/s, rad/s, m/s^2, rad/s^2). */
  public static function siContext():Context return MateriaUnits.siContext();

  /** Construct a time quantity in canonical seconds. */
  public static inline function time(seconds:Float):Value return MateriaUnits.time(seconds);

  /** Construct a frequency quantity in canonical hertz. */
  public static inline function frequency(hz:Float):Value return MateriaUnits.frequency(hz);

  /** Construct a length quantity in canonical metres. */
  public static inline function length(metres:Float):Value return MateriaUnits.lengthM(metres);

  /** Construct an angle quantity in canonical radians. */
  public static inline function angle(radians:Float):Value return MateriaUnits.angle(radians);

  /** Construct a stiffness quantity in canonical Nm/rad. */
  public static inline function stiffness(nmPerRad:Float):Value return MateriaUnits.stiffness(nmPerRad);

  /** Construct a damping quantity in canonical Nms/rad. */
  public static inline function damping(nmsPerRad:Float):Value return MateriaUnits.damping(nmsPerRad);

  /** Construct a linear velocity quantity in canonical m/s. */
  public static inline function linearVelocity(mPerS:Float):Value return MateriaUnits.linearVelocity(mPerS);

  /** Construct an angular velocity quantity in canonical rad/s. */
  public static inline function angularVelocity(radPerS:Float):Value return MateriaUnits.angularVelocity(radPerS);

  /** Construct a linear acceleration quantity in canonical m/s^2. */
  public static inline function linearAcceleration(mPerS2:Float):Value return MateriaUnits.linearAcceleration(mPerS2);

  /** Construct an angular acceleration quantity in canonical rad/s^2. */
  public static inline function angularAcceleration(radPerS2:Float):Value return MateriaUnits.angularAcceleration(radPerS2);
}

package robotkit.device;

import std.expression.Context;
import std.expression.Value;

/** Dimensional SI unit context for RobotKit device layout HXD documents. */
class DeviceLayoutHxdUnits {
  public static inline var LENGTH_DIMENSION:String = "length";
  public static inline var ANGLE_DIMENSION:String = "angle";
  public static inline var TIME_DIMENSION:String = "time";
  public static inline var FREQUENCY_DIMENSION:String = "frequency";

  /** Build a fresh SI expression context (canonical m, rad, s, Hz). */
  public static function siContext():Context {
    final context = new Context();

    // Length (canonical metres, matching SI prismatic leader coordinates)
    context.units.set("m", {factor: 1.0, dimension: LENGTH_DIMENSION});
    context.units.set("cm", {factor: 0.01, dimension: LENGTH_DIMENSION});
    context.units.set("mm", {factor: 0.001, dimension: LENGTH_DIMENSION});
    context.units.set("um", {factor: 1e-6, dimension: LENGTH_DIMENSION});
    context.units.set("in", {factor: 0.0254, dimension: LENGTH_DIMENSION});

    // Angle (canonical radians, matching SI revolute leader coordinates)
    context.units.set("rad", {factor: 1.0, dimension: ANGLE_DIMENSION});
    context.units.set("mrad", {factor: 0.001, dimension: ANGLE_DIMENSION});
    context.units.set("deg", {factor: Math.PI / 180.0, dimension: ANGLE_DIMENSION});

    // Time (canonical seconds)
    context.units.set("s", {factor: 1.0, dimension: TIME_DIMENSION});
    context.units.set("ms", {factor: 1e-3, dimension: TIME_DIMENSION});
    context.units.set("us", {factor: 1e-6, dimension: TIME_DIMENSION});

    // Frequency (canonical hertz)
    context.units.set("Hz", {factor: 1.0, dimension: FREQUENCY_DIMENSION});
    context.units.set("kHz", {factor: 1000.0, dimension: FREQUENCY_DIMENSION});
    context.units.set("MHz", {factor: 1e6, dimension: FREQUENCY_DIMENSION});

    return context;
  }

  /** Construct a length quantity in canonical metres. */
  public static inline function length(metres:Float):Value return Value.Number(metres, LENGTH_DIMENSION);

  /** Construct an angle quantity in canonical radians. */
  public static inline function angle(radians:Float):Value return Value.Number(radians, ANGLE_DIMENSION);

  /** Construct a time quantity in canonical seconds. */
  public static inline function time(seconds:Float):Value return Value.Number(seconds, TIME_DIMENSION);

  /** Construct a frequency quantity in canonical hertz. */
  public static inline function frequency(hz:Float):Value return Value.Number(hz, FREQUENCY_DIMENSION);
}

package bimkit;

import std.expression.Context;
import std.expression.Value;

/** Dimensional unit context for CAD and BIM HXD documents (canonical mm and rad). */
class BimHxdUnits {
  public static inline var LENGTH_DIMENSION:String = "length";
  public static inline var ANGLE_DIMENSION:String = "angle";

  /** Build a fresh expression context matching CadKit's canonical mm and rad units. */
  public static function cadContext():Context {
    final context = new Context();
    context.units.set("mm", {factor: 1.0, dimension: LENGTH_DIMENSION});
    context.units.set("cm", {factor: 10.0, dimension: LENGTH_DIMENSION});
    context.units.set("m", {factor: 1000.0, dimension: LENGTH_DIMENSION});
    context.units.set("in", {factor: 25.4, dimension: LENGTH_DIMENSION});
    context.units.set("ft", {factor: 304.8, dimension: LENGTH_DIMENSION});
    context.units.set("rad", {factor: 1.0, dimension: ANGLE_DIMENSION});
    context.units.set("deg", {factor: Math.PI / 180.0, dimension: ANGLE_DIMENSION});
    return context;
  }

  /** Construct a length quantity value in canonical millimetres. */
  public static inline function length(mm:Float):Value return Value.Number(mm, LENGTH_DIMENSION);

  /** Construct an angle quantity value in canonical radians. */
  public static inline function angle(rad:Float):Value return Value.Number(rad, ANGLE_DIMENSION);
}

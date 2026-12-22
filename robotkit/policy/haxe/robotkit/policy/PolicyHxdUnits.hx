package robotkit.policy;

import std.expression.Context;
import std.expression.Value;

/** Dimensional SI unit context for RobotKit policy HXD documents. */
class PolicyHxdUnits {
  public static inline var TIME_DIMENSION:String = "time";
  public static inline var FREQUENCY_DIMENSION:String = "frequency";
  public static inline var LENGTH_DIMENSION:String = "length";
  public static inline var ANGLE_DIMENSION:String = "angle";
  public static inline var STIFFNESS_DIMENSION:String = "stiffness";
  public static inline var DAMPING_DIMENSION:String = "damping";
  public static inline var LINEAR_VELOCITY_DIMENSION:String = "linear_velocity";
  public static inline var ANGULAR_VELOCITY_DIMENSION:String = "angular_velocity";
  public static inline var LINEAR_ACCELERATION_DIMENSION:String = "linear_acceleration";
  public static inline var ANGULAR_ACCELERATION_DIMENSION:String = "angular_acceleration";

  /** Build a fresh SI expression context (canonical s, Hz, m, rad, Nm/rad, Nms/rad, m/s, rad/s, m/s^2, rad/s^2). */
  public static function siContext():Context {
    final context = new Context();

    // Time (canonical seconds)
    context.units.set("s", {factor: 1.0, dimension: TIME_DIMENSION});
    context.units.set("ms", {factor: 1e-3, dimension: TIME_DIMENSION});
    context.units.set("us", {factor: 1e-6, dimension: TIME_DIMENSION});

    // Frequency (canonical hertz)
    context.units.set("Hz", {factor: 1.0, dimension: FREQUENCY_DIMENSION});
    context.units.set("kHz", {factor: 1000.0, dimension: FREQUENCY_DIMENSION});

    // Length (canonical metres)
    context.units.set("m", {factor: 1.0, dimension: LENGTH_DIMENSION});
    context.units.set("cm", {factor: 0.01, dimension: LENGTH_DIMENSION});
    context.units.set("mm", {factor: 0.001, dimension: LENGTH_DIMENSION});

    // Angle (canonical radians)
    context.units.set("rad", {factor: 1.0, dimension: ANGLE_DIMENSION});
    context.units.set("deg", {factor: Math.PI / 180.0, dimension: ANGLE_DIMENSION});

    // Joint PD gains (canonical Nm/rad and Nms/rad)
    context.units.set("Nm_rad", {factor: 1.0, dimension: STIFFNESS_DIMENSION});
    context.units.set("N_m", {factor: 1.0, dimension: STIFFNESS_DIMENSION});
    context.units.set("Nms_rad", {factor: 1.0, dimension: DAMPING_DIMENSION});
    context.units.set("Ns_m", {factor: 1.0, dimension: DAMPING_DIMENSION});

    // Command velocities and accelerations (SI)
    context.units.set("m_s", {factor: 1.0, dimension: LINEAR_VELOCITY_DIMENSION});
    context.units.set("mm_s", {factor: 0.001, dimension: LINEAR_VELOCITY_DIMENSION});
    context.units.set("rad_s", {factor: 1.0, dimension: ANGULAR_VELOCITY_DIMENSION});
    context.units.set("deg_s", {factor: Math.PI / 180.0, dimension: ANGULAR_VELOCITY_DIMENSION});
    context.units.set("m_s2", {factor: 1.0, dimension: LINEAR_ACCELERATION_DIMENSION});
    context.units.set("rad_s2", {factor: 1.0, dimension: ANGULAR_ACCELERATION_DIMENSION});
    context.units.set("deg_s2", {factor: Math.PI / 180.0, dimension: ANGULAR_ACCELERATION_DIMENSION});

    // Reciprocal helpers so expressions like `control_period = period(50Hz)` stay dimensionally typed.
    context.functions.set("period", args -> {
      if (args.length != 1) return Err("period() expects one frequency argument");
      return switch args[0] {
        case Number(hz, dim) if (dim == FREQUENCY_DIMENSION):
          if (!(hz > 0.0) || !hz.isFinite()) Err("period() requires a positive finite frequency");
          else Ok(Value.Number(1.0 / hz, TIME_DIMENSION));
        default:
          Err("period() expects a frequency quantity (e.g. 50Hz)");
      };
    });
    context.functions.set("frequency", args -> {
      if (args.length != 1) return Err("frequency() expects one time argument");
      return switch args[0] {
        case Number(dt, dim) if (dim == TIME_DIMENSION):
          if (!(dt > 0.0) || !dt.isFinite()) Err("frequency() requires a positive finite time");
          else Ok(Value.Number(1.0 / dt, FREQUENCY_DIMENSION));
        default:
          Err("frequency() expects a time quantity (e.g. 20ms)");
      };
    });

    return context;
  }

  /** Construct a time quantity in canonical seconds. */
  public static inline function time(seconds:Float):Value return Value.Number(seconds, TIME_DIMENSION);

  /** Construct a frequency quantity in canonical hertz. */
  public static inline function frequency(hz:Float):Value return Value.Number(hz, FREQUENCY_DIMENSION);

  /** Construct a length quantity in canonical metres. */
  public static inline function length(metres:Float):Value return Value.Number(metres, LENGTH_DIMENSION);

  /** Construct an angle quantity in canonical radians. */
  public static inline function angle(radians:Float):Value return Value.Number(radians, ANGLE_DIMENSION);

  /** Construct a stiffness quantity in canonical Nm/rad. */
  public static inline function stiffness(nmPerRad:Float):Value return Value.Number(nmPerRad, STIFFNESS_DIMENSION);

  /** Construct a damping quantity in canonical Nms/rad. */
  public static inline function damping(nmsPerRad:Float):Value return Value.Number(nmsPerRad, DAMPING_DIMENSION);

  /** Construct a linear velocity quantity in canonical m/s. */
  public static inline function linearVelocity(mPerS:Float):Value return Value.Number(mPerS, LINEAR_VELOCITY_DIMENSION);

  /** Construct an angular velocity quantity in canonical rad/s. */
  public static inline function angularVelocity(radPerS:Float):Value return Value.Number(radPerS,
    ANGULAR_VELOCITY_DIMENSION);

  /** Construct a linear acceleration quantity in canonical m/s^2. */
  public static inline function linearAcceleration(mPerS2:Float):Value return Value.Number(mPerS2,
    LINEAR_ACCELERATION_DIMENSION);

  /** Construct an angular acceleration quantity in canonical rad/s^2. */
  public static inline function angularAcceleration(radPerS2:Float):Value return Value.Number(radPerS2,
    ANGULAR_ACCELERATION_DIMENSION);
}

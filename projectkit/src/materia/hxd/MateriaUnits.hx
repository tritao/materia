package materia.hxd;

import std.document.Block;
import std.expression.Context;
import std.expression.Value;
import std.text.StringBuilder;

/**
 * Shared dimensional unit contexts and 2-segment block path helpers for Materia HXD documents.
 *
 * - `cadContext()` uses canonical millimetres (`mm`) for lengths (matching CadKit's `UnitConversion`
 *   and BIM/assembly authoring).
 * - `siContext()` uses canonical metres (`m`) for lengths (matching RobotKit physics, policies,
 *   and hardware device layouts).
 */
class MateriaUnits {
  public static inline var LENGTH_DIMENSION:String = "length";
  public static inline var AREA_DIMENSION:String = "area";
  public static inline var VOLUME_DIMENSION:String = "volume";
  public static inline var ANGLE_DIMENSION:String = "angle";
  public static inline var TIME_DIMENSION:String = "time";
  public static inline var FREQUENCY_DIMENSION:String = "frequency";
  public static inline var MASS_DIMENSION:String = "mass";
  public static inline var FORCE_DIMENSION:String = "force";
  public static inline var TORQUE_DIMENSION:String = "torque";
  public static inline var PRESSURE_DIMENSION:String = "pressure";
  public static inline var STIFFNESS_DIMENSION:String = "stiffness";
  public static inline var DAMPING_DIMENSION:String = "damping";
  public static inline var LINEAR_VELOCITY_DIMENSION:String = "linear_velocity";
  public static inline var ANGULAR_VELOCITY_DIMENSION:String = "angular_velocity";
  public static inline var LINEAR_ACCELERATION_DIMENSION:String = "linear_acceleration";
  public static inline var ANGULAR_ACCELERATION_DIMENSION:String = "angular_acceleration";

  /** Build a fresh CAD/BIM/assembly expression context (canonical length `mm`, angle `rad`, SI mechanical units). */
  public static function cadContext():Context {
    final context = new Context();

    // Length (canonical millimetres, matching cadkit.parametric.UnitConversion)
    context.units.set("mm", {factor: 1.0, dimension: LENGTH_DIMENSION});
    context.units.set("um", {factor: 1e-3, dimension: LENGTH_DIMENSION});
    context.units.set("cm", {factor: 10.0, dimension: LENGTH_DIMENSION});
    context.units.set("m", {factor: 1000.0, dimension: LENGTH_DIMENSION});
    context.units.set("in", {factor: 25.4, dimension: LENGTH_DIMENSION});
    context.units.set("ft", {factor: 304.8, dimension: LENGTH_DIMENSION});

    // Area (canonical mm^2)
    context.units.set("mm2", {factor: 1.0, dimension: AREA_DIMENSION});
    context.units.set("cm2", {factor: 100.0, dimension: AREA_DIMENSION});
    context.units.set("m2", {factor: 1e6, dimension: AREA_DIMENSION});
    context.units.set("in2", {factor: 25.4 * 25.4, dimension: AREA_DIMENSION});
    context.units.set("ft2", {factor: 304.8 * 304.8, dimension: AREA_DIMENSION});

    // Volume (canonical mm^3)
    context.units.set("mm3", {factor: 1.0, dimension: VOLUME_DIMENSION});
    context.units.set("cm3", {factor: 1000.0, dimension: VOLUME_DIMENSION});
    context.units.set("m3", {factor: 1e9, dimension: VOLUME_DIMENSION});
    context.units.set("in3", {factor: 25.4 * 25.4 * 25.4, dimension: VOLUME_DIMENSION});
    context.units.set("ft3", {factor: 304.8 * 304.8 * 304.8, dimension: VOLUME_DIMENSION});

    registerSharedUnits(context);
    return context;
  }

  /** Build a fresh SI expression context (canonical length `m`, angle `rad`, time `s`, SI mechanical units). */
  public static function siContext():Context {
    final context = new Context();

    // Length (canonical metres)
    context.units.set("m", {factor: 1.0, dimension: LENGTH_DIMENSION});
    context.units.set("cm", {factor: 0.01, dimension: LENGTH_DIMENSION});
    context.units.set("mm", {factor: 0.001, dimension: LENGTH_DIMENSION});
    context.units.set("um", {factor: 1e-6, dimension: LENGTH_DIMENSION});
    context.units.set("in", {factor: 0.0254, dimension: LENGTH_DIMENSION});
    context.units.set("ft", {factor: 0.3048, dimension: LENGTH_DIMENSION});

    // Area (canonical m^2)
    context.units.set("m2", {factor: 1.0, dimension: AREA_DIMENSION});
    context.units.set("cm2", {factor: 1e-4, dimension: AREA_DIMENSION});
    context.units.set("mm2", {factor: 1e-6, dimension: AREA_DIMENSION});
    context.units.set("in2", {factor: 0.0254 * 0.0254, dimension: AREA_DIMENSION});
    context.units.set("ft2", {factor: 0.3048 * 0.3048, dimension: AREA_DIMENSION});

    // Volume (canonical m^3)
    context.units.set("m3", {factor: 1.0, dimension: VOLUME_DIMENSION});
    context.units.set("cm3", {factor: 1e-6, dimension: VOLUME_DIMENSION});
    context.units.set("mm3", {factor: 1e-9, dimension: VOLUME_DIMENSION});
    context.units.set("in3", {factor: 0.0254 * 0.0254 * 0.0254, dimension: VOLUME_DIMENSION});
    context.units.set("ft3", {factor: 0.3048 * 0.3048 * 0.3048, dimension: VOLUME_DIMENSION});

    registerSharedUnits(context);
    return context;
  }

  static function registerSharedUnits(context:Context):Void {
    // Angle (canonical radians)
    context.units.set("rad", {factor: 1.0, dimension: ANGLE_DIMENSION});
    context.units.set("mrad", {factor: 1e-3, dimension: ANGLE_DIMENSION});
    context.units.set("deg", {factor: Math.PI / 180.0, dimension: ANGLE_DIMENSION});

    // Time (canonical seconds)
    context.units.set("s", {factor: 1.0, dimension: TIME_DIMENSION});
    context.units.set("ms", {factor: 1e-3, dimension: TIME_DIMENSION});
    context.units.set("us", {factor: 1e-6, dimension: TIME_DIMENSION});

    // Frequency (canonical hertz)
    context.units.set("Hz", {factor: 1.0, dimension: FREQUENCY_DIMENSION});
    context.units.set("kHz", {factor: 1e3, dimension: FREQUENCY_DIMENSION});
    context.units.set("MHz", {factor: 1e6, dimension: FREQUENCY_DIMENSION});

    // Mass (canonical kilograms)
    context.units.set("kg", {factor: 1.0, dimension: MASS_DIMENSION});
    context.units.set("g", {factor: 1e-3, dimension: MASS_DIMENSION});

    // Force (canonical newtons)
    context.units.set("N", {factor: 1.0, dimension: FORCE_DIMENSION});
    context.units.set("kN", {factor: 1e3, dimension: FORCE_DIMENSION});

    // Torque (canonical newton-metres)
    context.units.set("Nm", {factor: 1.0, dimension: TORQUE_DIMENSION});

    // Pressure (canonical pascals)
    context.units.set("Pa", {factor: 1.0, dimension: PRESSURE_DIMENSION});
    context.units.set("kPa", {factor: 1e3, dimension: PRESSURE_DIMENSION});
    context.units.set("MPa", {factor: 1e6, dimension: PRESSURE_DIMENSION});
    context.units.set("bar", {factor: 1e5, dimension: PRESSURE_DIMENSION});

    // Joint PD gains / stiffness and damping
    context.units.set("Nm_rad", {factor: 1.0, dimension: STIFFNESS_DIMENSION});
    context.units.set("N_m", {factor: 1.0, dimension: STIFFNESS_DIMENSION});
    context.units.set("Nms_rad", {factor: 1.0, dimension: DAMPING_DIMENSION});
    context.units.set("Ns_m", {factor: 1.0, dimension: DAMPING_DIMENSION});

    // Velocities and accelerations (SI)
    context.units.set("m_s", {factor: 1.0, dimension: LINEAR_VELOCITY_DIMENSION});
    context.units.set("mm_s", {factor: 1e-3, dimension: LINEAR_VELOCITY_DIMENSION});
    context.units.set("rad_s", {factor: 1.0, dimension: ANGULAR_VELOCITY_DIMENSION});
    context.units.set("deg_s", {factor: Math.PI / 180.0, dimension: ANGULAR_VELOCITY_DIMENSION});
    context.units.set("m_s2", {factor: 1.0, dimension: LINEAR_ACCELERATION_DIMENSION});
    context.units.set("mm_s2", {factor: 1e-3, dimension: LINEAR_ACCELERATION_DIMENSION});
    context.units.set("rad_s2", {factor: 1.0, dimension: ANGULAR_ACCELERATION_DIMENSION});
    context.units.set("deg_s2", {factor: Math.PI / 180.0, dimension: ANGULAR_ACCELERATION_DIMENSION});

    // Reciprocal time/frequency helpers so `period(50Hz)` and `frequency(20ms)` stay dimensionally typed.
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
  }

  /** Fixed 2-segment `<kind>.<slug>` path so `StructureTransaction` Rename and Move rewrite references losslessly. */
  public static function blockPath(block:Block):String {
    final label = block.labels.length > 0 ? block.labels[0] : (block.id ?? block.kind);
    return block.kind + "." + slug(label);
  }

  /** Normalize a human-readable block label to a valid HXD identifier segment. */
  public static function slug(label:String):String {
    final lower = label.toLowerCase();
    final out = new StringBuilder();
    var lastUnderscore = true;
    for (unit in lower.utf16Units()) {
      final isLetter = unit >= 97 && unit <= 122;
      final isDigit = unit >= 48 && unit <= 57;
      if (isLetter || isDigit) {
        if (out.length == 0 && isDigit) out.append("_");
        out.appendChar(unit);
        lastUnderscore = false;
      } else if (!lastUnderscore) {
        out.appendChar(95);
        lastUnderscore = true;
      }
    }
    var result = out.toString();
    while (result.endsWith("_")) result = result.substring(0, result.length - 1);
    return result.length == 0 ? "_" : result;
  }

  /** Construct a length quantity in canonical CAD millimetres (`cadContext()`). */
  public static inline function lengthMm(mm:Float):Value return Value.Number(mm, LENGTH_DIMENSION);

  /** Construct a length quantity in canonical SI metres (`siContext()`). */
  public static inline function lengthM(metres:Float):Value return Value.Number(metres, LENGTH_DIMENSION);

  /** Construct an angle quantity in canonical radians. */
  public static inline function angle(rad:Float):Value return Value.Number(rad, ANGLE_DIMENSION);

  /** Construct a time quantity in canonical seconds. */
  public static inline function time(seconds:Float):Value return Value.Number(seconds, TIME_DIMENSION);

  /** Construct a frequency quantity in canonical hertz. */
  public static inline function frequency(hz:Float):Value return Value.Number(hz, FREQUENCY_DIMENSION);

  /** Construct a mass quantity in canonical kilograms. */
  public static inline function mass(kg:Float):Value return Value.Number(kg, MASS_DIMENSION);

  /** Construct a force quantity in canonical newtons. */
  public static inline function force(newtons:Float):Value return Value.Number(newtons, FORCE_DIMENSION);

  /** Construct a torque quantity in canonical newton-metres. */
  public static inline function torque(newtonMetres:Float):Value return Value.Number(newtonMetres, TORQUE_DIMENSION);

  /** Construct a pressure quantity in canonical pascals. */
  public static inline function pressure(pascals:Float):Value return Value.Number(pascals, PRESSURE_DIMENSION);

  /** Construct a stiffness quantity in canonical Nm/rad (or N/m). */
  public static inline function stiffness(nmPerRad:Float):Value return Value.Number(nmPerRad, STIFFNESS_DIMENSION);

  /** Construct a damping quantity in canonical Nms/rad (or Ns/m). */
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

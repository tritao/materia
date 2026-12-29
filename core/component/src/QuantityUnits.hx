package materia.component;

import std.collections.ReadonlyArray;
import std.expression.Context;
import std.text.StringBuilder;

private struct UnitEntry {
  public final suffix:String;
  public final dimension:String;
  public final factor:Float;
  public final canonicalDisplay:Bool = false;
}

/**
 * Single authoritative registry of Materia physical quantity dimensions, canonical display units,
 * SI <-> display conversion factors, and HXON expression unit suffixes.
 *
 * Layer 1 pure data / math: zero native dependencies, Host + Wasm32 + Wasm-GC clean.
 */
class QuantityUnits {
  static final ENTRIES:ReadonlyArray<UnitEntry> = [
    // Length (SI: m, display: mm)
    UnitEntry("mm", "length", 1.0, true),
    UnitEntry("um", "length", 0.001),
    UnitEntry("cm", "length", 10.0),
    UnitEntry("m", "length", 1000.0),
    UnitEntry("km", "length", 1e6),
    UnitEntry("in", "length", 25.4),
    UnitEntry("ft", "length", 304.8),
    // Area (SI: m2, display: mm2)
    UnitEntry("mm2", "area", 1.0, true),
    UnitEntry("cm2", "area", 100.0),
    UnitEntry("m2", "area", 1e6),
    UnitEntry("in2", "area", 25.4 * 25.4),
    UnitEntry("ft2", "area", 304.8 * 304.8),
    // Volume (SI: m3, display: mm3)
    UnitEntry("mm3", "volume", 1.0, true),
    UnitEntry("cm3", "volume", 1000.0),
    UnitEntry("L", "volume", 1e6),
    UnitEntry("m3", "volume", 1e9),
    UnitEntry("in3", "volume", 25.4 * 25.4 * 25.4),
    UnitEntry("ft3", "volume", 304.8 * 304.8 * 304.8),
    // Angle (SI: rad, display: deg)
    UnitEntry("deg", "angle", 1.0, true),
    UnitEntry("rad", "angle", 180.0 / Math.PI),
    UnitEntry("mrad", "angle", 0.18 / Math.PI),
    UnitEntry("rev", "angle", 360.0),
    // Angular velocity (SI: rad_s, display: rpm)
    UnitEntry("rpm", "angular_velocity", 1.0, true),
    UnitEntry("rad_s", "angular_velocity", 30.0 / Math.PI),
    UnitEntry("deg_s", "angular_velocity", 1.0 / 6.0),
    // Pressure (SI: Pa, display: kPa)
    UnitEntry("kPa", "pressure", 1.0, true),
    UnitEntry("Pa", "pressure", 0.001),
    UnitEntry("MPa", "pressure", 1000.0),
    UnitEntry("GPa", "pressure", 1e6),
    UnitEntry("bar", "pressure", 100.0),
    UnitEntry("psi", "pressure", 6.894757293168361),
    // Power (SI: W, display: W)
    UnitEntry("W", "power", 1.0, true),
    UnitEntry("mW", "power", 0.001),
    UnitEntry("kW", "power", 1000.0),
    UnitEntry("MW", "power", 1e6),
    // Torque (SI: Nm, display: Nm)
    UnitEntry("Nm", "torque", 1.0, true),
    UnitEntry("mNm", "torque", 0.001),
    UnitEntry("Nmm", "torque", 0.001),
    UnitEntry("lbf_ft", "torque", 1.3558179483314004),
    // Force (SI: N, display: N)
    UnitEntry("N", "force", 1.0, true),
    UnitEntry("mN", "force", 0.001),
    UnitEntry("kN", "force", 1000.0),
    UnitEntry("lbf", "force", 4.4482216152605),
    // Mass (SI: kg, display: kg)
    UnitEntry("kg", "mass", 1.0, true),
    UnitEntry("g", "mass", 0.001),
    UnitEntry("mg", "mass", 1e-6),
    UnitEntry("t", "mass", 1000.0),
    UnitEntry("lb", "mass", 0.45359237),
    // Time (SI: s, display: s)
    UnitEntry("s", "time", 1.0, true),
    UnitEntry("ms", "time", 0.001),
    UnitEntry("us", "time", 1e-6),
    UnitEntry("ns", "time", 1e-9),
    UnitEntry("min", "time", 60.0),
    // Voltage (SI: V, display: V)
    UnitEntry("V", "voltage", 1.0, true),
    UnitEntry("mV", "voltage", 0.001),
    UnitEntry("kV", "voltage", 1000.0),
    // Current (SI: A, display: A)
    UnitEntry("A", "current", 1.0, true),
    UnitEntry("mA", "current", 0.001),
    UnitEntry("uA", "current", 1e-6),
    // Frequency (SI: Hz, display: Hz)
    UnitEntry("Hz", "frequency", 1.0, true),
    UnitEntry("kHz", "frequency", 1000.0),
    UnitEntry("MHz", "frequency", 1e6),
    // Linear velocity (SI: m_s, display: m_s)
    UnitEntry("m_s", "linear_velocity", 1.0, true),
    UnitEntry("mm_s", "linear_velocity", 0.001),
    UnitEntry("km_h", "linear_velocity", 1.0 / 3.6),
    // Energy (SI: J, display: J)
    UnitEntry("J", "energy", 1.0, true),
    UnitEntry("mJ", "energy", 0.001),
    UnitEntry("kJ", "energy", 1000.0),
    UnitEntry("MJ", "energy", 1e6),
    UnitEntry("Wh", "energy", 3600.0),
    UnitEntry("kWh", "energy", 3.6e6),
    // Linear stiffness (SI: N_m, display: N_m)
    UnitEntry("N_m", "stiffness", 1.0, true),
    UnitEntry("N_mm", "stiffness", 1000.0),
    UnitEntry("kN_m", "stiffness", 1000.0),
    // Rotational stiffness (SI: Nm_rad, display: Nm_rad)
    UnitEntry("Nm_rad", "rotational_stiffness", 1.0, true)
  ];

  /** Default Materia display / assembly HXON unit suffix for a physical quantity dimension. */
  public static function displayUnit(dimension:String, ?canonicalSiUnit:String):String {
    for (entry in ENTRIES) {
      if (entry.canonicalDisplay && entry.dimension == dimension) return entry.suffix;
    }
    return canonicalSiUnit ?? "";
  }

  /** Scale factor converting a value from `canonicalSiUnit` into `targetDisplayUnit` (`display = si * factor`). */
  public static function siToDisplayFactor(canonicalSiUnit:String, targetDisplayUnit:String):Float {
    if (canonicalSiUnit == targetDisplayUnit || targetDisplayUnit == "") return 1.0;
    final from = findEntry(canonicalSiUnit);
    final to = findEntry(targetDisplayUnit);
    if (from != null && to != null && from.dimension == to.dimension) return from.factor / to.factor;
    return 1.0;
  }

  /** Scale factor converting a value from `targetDisplayUnit` into `canonicalSiUnit` (`si = display * factor`). */
  public static function displayToSiFactor(canonicalSiUnit:String, targetDisplayUnit:String):Float {
    if (canonicalSiUnit == targetDisplayUnit || targetDisplayUnit == "") return 1.0;
    final from = findEntry(canonicalSiUnit);
    final to = findEntry(targetDisplayUnit);
    if (from != null && to != null && from.dimension == to.dimension) return to.factor / from.factor;
    return 1.0;
  }

  /** Look up conversion factor from `unitSuffix` into Materia's canonical display unit for its dimension. */
  public static function unitFactorToDisplay(unitSuffix:String):Null<{factor:Float, dimension:String}> {
    final entry = findEntry(unitSuffix);
    if (entry == null) return null;
    return {factor: entry.factor, dimension: entry.dimension};
  }

  /** Populate `ctx.units` from the single authoritative unit registry and return `ctx`. */
  public static function populateContext(ctx:Context):Context {
    for (entry in ENTRIES) {
      ctx.units.set(entry.suffix, {factor: entry.factor, dimension: entry.dimension});
    }
    return ctx;
  }

  /**
   * Parse a user-entered numeric or dimensioned string (e.g. `"1.5in"`, `"0.5kW"`, `"14"`) into
   * Materia's canonical display unit for `expectedDimension`, rejecting unknown or mismatched units.
   */
  public static function parseDisplayValue(rawText:String, expectedDimension:String):Result<Float, String> {
    final trimmed = rawText.trim();
    if (trimmed == "") return Err("Empty numeric value");

    final cps = [for (c in trimmed.codePoints()) c];
    final len = cps.length;
    var i = 0;
    if (i < len && (cps[i] == "+".code || cps[i] == "-".code)) i++;

    var intDigits = 0;
    while (i < len && cps[i] >= "0".code && cps[i] <= "9".code) {
      i++;
      intDigits++;
    }
    var fracDigits = 0;
    if (i < len && cps[i] == ".".code) {
      i++;
      while (i < len && cps[i] >= "0".code && cps[i] <= "9".code) {
        i++;
        fracDigits++;
      }
    }
    if (intDigits + fracDigits == 0) return Err('Invalid numeric value "$trimmed"');

    if (i < len && (cps[i] == "e".code || cps[i] == "E".code)) {
      var j = i + 1;
      if (j < len && (cps[j] == "+".code || cps[j] == "-".code)) j++;
      var expDigits = 0;
      while (j < len && cps[j] >= "0".code && cps[j] <= "9".code) {
        j++;
        expDigits++;
      }
      if (expDigits > 0) i = j;
    }

    final numBuf = StringBuilder();
    for (k in 0...i) numBuf.appendChar(cps[k]);
    final suffixBuf = StringBuilder();
    for (k in i...len) suffixBuf.appendChar(cps[k]);

    final amount = switch Float.parse(numBuf.toString()) {
      case Ok(v) if (Math.isFinite(v)): v;
      default: return Err('Invalid numeric value "$trimmed"');
    };

    final suffix = suffixBuf.toString().trim();
    if (suffix == "") return Ok(amount == 0.0 ? 0.0 : amount);

    final entry = findEntry(suffix);
    if (entry == null) return Err('Unknown unit suffix "$suffix"');
    final expected = expectedDimension.trim();
    if (expected == "") {
      return Err('Unexpected unit "$suffix" (dimension "${entry.dimension}") for dimensionless value');
    }
    if (entry.dimension != expected) {
      return Err('Incompatible unit "$suffix" (dimension "${entry.dimension}") for expected dimension "$expected"');
    }
    final scaled = cleanScaled(amount * entry.factor);
    if (!Math.isFinite(scaled)) return Err('Non-finite numeric value "$trimmed"');
    return Ok(scaled);
  }

  /** Snap tiny floating-point unit-conversion noise (<= 1e-12 relative) back to clean decimals. */
  public static function cleanScaled(value:Float):Float {
    if (!Math.isFinite(value)) return value;
    if (value == 0.0) return 0.0;
    final sign = value < 0.0 ? -1.0 : 1.0;
    final absVal = Math.abs(value);
    var p = 1e9;
    while (absVal * p > 1e12 && p > 1.0) p *= 0.1;
    final snapped = Math.ffloor(absVal * p + 0.5) / p;
    return Math.abs(absVal - snapped) <= Math.max(1e-12, absVal * 1e-12) ? sign * snapped : value;
  }

  static function findEntry(suffix:String):Null<UnitEntry> {
    for (entry in ENTRIES) {
      if (entry.suffix == suffix) return entry;
    }
    return null;
  }
}

package app;

import componentkit.StructDescriptor;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import std.expression.Value;

/** Display unit system for formatting and bare-number entry in the ADR-006 Blueprint Inspector. */
enum DisplayUnitSystem {
  Metric;
  Imperial;
}

private typedef UnitDef = {
  final factor:Float;
  final dimension:String;
}

/**
 * Pure physical-quantity parser and formatter for ADR-006 Blueprint Inspector fields.
 *
 * Parses user-entered unit expressions (e.g. `"1.5in"`, `"0.6m"`, `"0.5kW"`, `"0.5rad"`, `"14"`)
 * against `ComponentAssembly.context()` (plus Imperial display units), converts compatible units
 * into canonical assembly units (`mm`, `deg`, `W`, `Nm`, ...), rejects dimension mismatches with
 * clear user-facing errors, and formats values cleanly in Metric or Imperial display units.
 */
class BlueprintQuantityInput {
  static final unitTable:Map<String, UnitDef> = buildUnitTable();
  static final lowercaseAliases:Map<String, String> = buildLowercaseAliases();

  /** Short display name for the active unit system. */
  public static function systemLabel(system:DisplayUnitSystem):String {
    return switch system {
      case Metric: "Metric";
      case Imperial: "Imperial";
    };
  }

  /** Descriptive summary badge for the active unit system. */
  public static function systemSummary(system:DisplayUnitSystem):String {
    return switch system {
      case Metric: "Metric (mm / deg / W / Nm)";
      case Imperial: "Imperial (in / deg / W / lbf·ft)";
    };
  }

  /** Toggle between Metric and Imperial display unit systems. */
  public static function toggle(system:DisplayUnitSystem):DisplayUnitSystem {
    return switch system {
      case Metric: Imperial;
      case Imperial: Metric;
    };
  }

  /** Active display unit label for `dimension` under `system`. */
  public static function displayUnit(dimension:String, system:DisplayUnitSystem, ?fallbackUnit:String):String {
    if (dimension == "") return fallbackUnit ?? "";
    final metricUnit = ComponentAssembly.canonicalUnit(dimension)
      ?? StructDescriptor.displayUnit(dimension, fallbackUnit);
    return switch system {
      case Metric: metricUnit;
      case Imperial:
        switch dimension {
          case "length": "in";
          case "area": "in2";
          case "volume": "in3";
          case "torque": "lbf·ft";
          case "force": "lbf";
          case "pressure": "psi";
          case "mass": "lb";
          case "linear_velocity": "in/s";
          default: metricUnit;
        }
    };
  }

  /** Extract the quantity dimension from a `ComponentDescriptor` type string (or null if non-quantity). */
  public static function dimensionOfType(typeName:String):Null<String> {
    final base = unwrapNullable(typeName);
    return base.startsWith("quantity:") ? base.removePrefix("quantity:") : null;
  }

  /** Extract the effective quantity dimension for an `AssemblyParameterState`, or null if non-quantity. */
  public static function dimensionOfParam(param:AssemblyParameterState):Null<String> {
    final fromType = dimensionOfType(param.spec.type);
    if (fromType != null && fromType != "") return fromType;
    return switch param.value {
      case Number(_, dim) if (dim != ""): dim;
      default: null;
    };
  }

  /** Convert a canonical assembly quantity value (e.g. mm, deg, W, Nm) into the active display unit. */
  public static function fromCanonical(canonicalValue:Float, dimension:String, system:DisplayUnitSystem,
      ?fallbackUnit:String):Float {
    if (!Math.isFinite(canonicalValue) || dimension == "") return canonicalValue;
    final targetUnit = displayUnit(dimension, system, fallbackUnit);
    final def = lookupUnit(targetUnit);
    if (def == null || def.dimension != dimension || def.factor == 1.0) return canonicalValue;
    return cleanNumber(canonicalValue / def.factor);
  }

  /** Convert a value entered in the active display unit back into canonical assembly units. */
  public static function toCanonical(displayValue:Float, dimension:String, system:DisplayUnitSystem,
      ?fallbackUnit:String):Float {
    if (!Math.isFinite(displayValue) || dimension == "") return displayValue;
    final targetUnit = displayUnit(dimension, system, fallbackUnit);
    final def = lookupUnit(targetUnit);
    if (def == null || def.dimension != dimension || def.factor == 1.0) return displayValue;
    return cleanNumber(displayValue * def.factor);
  }

  /**
   * Parse a user-entered physical quantity string (e.g. `"1.5in"`, `"0.6m"`, `"400W"`, `"0.5kW"`,
   * `"30deg"`, `"0.5rad"`, or a bare number `"14"` interpreted in the active display unit) into a
   * canonical `Value.Number(amount, expectedDimension)`. Rejects dimension mismatches cleanly.
   */
  public static function parseQuantity(rawText:String, expectedDimension:String,
      system:DisplayUnitSystem = Metric, ?defaultUnit:String):Result<Value, String> {
    final trimmed = rawText.trim();
    if (trimmed == "") return Err('Value must not be empty for $expectedDimension parameter');

    final split = splitNumberAndUnit(trimmed);
    if (split == null) return Err('Invalid numeric quantity \'$trimmed\'');

    final numeric = switch Float.parse(split.numberText) {
      case Ok(n) if (Math.isFinite(n)): n;
      default: return Err('Invalid numeric quantity \'$trimmed\'');
    };

    if (split.unitText == "") {
      final fallback = defaultUnit != null && defaultUnit != "" && system == Metric
        ? defaultUnit : displayUnit(expectedDimension, system, defaultUnit);
      final def = lookupUnit(fallback);
      final factor = (def != null && def.dimension == expectedDimension) ? def.factor : 1.0;
      return Ok(Value.Number(cleanNumber(numeric * factor), expectedDimension));
    }

    final unitDef = lookupUnit(split.unitText);
    if (unitDef == null)
      return Err('Unknown unit \'${split.unitText}\' for $expectedDimension parameter');
    if (unitDef.dimension != expectedDimension)
      return Err('Incompatible unit \'${split.unitText}\' (${unitDef.dimension}) for $expectedDimension parameter');

    return Ok(Value.Number(cleanNumber(numeric * unitDef.factor), expectedDimension));
  }

  /** Parse raw inspector text for any `AssemblyParameterState` with unit conversion and validation. */
  public static function parseParameterText(rawText:String, param:AssemblyParameterState,
      system:DisplayUnitSystem = Metric):Result<Value, String> {
    return parseTypedText(rawText, param.spec.type, param.value, system, param.spec.unit);
  }

  /** Parse raw inspector text given a parameter type string, current value, and active unit system. */
  public static function parseTypedText(rawText:String, typeName:String, current:Null<Value>,
      system:DisplayUnitSystem = Metric, ?defaultUnit:String):Result<Value, String> {
    final trimmed = rawText.trim();
    if (typeName.startsWith("Null<") && (trimmed == "" || trimmed.toLowerCase() == "null")) {
      return Ok(Value.Nil);
    }
    final baseType = unwrapNullable(typeName);
    if (baseType.startsWith("quantity:")) {
      final dim = baseType.removePrefix("quantity:");
      return parseQuantity(rawText, dim, system, defaultUnit);
    }
    return switch baseType {
      case "Float":
        switch Float.parse(trimmed) {
          case Ok(n) if (Math.isFinite(n)): Ok(Value.Number(n, ""));
          default: Err('Invalid number \'$trimmed\'');
        }
      case "Int":
        switch Int.parse(trimmed) {
          case Ok(i): Ok(Value.Number(i, ""));
          default: Err('Invalid integer \'$trimmed\'');
        }
      case "Bool":
        switch trimmed.toLowerCase() {
          case "true", "1", "yes": Ok(Value.Boolean(true));
          case "false", "0", "no": Ok(Value.Boolean(false));
          default: Err('Invalid boolean \'$trimmed\' (expected true or false)');
        }
      case "String":
        Ok(Value.Text(rawText));
      default:
        switch current {
          case Number(_, dim) if (dim != ""):
            parseQuantity(rawText, dim, system, defaultUnit);
          case Number(_, _):
            switch Float.parse(trimmed) {
              case Ok(n) if (Math.isFinite(n)): Ok(Value.Number(n, ""));
              default: Err('Invalid number \'$trimmed\'');
            }
          case Boolean(_):
            switch trimmed.toLowerCase() {
              case "true", "1", "yes": Ok(Value.Boolean(true));
              case "false", "0", "no": Ok(Value.Boolean(false));
              default: Err('Invalid boolean \'$trimmed\'');
            }
          default:
            Ok(Value.Text(rawText));
        }
    };
  }

  /** Format a canonical physical quantity in `system` (e.g. `"600 mm"` vs `"23.622 in"`). */
  public static function formatQuantity(canonicalValue:Float, dimension:String, system:DisplayUnitSystem = Metric,
      ?fallbackUnit:String, includeUnit:Bool = true, maxDecimals:Int = 3):String {
    final converted = fromCanonical(canonicalValue, dimension, system, fallbackUnit);
    final numText = formatNumber(converted, maxDecimals);
    if (!includeUnit) return numText;
    final unit = displayUnit(dimension, system, fallbackUnit);
    return unit == "" ? numText : (numText + " " + unit);
  }

  /** Format any evaluated `Value` for display under `system`. */
  public static function formatValue(value:Value, system:DisplayUnitSystem = Metric, ?unit:String):String {
    return switch value {
      case Number(n, dim) if (dim != ""):
        formatQuantity(n, dim, system, unit, true);
      case Number(n, _):
        final suffix = unit ?? "";
        suffix == "" ? formatNumber(n) : (formatNumber(n) + " " + suffix);
      case Text(s): s;
      case Boolean(b): b ? "true" : "false";
      case Nil: "null";
      case List(items): "[" + [for (item in items) formatValue(item, system)].join(", ") + "]";
      case Record(fields):
        final keys = [for (k in fields.keys()) k];
        keys.sort((a, b) -> std.Comparison.compare(a, b));
        "{" + [for (k in keys) {
          final v = fields.get(k);
          '$k: ${v == null ? "null" : formatValue(v, system)}';
        }].join(", ") + "}";
    };
  }

  /** Format a parameter value as editable text in the active display unit (without trailing unit suffix). */
  public static function formatEditable(value:Value, system:DisplayUnitSystem = Metric, ?unit:String):String {
    return switch value {
      case Number(n, dim) if (dim != ""):
        formatQuantity(n, dim, system, unit, false);
      case Number(n, _):
        formatNumber(n);
      case Text(s): s;
      case Boolean(b): b ? "true" : "false";
      case Nil: "";
      default: formatValue(value, system, unit);
    };
  }

  /** Active display unit suffix for an `AssemblyParameterState` under `system`. */
  public static function unitSuffix(param:AssemblyParameterState, system:DisplayUnitSystem = Metric):String {
    final dim = dimensionOfParam(param);
    if (dim != null && dim != "") return displayUnit(dim, system, param.spec.unit);
    return param.spec.unit ?? "";
  }

  /** Format dynamic `FieldControl` min/max bounds for `param` in `system`. */
  public static function formatBounds(param:AssemblyParameterState, system:DisplayUnitSystem = Metric):Null<String> {
    final hints = param.control.hints;
    if (hints.minimum == null && hints.maximum == null) return null;
    final dim = dimensionOfParam(param);
    final unit = unitSuffix(param, system);
    final suffix = unit == "" ? "" : (" " + unit);
    final minText = hints.minimum == null ? null
      : (dim != null ? formatQuantity(hints.minimum, dim, system, param.spec.unit, false)
      : formatNumber(hints.minimum));
    final maxText = hints.maximum == null ? null
      : (dim != null ? formatQuantity(hints.maximum, dim, system, param.spec.unit, false)
      : formatNumber(hints.maximum));
    if (minText != null && maxText != null) return '$minText..$maxText$suffix';
    if (minText != null) return 'min $minText$suffix';
    return 'max ${maxText ?? "0"}$suffix';
  }

  /** Format a finite float cleanly with up to `maxDecimals` fractional digits and no trailing zeros. */
  public static function formatNumber(value:Float, maxDecimals:Int = 3):String {
    if (!Math.isFinite(value)) return '${value}';
    final clean = Math.abs(value) < 1e-12 ? 0.0 : value;
    final absVal = Math.abs(clean);
    if (absVal >= 1e9 || maxDecimals <= 0) {
      final whole = Math.ffloor(absVal + 0.5);
      if (whole == 0.0) return "0";
      return (clean < 0.0 ? "-" : "") + '${whole}';
    }
    final factor = Math.pow(10.0, maxDecimals);
    final scaled = Math.ffloor(absVal * factor + 0.5);
    if (scaled == 0.0) return "0";
    final sign = clean < 0.0 ? "-" : "";
    final intPart = Math.ffloor(scaled / factor);
    final fracInt = Math.round(scaled - intPart * factor);
    if (fracInt == 0) return '$sign${Math.round(intPart)}';
    var fracStr = '$fracInt';
    var padThreshold = Math.round(factor / 10.0);
    while (padThreshold >= 10 && fracInt < padThreshold) {
      fracStr = "0" + fracStr;
      padThreshold = Math.floor(padThreshold / 10);
    }
    while (fracStr.endsWith("0")) fracStr = fracStr.removeSuffix("0");
    return '$sign${Math.round(intPart)}.$fracStr';
  }

  static function unwrapNullable(typeName:String):String {
    return typeName.startsWith("Null<") && typeName.endsWith(">")
      ? typeName.removePrefix("Null<").removeSuffix(">") : typeName;
  }

  static function splitNumberAndUnit(trimmed:String):Null<{numberText:String, unitText:String}> {
    final bytes = trimmed.utf8Bytes();
    final len = bytes.length;
    var i = 0;
    if (i < len && (bytes.get(i) == "+".code || bytes.get(i) == "-".code)) i++;
    var sawDigits = false;
    while (i < len && isDigit(bytes.get(i))) {
      sawDigits = true;
      i++;
    }
    if (i < len && bytes.get(i) == ".".code) {
      i++;
      while (i < len && isDigit(bytes.get(i))) {
        sawDigits = true;
        i++;
      }
    }
    if (!sawDigits) return null;

    // Optional scientific exponent only when followed by optional sign + at least one digit.
    if (i < len && (bytes.get(i) == "e".code || bytes.get(i) == "E".code)) {
      var expIdx = i + 1;
      if (expIdx < len && (bytes.get(expIdx) == "+".code || bytes.get(expIdx) == "-".code)) expIdx++;
      var expDigits = false;
      while (expIdx < len && isDigit(bytes.get(expIdx))) {
        expDigits = true;
        expIdx++;
      }
      if (expDigits) i = expIdx;
    }

    final splitIdx = bytes.textIndex(i);
    final numPart = trimmed.slice(trimmed.startIndex(), splitIdx).trim();
    final unitPart = trimmed.slice(splitIdx).trim();
    return {numberText: numPart, unitText: unitPart};
  }

  static function isDigit(c:Int):Bool return c >= "0".code && c <= "9".code;

  static function lookupUnit(unitText:String):Null<UnitDef> {
    if (unitText == "") return null;
    final direct = unitTable.get(unitText);
    if (direct != null) return direct;
    final canonicalKey = lowercaseAliases.get(unitText.toLowerCase());
    return canonicalKey == null ? null : unitTable.get(canonicalKey);
  }

  static function cleanNumber(value:Float):Float {
    if (!Math.isFinite(value)) return value;
    if (Math.abs(value) < 1e-12) return 0.0;
    final sign = value < 0.0 ? -1.0 : 1.0;
    final absVal = Math.abs(value);
    var p = 1e9;
    while (absVal * p > 1e12 && p > 1.0) p *= 0.1;
    final snapped = Math.ffloor(absVal * p + 0.5) / p;
    return Math.abs(absVal - snapped) <= Math.max(1e-12, absVal * 1e-12) ? sign * snapped : value;
  }

  static function buildUnitTable():Map<String, UnitDef> {
    final map = new Map<String, UnitDef>();
    final ctx = ComponentAssembly.context();
    for (name => def in ctx.units) {
      map.set(name, {factor: def.factor, dimension: def.dimension});
    }
    // Additional ergonomic and Imperial display units (factors relative to canonical assembly units).
    map.set("yd", {factor: 914.4, dimension: "length"});
    map.set("mil", {factor: 0.0254, dimension: "length"});
    map.set("in2", {factor: 645.16, dimension: "area"});
    map.set("ft2", {factor: 92903.04, dimension: "area"});
    map.set("in3", {factor: 16387.064, dimension: "volume"});
    map.set("ft3", {factor: 28316846.592, dimension: "volume"});
    map.set("mrad", {factor: 180.0 / (Math.PI * 1000.0), dimension: "angle"});
    map.set("rev", {factor: 360.0, dimension: "angle"});
    map.set("°", {factor: 1.0, dimension: "angle"});
    map.set("MW", {factor: 1e6, dimension: "power"});
    map.set("hp", {factor: 745.6998715822702, dimension: "power"});
    map.set("N·m", {factor: 1.0, dimension: "torque"});
    map.set("lbf_ft", {factor: 1.3558179483314004, dimension: "torque"});
    map.set("lbf·ft", {factor: 1.3558179483314004, dimension: "torque"});
    map.set("lb-ft", {factor: 1.3558179483314004, dimension: "torque"});
    map.set("ft-lb", {factor: 1.3558179483314004, dimension: "torque"});
    map.set("ft·lb", {factor: 1.3558179483314004, dimension: "torque"});
    map.set("lbf_in", {factor: 0.1129848290276167, dimension: "torque"});
    map.set("lbf·in", {factor: 0.1129848290276167, dimension: "torque"});
    map.set("in-lb", {factor: 0.1129848290276167, dimension: "torque"});
    map.set("lbf", {factor: 4.4482216152605, dimension: "force"});
    map.set("psi", {factor: 6.894757293168361, dimension: "pressure"});
    map.set("GPa", {factor: 1e6, dimension: "pressure"});
    map.set("lb", {factor: 0.45359237, dimension: "mass"});
    map.set("lbs", {factor: 0.45359237, dimension: "mass"});
    map.set("oz", {factor: 0.028349523125, dimension: "mass"});
    map.set("us", {factor: 1e-6, dimension: "time"});
    map.set("h", {factor: 3600.0, dimension: "time"});
    map.set("hr", {factor: 3600.0, dimension: "time"});
    map.set("rad/s", {factor: 30.0 / Math.PI, dimension: "angular_velocity"});
    map.set("deg/s", {factor: 1.0 / 6.0, dimension: "angular_velocity"});
    map.set("m/s", {factor: 1.0, dimension: "linear_velocity"});
    map.set("mm/s", {factor: 0.001, dimension: "linear_velocity"});
    map.set("in_s", {factor: 0.0254, dimension: "linear_velocity"});
    map.set("in/s", {factor: 0.0254, dimension: "linear_velocity"});
    map.set("ft_s", {factor: 0.3048, dimension: "linear_velocity"});
    map.set("ft/s", {factor: 0.3048, dimension: "linear_velocity"});
    map.set("km_h", {factor: 1.0 / 3.6, dimension: "linear_velocity"});
    map.set("km/h", {factor: 1.0 / 3.6, dimension: "linear_velocity"});
    return map;
  }

  static function buildLowercaseAliases():Map<String, String> {
    final map = new Map<String, String>();
    // Unambiguous case-insensitive aliases (excluding case-sensitive pairs like mW/MW, mN/MN, Pa/pA).
    for (key in [
      "mm", "um", "cm", "in", "ft", "yd", "mm2", "cm2", "m2", "in2", "ft2", "mm3", "cm3", "m3", "in3", "ft3", "deg",
      "rad", "mrad", "rev", "W", "kW", "hp", "Nm", "N·m", "lbf_ft", "lbf·ft", "lb-ft", "ft-lb", "ft·lb", "lbf_in",
      "lbf·in", "in-lb", "N", "kN", "lbf", "kPa", "MPa", "GPa", "Pa", "bar", "psi", "kg", "g", "mg", "lb", "lbs",
      "oz", "s", "ms", "us", "min", "hr", "V", "kV", "A", "Hz", "kHz", "MHz", "rpm", "rad_s", "rad/s", "deg_s",
      "deg/s", "m_s", "m/s", "mm_s", "mm/s", "in_s", "in/s", "ft_s", "ft/s", "km_h", "km/h", "J", "kJ", "Wh", "kWh"
    ]) {
      final lower = key.toLowerCase();
      if (!map.exists(lower)) map.set(lower, key);
    }
    return map;
  }
}

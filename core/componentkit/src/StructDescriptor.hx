package componentkit;

import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor.InputSpec;
import runtime.TypeInfo;
import std.Int64;
import std.expression.Value;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Bounds on a numeric or physical-quantity component parameter struct field. */
@:annotation struct Range<T> {
  public final min:T;
  public final max:T;
}

/** Optional physical quantity dimension and default HXON unit suffix override for untyped scalar fields. */
@:annotation struct Quantity {
  public var dimension:String;
  public var unit:String;
}

/** Comma-separated allowed choices for a String parameter field. */
@:annotation struct Choice {
  public var values:String;
}

/** Marks a field whose choices are backed by a catalog / `describe()`. */
@:annotation struct Catalog {
  public var enabled:Bool = true;
}

/** Human-readable inspector description for a parameter field. */
@:annotation struct Doc {
  public var text:String;
}

private typedef ResolvedFieldMeta = {
  final nullable:Bool;
  final innerType:String;
  final quantity:Null<TypeInfoQuantity>;
  final dimension:Null<String>;
  final unit:Null<String>;
  final scale:Float;
  final min:Null<Float>;
  final max:Null<Float>;
  final choices:Array<String>;
  final catalog:Bool;
  final doc:String;
}

/** Derives ComponentDescriptor `InputSpec`s from a Haxeon struct's `typeInfo<T>()`
    and bridges assembly display-unit `Map<String, Value>` maps with SI-typed `std.units.*` structs. */
class StructDescriptor {
  /** Default display / assembly HXON unit suffix for a physical quantity dimension. */
  public static function displayUnit(dimension:String, ?canonicalUnit:String):String {
    return switch dimension {
      case "length": "mm";
      case "area": "mm2";
      case "volume": "mm3";
      case "angle": "deg";
      case "angular_velocity": "rpm";
      case "pressure": "kPa";
      case "power": "W";
      case "torque": "Nm";
      case "force": "N";
      case "mass": "kg";
      case "time": "s";
      case "voltage": "V";
      case "current": "A";
      case "frequency": "Hz";
      case "linear_velocity": "m_s";
      case "energy": "J";
      case "stiffness": "N_m";
      case "rotational_stiffness": "Nm_rad";
      default: canonicalUnit ?? "";
    };
  }

  /** Scale factor converting a value from its `std.units` SI canonical unit into `targetUnit` (`display = si * factor`). */
  public static function siToDisplayFactor(canonicalUnit:String, targetUnit:String):Float {
    if (canonicalUnit == targetUnit || targetUnit == "") return 1.0;
    return switch [canonicalUnit, targetUnit] {
      case ["m", "mm"]: 1000.0;
      case ["m", "cm"]: 100.0;
      case ["m", "um"]: 1e6;
      case ["m", "km"]: 1e-3;
      case ["m", "in"]: 1.0 / 0.0254;
      case ["m", "ft"]: 1.0 / 0.3048;
      case ["m2", "mm2"]: 1e6;
      case ["m2", "cm2"]: 1e4;
      case ["m3", "mm3"]: 1e9;
      case ["m3", "cm3"]: 1e6;
      case ["m3", "L"]: 1e3;
      case ["rad", "deg"]: 180.0 / Math.PI;
      case ["rad", "mrad"]: 1e3;
      case ["rad", "rev"]: 1.0 / (2.0 * Math.PI);
      case ["rad_s", "rpm"]: 30.0 / Math.PI;
      case ["rad_s", "deg_s"]: 180.0 / Math.PI;
      case ["Pa", "kPa"]: 1e-3;
      case ["Pa", "MPa"]: 1e-6;
      case ["Pa", "GPa"]: 1e-9;
      case ["Pa", "bar"]: 1e-5;
      case ["W", "kW"]: 1e-3;
      case ["W", "mW"]: 1e3;
      case ["W", "MW"]: 1e-6;
      case ["Nm", "mNm"], ["Nm", "Nmm"]: 1e3;
      case ["N", "kN"]: 1e-3;
      case ["N", "mN"]: 1e3;
      case ["kg", "g"]: 1e3;
      case ["kg", "mg"]: 1e6;
      case ["kg", "t"]: 1e-3;
      case ["s", "ms"]: 1e3;
      case ["s", "us"]: 1e6;
      case ["s", "min"]: 1.0 / 60.0;
      case ["V", "mV"]: 1e3;
      case ["V", "kV"]: 1e-3;
      case ["A", "mA"]: 1e3;
      case ["A", "uA"]: 1e6;
      case ["Hz", "kHz"]: 1e-3;
      case ["Hz", "MHz"]: 1e-6;
      case ["m_s", "mm_s"]: 1e3;
      case ["m_s", "km_h"]: 3.6;
      case ["J", "kJ"]: 1e-3;
      case ["J", "Wh"]: 1.0 / 3600.0;
      case ["J", "kWh"]: 1.0 / 3.6e6;
      case ["N_m", "N_mm"], ["N_m", "kN_m"]: 1e-3;
      default: 1.0;
    };
  }

  public static function inputsFrom(info:TypeInfo):Result<Array<InputSpec>, String> {
    if (info.sourceKind != "struct") return Err('Expected a struct for "${info.name}", got ${info.sourceKind}');
    final specs:Array<InputSpec> = [];
    for (field in info.fields) {
      final meta = resolveField(field);
      final hxonBase = if (meta.quantity != null) {
        "quantity:" + meta.quantity.dimension;
      } else {
        switch meta.innerType {
          case "Float", "Float64", "Float32": meta.dimension != null ? "quantity:" + meta.dimension : "Float";
          case "Int", "Int32", "Int64": meta.dimension != null ? "quantity:" + meta.dimension : "Int";
          case "String": "String";
          case "Bool": "Bool";
          default: return Err('Unsupported parameter field type "${field.type}" on ${info.name}.${field.name}');
        }
      };
      final hxonType = meta.nullable ? 'Null<$hxonBase>' : hxonBase;
      final defaultVal = decodeDefault(field.defaultValue, meta.dimension ?? "", meta.scale);
      final required = !meta.nullable && field.defaultValue == null;
      final hints = new ParameterHints(meta.choices, meta.min, meta.max, meta.catalog);
      specs.push(new InputSpec(field.name, hxonType, defaultVal, meta.unit, hints, meta.doc, required));
    }
    return Ok(specs);
  }

  /** Decode an assembly `Map<String, Value>` (in display units) directly into a strongly-typed struct `T`
      (automatically converting physical quantity fields from display units to SI canonical units). */
  @:generic public static function fromValueMap<T>(values:Map<String, Value>):Result<T, String> {
    final json = try valuesToJson(values, typeInfo<T>());
    return switch Json.decode<T>(json) {
      case Ok(decoded): Ok(decoded);
      case Err(error): Err('Failed to decode ${typeInfo<T>().name}: $error');
    };
  }

  /** Encode a strongly-typed struct `T` (with SI `std.units.*` fields) back into an assembly
      `Map<String, Value>` in display units. */
  @:generic public static function toValueMap<T>(record:T):Result<Map<String, Value>, String> {
    final info = typeInfo<T>();
    if (info.sourceKind != "struct") return Err('Expected a struct for "${info.name}", got ${info.sourceKind}');
    final encoded = Json.encode(record);
    final parsed = switch Json.parse(encoded) {
      case Ok(value) if (value.asObject() != null): value;
      case Ok(_): return Err('Expected JSON object for "${info.name}"');
      case Err(error): return Err('Failed to parse encoded "${info.name}": $error');
    };
    final out = new Map<String, Value>();
    for (field in info.fields) {
      final raw = parsed.field(field.name);
      if (raw == null) continue;
      final meta = resolveField(field);
      out.set(field.name, try fromJsonValue(raw, meta));
    }
    return Ok(out);
  }

  /** Encode resolved component values as plain JSON suitable for `Json.decode<YourStruct>()`.
      When `info` is supplied, physical quantity fields (`TypeInfoNode.quantity != null`) are validated
      against their dimension (accepting either the matching dimension or legacy unitless numbers) and
      converted from display units into the `std.units` SI canonical representation. */
  public static function valuesToJson(values:Map<String, Value>, ?info:TypeInfo):Result<String, String> {
    final metas = new Map<String, ResolvedFieldMeta>();
    if (info != null) {
      for (field in info.fields) metas.set(field.name, resolveField(field));
    }
    final keys = [for (k in values.keys()) k];
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    final fields:Array<JsonField> = [];
    for (key in keys) {
      final value = values.get(key);
      if (value == null) continue;
      final meta = metas.get(key);
      if (meta != null && meta.quantity != null) {
        fields.push(new JsonField(key, try quantityToJsonValue(key, value, meta)));
      } else {
        fields.push(new JsonField(key, try toJsonValue(value)));
      }
    }
    return Ok(Json.print(Object(JsonObject.of(fields))));
  }

  static function resolveField(field:TypeInfoNode):ResolvedFieldMeta {
    var min:Null<Float> = null;
    var max:Null<Float> = null;
    var annDimension:Null<String> = null;
    var annUnit:Null<String> = null;
    var choices:Array<String> = [];
    var catalog = false;
    var doc = "";

    for (ann in field.annotationValues) {
      final shortName = shortAnnotationName(ann.name);
      switch shortName {
        case "Range":
          for (arg in ann.arguments) {
            if (arg.name == "min" && arg.value != null) min = toFloat(arg.value);
            if (arg.name == "max" && arg.value != null) max = toFloat(arg.value);
          }
        case "Quantity":
          for (arg in ann.arguments) {
            if (arg.name == "dimension" && arg.value != null) annDimension = '${arg.value}';
            if (arg.name == "unit" && arg.value != null) annUnit = '${arg.value}';
          }
        case "Choice":
          for (arg in ann.arguments) {
            if (arg.name == "values" && arg.value != null) {
              choices = [for (part in ('${arg.value}').split(",")) if (part.trim() != "") part.trim()];
            }
          }
        case "Catalog":
          catalog = true;
          for (arg in ann.arguments) {
            if (arg.name == "enabled" && arg.value != null) catalog = arg.value == true;
          }
        case "Doc":
          for (arg in ann.arguments) {
            if (arg.name == "text" && arg.value != null) doc = '${arg.value}';
          }
        default:
      }
    }

    var nullable = false;
    var cur = field;
    if (field.type.startsWith("Null<") && field.type.endsWith(">")) {
      nullable = true;
      for (arg in field.arguments) {
        if (arg.name == "element") {
          cur = arg;
          break;
        }
      }
    }

    final quantity = cur.quantity;
    final innerType = if (nullable && cur == field) {
      field.type.removePrefix("Null<").removeSuffix(">");
    } else {
      cur.type;
    };

    var dimension = annDimension;
    var unit = annUnit;
    var scale = 1.0;
    if (quantity != null) {
      dimension = quantity.dimension;
      final resolvedUnit = annUnit ?? displayUnit(quantity.dimension, quantity.canonicalUnit);
      unit = resolvedUnit == "" ? null : resolvedUnit;
      scale = siToDisplayFactor(quantity.canonicalUnit, resolvedUnit);
      if (min != null) min = cleanScaled(min * scale, scale);
      if (max != null) max = cleanScaled(max * scale, scale);
    }

    return {
      nullable: nullable,
      innerType: innerType,
      quantity: quantity,
      dimension: dimension,
      unit: unit,
      scale: scale,
      min: min,
      max: max,
      choices: choices,
      catalog: catalog,
      doc: doc
    };
  }

  static function quantityToJsonValue(fieldName:String, value:Value, meta:ResolvedFieldMeta):Result<JsonValue, String> {
    final expectedDim = meta.quantity != null ? meta.quantity.dimension : (meta.dimension ?? "");
    return switch value {
      case Nil if (meta.nullable): Ok(JsonValue.Null);
      case Number(amount, dim) if (Math.isFinite(amount)):
        if (dim != "" && dim != expectedDim)
          return Err('Dimension mismatch for "$fieldName": expected "$expectedDim", got "$dim"');
        final si = meta.scale == 1.0 ? amount : amount / meta.scale;
        if (!Math.isFinite(si)) return Err('Non-finite quantity for "$fieldName"');
        Ok(JsonValue.Number(si));
      case Number(_, _): Err('Cannot encode non-finite number for "$fieldName"');
      default: Err('Expected numeric quantity for "$fieldName"');
    };
  }

  static function fromJsonValue(raw:JsonValue, meta:ResolvedFieldMeta):Result<Value, String> {
    final dim = meta.dimension ?? "";
    return switch raw {
      case Null: Ok(Value.Nil);
      case Bool(b): Ok(Value.Boolean(b));
      case Text(s): Ok(Value.Text(s));
      case Integer(i):
        final n = i.toFloat();
        final scaled = meta.quantity != null ? cleanScaled(n * meta.scale, meta.scale) : n;
        Ok(Value.Number(scaled, dim));
      case Number(n) if (Math.isFinite(n)):
        final scaled = meta.quantity != null ? cleanScaled(n * meta.scale, meta.scale) : n;
        Ok(Value.Number(scaled, dim));
      case Number(_): Err("Cannot decode non-finite JSON number");
      case List(items):
        final out:Array<Value> = [];
        for (item in items) out.push(try fromJsonScalar(item));
        Ok(Value.List(out));
      case Object(fields):
        final map = new Map<String, Value>();
        for (entry in fields) map.set(entry.name, try fromJsonScalar(entry.value));
        Ok(Value.Record(map));
    };
  }

  static function fromJsonScalar(raw:JsonValue):Result<Value, String> {
    return switch raw {
      case Null: Ok(Value.Nil);
      case Bool(b): Ok(Value.Boolean(b));
      case Text(s): Ok(Value.Text(s));
      case Integer(i): Ok(Value.Number(i.toFloat(), ""));
      case Number(n) if (Math.isFinite(n)): Ok(Value.Number(n, ""));
      case Number(_): Err("Cannot decode non-finite JSON number");
      case List(items):
        final out:Array<Value> = [];
        for (item in items) out.push(try fromJsonScalar(item));
        Ok(Value.List(out));
      case Object(fields):
        final map = new Map<String, Value>();
        for (entry in fields) map.set(entry.name, try fromJsonScalar(entry.value));
        Ok(Value.Record(map));
    };
  }

  static function toJsonValue(value:Value):Result<JsonValue, String> {
    return switch value {
      case Number(amount, _) if (Math.isFinite(amount)):
        if (Math.floor(amount) == amount && Math.abs(amount) <= 9007199254740991.0)
          Ok(JsonValue.Integer(Int64.fromFloat(amount)))
            else Ok(JsonValue.Number(amount));
      case Number(_, _): Err("Cannot encode non-finite number");
      case Text(s): Ok(JsonValue.Text(s));
      case Boolean(b): Ok(JsonValue.Bool(b));
      case Nil: Ok(JsonValue.Null);
      case List(items):
        final list:Array<JsonValue> = [];
        for (item in items) list.push(try toJsonValue(item));
        Ok(JsonValue.List(list));
      case Record(fields):
        final keys = [for (k in fields.keys()) k];
        keys.sort((a, b) -> std.Comparison.compare(a, b));
        final out:Array<JsonField> = [];
        for (key in keys) {
          final v = fields.get(key);
          if (v != null) out.push(new JsonField(key, try toJsonValue(v)));
        }
        Ok(JsonValue.Object(JsonObject.of(out)));
    };
  }

  static function decodeDefault(def:Null<TypeInfoDefault>, dimension:String, scale:Float):Null<Value> {
    if (def == null) return null;
    return switch def.type {
      case "Int", "Float":
        final raw = toFloat(def.value);
        Number(cleanScaled(raw * scale, scale), dimension);
      case "String": Text('${def.value}');
      case "Bool": Boolean(def.value == true);
      case "Null": Nil;
      default: null;
    };
  }

  static function cleanScaled(value:Float, scale:Float):Float {
    if (!Math.isFinite(value)) return value;
    if (value == 0.0) return 0.0;
    if (scale == 1.0) return value;
    final sign = value < 0.0 ? -1.0 : 1.0;
    final absVal = Math.abs(value);
    var p = 1e9;
    while (absVal * p > 1e12 && p > 1.0) p *= 0.1;
    final snapped = Math.floor(absVal * p + 0.5) / p;
    return Math.abs(absVal - snapped) <= Math.max(1e-12, absVal * 1e-12) ? sign * snapped : value;
  }

  static function toFloat<T>(v:T):Float return Float.parse('$v').unwrapOr(0.0);

  static function shortAnnotationName(name:String):String return name.splitOnceLast(".")?.after ?? name;
}

package cadkit.parametric;

import cadkit.parametric.Placement;
import std.Int64;
import std.json.JsonObject;
import std.json.JsonValue;

/** Schema-independent, persistent value attached to an element or definition. */
class TypedProperty {
  public static inline var TypeBoolean:String = "boolean";
  public static inline var TypeInteger:String = "integer";
  public static inline var TypeText:String = "text";
  public static inline var TypeToken:String = "token";
  public static inline var TypeElementReference:String = "element-reference";
  public static inline var TypeDefinitionReference:String = "definition-reference";
  public static inline var TypeFeatureReference:String = "feature-reference";
  public static inline var TypePlacement:String = "placement";

  public final name:String;
  public final type:String;
  public final unit:Null<String>;
  public final tokenDomain:Null<String>;
  /** Extra JSON-compatible data is retained even when the property's schema is unknown. */
  public final metadata:Dynamic;
  public final value:Dynamic;

  public function new(name:String, type:String, value:Dynamic, ?unit:String, ?tokenDomain:String, ?metadata:Dynamic) {
    if (name == null || name.trim() == "") throw new ParametricError("property name must not be empty");
    if (type == null || type.trim() == "") throw new ParametricError("property type must not be empty");
    if (tokenDomain != null
      && tokenDomain.trim() == "") throw new ParametricError("property token domain must not be empty");
    this.name = name;
    this.type = type;
    this.unit = unit;
    this.tokenDomain = tokenDomain;
    this.metadata = metadata;
    this.value = validateAndNormalize(type, value, unit, tokenDomain);
  }

  public static function boolean(name:String, value:Bool):TypedProperty return new TypedProperty(name,
    TypeBoolean,
    value);

  public static function integer(name:String, value:Int):TypedProperty return new TypedProperty(name,
    TypeInteger,
    value);

  public static function text(name:String, value:String):TypedProperty return new TypedProperty(name, TypeText, value);

  /** A token is a string whose allowed values are defined by an optional external domain schema. */
  public static function token(name:String, value:String, ?domain:String):TypedProperty return new TypedProperty(name,
    TypeToken,
    value,
    null,
    domain);

  public static function quantity(name:String, kind:String, value:Float, unit:String):TypedProperty {
    QuantityKind.validate(kind);
    if (kind == QuantityKind.Count) throw new ParametricError("count properties use the integer type");
    return new TypedProperty(name, kind, value, unit);
  }

  public static function elementReference(name:String,
      reference:ElementReference):TypedProperty return new TypedProperty(name,
    TypeElementReference,
    PersistentReference.element(reference));

  public static function definitionReference(name:String,
      reference:PersistentReference):TypedProperty return new TypedProperty(name,
    TypeDefinitionReference,
    reference);

  public static function featureReference(name:String,
      reference:PersistentReference):TypedProperty return new TypedProperty(name,
    TypeFeatureReference,
    reference);

  public static function placement(name:String, value:Placement):TypedProperty return new TypedProperty(name,
    TypePlacement,
    value);

  public function sameValue(other:Null<TypedProperty>):Bool {
    if (other == null || name != other.name
      || type != other.type || unit != other.unit || tokenDomain != other.tokenDomain || !dynamicEquals(metadata,
      other.metadata)) return false;
    if ((value is PersistentReference)) return cast(value, PersistentReference).equals(cast other.value);
    if ((value is Placement)) return placementEquals(cast value, cast other.value);
    if (value == null || other.value == null || (value is String) || (value is Bool) || (value is Int)
      || (value is Float)) return value == other.value;
    return dynamicEquals(value, other.value);
  }

  private static function dynamicEquals(first:Dynamic, second:Dynamic):Bool {
    if (first == null) return second == null || isAbsent(unwrapJsonValue(second));
    if (second == null) return isAbsent(unwrapJsonValue(first));
    var a:Dynamic = (first is JsonValue) ? unwrapJsonValue(first) : first;
    var b:Dynamic = (second is JsonValue) ? unwrapJsonValue(second) : second;
    if (a == null) return b == null || isAbsent(b);
    if (b == null) return isAbsent(a);
    if ((a is String)) return (b is String) && (a:String) == (b:String);
    if ((b is String)) return false;
    if ((a is Bool)) return (b is Bool) && (a:Bool) == (b:Bool);
    if ((b is Bool)) return false;
    if ((a is Int64)) {
      if ((b is Int64)) return (a:Int64) == (b:Int64);
      if ((b is Int)) return (a:Int64) == Int64.ofInt((b:Int));
      if ((b is Float)) return '${(a:Int64)}' == '${(b:Float)}';
      return false;
    }
    if ((b is Int64)) {
      if ((a is Int)) return Int64.ofInt((a:Int)) == (b:Int64);
      if ((a is Float)) return '${(a:Float)}' == '${(b:Int64)}';
      return false;
    }
    if ((a is Float)) {
      if (!(b is Float)) return false;
      var fa:Float = a;
      var fb:Float = b;
      if (!Math.isFinite(fa)) return !Math.isFinite(fb);
      return fa == fb;
    }
    if ((b is Float)) return false;
    if ((a is Array)) {
      if (!(b is Array)) return false;
      var la:Array<Dynamic> = cast a;
      var lb:Array<Dynamic> = cast b;
      if (la.length != lb.length) return false;
      for (index in 0...la.length)
        if (!dynamicEquals(la[index], lb[index])) return false;
      return true;
    }
    if ((b is Array)) return false;
    if (runtime.DynamicAccess.isFunction(a) || runtime.DynamicAccess.isFunction(b))
      throw "A function has no JSON form";
    if ((a is JsonObject) && (b is JsonObject)) {
      var oa:JsonObject = cast a;
      var ob:JsonObject = cast b;
      if (oa.length != ob.length) return false;
      for (index in 0...oa.length) {
        var entry = oa.fieldAt(index);
        if (!ob.has(entry.name)) return false;
        if (!dynamicEquals(entry.value, ob.field(entry.name))) return false;
      }
      return true;
    }
    if ((a is JsonObject)) {
      var oa:JsonObject = cast a;
      var bKeys = runtime.DynamicAccess.fields(b);
      if (oa.length != bKeys.length) return false;
      for (index in 0...oa.length) {
        var entry = oa.fieldAt(index);
        if (!runtime.DynamicAccess.hasField(b, entry.name)) return false;
        if (!dynamicEquals(entry.value, runtime.DynamicAccess.field(b, entry.name))) return false;
      }
      return true;
    }
    if ((b is JsonObject)) {
      var ob:JsonObject = cast b;
      var aKeys = runtime.DynamicAccess.fields(a);
      if (aKeys.length != ob.length) return false;
      for (index in 0...ob.length) {
        var entry = ob.fieldAt(index);
        if (!runtime.DynamicAccess.hasField(a, entry.name)) return false;
        if (!dynamicEquals(runtime.DynamicAccess.field(a, entry.name), entry.value)) return false;
      }
      return true;
    }
    var aKeys = runtime.DynamicAccess.fields(a);
    var bKeys = runtime.DynamicAccess.fields(b);
    if (aKeys.length != bKeys.length) return false;
    for (key in aKeys) {
      if (!runtime.DynamicAccess.hasField(b, key)) return false;
      if (!dynamicEquals(runtime.DynamicAccess.field(a, key), runtime.DynamicAccess.field(b, key))) return false;
    }
    return true;
  }

  private static function unwrapJsonValue(raw:Dynamic):Dynamic {
    if (!(raw is JsonValue)) return raw;
    var json:JsonValue = cast raw;
    return switch json {
      case Null: null;
      case Bool(flag): flag;
      case Integer(intValue): intValue;
      case Number(floatValue): floatValue;
      case Text(text): text;
      case List(items): items;
      case Object(fields): fields;
    };
  }

  private static function isAbsent(value:Dynamic):Bool
    return value == null || ((value is Float) && !(value is Int) && !Math.isFinite((value:Float)));

  private static function placementEquals(first:Placement, second:Placement):Bool {
    if (second == null) return false;
    var a = first.location.plane;
    var b = second.location.plane;
    return vectorEquals(a.origin, b.origin) && vectorEquals(a.xDirection, b.xDirection) && vectorEquals(a.normal,
      b.normal);
  }

  private static function vectorEquals(first:cadkit.modeling.Vector,
      second:cadkit.modeling.Vector):Bool return first.x == second.x && first.y == second.y && first.z == second.z;

  private static function validateAndNormalize(type:String,
      value:Dynamic, unit:Null<String>, tokenDomain:Null<String>):Dynamic {
    return switch type {
      case TypeBoolean:
        if (!(value is Bool)) throw new ParametricError("boolean property value must be a bool");
        value;
      case TypeInteger:
        if (!(value is Int)
          || !Math.isFinite(cast value)) throw new ParametricError("integer property value must be an integer");
        value;
      case TypeText, TypeToken:
        if (!(value is String)) throw new ParametricError("text property value must be a string");
        value;
      case QuantityKind.Scalar, QuantityKind.Length, QuantityKind.Angle, QuantityKind.Area, QuantityKind.Volume:
        if (!(value is Int) && !(value is Float)) throw new ParametricError("quantity property value must be numeric");
        if (unit == null) throw new ParametricError("quantity property needs a unit");
        var numeric:Float = cast value;
        UnitConversion.validateUnit(type, unit);
        if (!Math.isFinite(numeric)) throw new ParametricError("quantity property value must be finite");
        numeric;
      case TypeElementReference:
        validateReference(value, PersistentReference.ElementTarget);
      case TypeDefinitionReference:
        validateReference(value, PersistentReference.DefinitionTarget);
      case TypeFeatureReference:
        validateReference(value, PersistentReference.FeatureTarget);
      case TypePlacement:
        if (!(value is Placement)) throw new ParametricError("placement property value must be a placement");
        value;
      default:
        // Unknown types remain inspectable and round-trip without a registered domain schema.
        value;
    };
  }

  private static function validateReference(value:Dynamic, expectedType:String):Dynamic {
    if (!(value is PersistentReference))
      throw new ParametricError("persistent reference property value must be a typed reference");
    var reference:PersistentReference = cast value;
    if (reference.targetType
      != expectedType) throw new ParametricError("persistent reference property has the wrong target type");
    return reference;
  }
}

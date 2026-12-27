package cadkit.parametric;

import std.json.JsonValue;

/**
 * What a property holds, by its type: a Bool, Int, String or Float, a `PersistentReference`, a `Placement`, or for a type
 * this layer does not know the `JsonValue` it was given.
 */
abstract TypedPropertyValue(Any) from Bool from Int from Float from String from PersistentReference from Placement from JsonValue to Any {
  public function asBool():Bool {
    if (this is Bool) return this;
    throw new ParametricError("property value is not a boolean");
  }

  public function asInt():Int {
    if (this is Int) return this;
    throw new ParametricError("property value is not an integer");
  }

  public function asFloat():Float {
    if (this is Float) return this;
    if (this is Int) return this;
    throw new ParametricError("property value is not a number");
  }

  public function asString():String {
    if (this is String) return this;
    throw new ParametricError("property value is not a string");
  }

  public function asReference():PersistentReference {
    if (this is PersistentReference) return this;
    throw new ParametricError("property value is not a persistent reference");
  }

  public function asPlacement():Placement {
    if (this is Placement) return this;
    throw new ParametricError("property value is not a placement");
  }
}

/** Schema-independent, persistent value attached to an element or definition. */
class TypedProperty {
  public static inline final TypeBoolean:String = "boolean";
  public static inline final TypeInteger:String = "integer";
  public static inline final TypeText:String = "text";
  public static inline final TypeToken:String = "token";
  public static inline final TypeElementReference:String = "element-reference";
  public static inline final TypeDefinitionReference:String = "definition-reference";
  public static inline final TypeFeatureReference:String = "feature-reference";
  public static inline final TypePlacement:String = "placement";

  public final name:String;
  public final type:String;
  public final unit:Null<String>;
  public final tokenDomain:Null<String>;
  /** Extra JSON-compatible data is retained even when the property's schema is unknown. */
  public final metadata:Null<JsonValue>;
  public final value:TypedPropertyValue;

  /** `value` is checked against `type`; for an unknown type it and `metadata` may be any JSON-compatible value. */
  public function new(name:String, type:String, value:Null<Any>, ?unit:String, ?tokenDomain:String, ?metadata:Any) {
    if (name == null || name.trim() == "") throw new ParametricError("property name must not be empty");
    if (type == null || type.trim() == "") throw new ParametricError("property type must not be empty");
    if (tokenDomain != null
      && tokenDomain.trim() == "") {
      throw new ParametricError("property token domain must not be empty");
    }
    this.name = name;
    this.type = type;
    this.unit = unit;
    this.tokenDomain = tokenDomain;
    this.metadata = metadata == null ? null : DocumentCodec.toJsonValue(metadata);
    this.value = validateAndNormalize(type, value ?? JsonValue.Null, unit, tokenDomain);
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
      || type != other.type || unit != other.unit || tokenDomain != other.tokenDomain
      || !jsonEquals(metadata ?? JsonValue.Null,
      other.metadata ?? JsonValue.Null)) {
      return false;
    }
    if (value is PersistentReference)
      return (other.value is PersistentReference) && value.equals(other.value);
    if (value is Placement)
      return (other.value is Placement) && placementEquals(value, other.value);
    if ((value is String) || (value is Bool) || (value is Int)
      || (value is Float)) {
      return value == other.value;
    }
    return jsonEquals(DocumentCodec.toJsonValue(value), DocumentCodec.toJsonValue(other.value));
  }

  private static function jsonEquals(first:JsonValue, second:JsonValue):Bool return switch [first, second] {
    case [Null, Null]:
      true;
    case [Null, Number(fb)]:
      !Math.isFinite(fb);
    case [Number(fa), Null]:
      !Math.isFinite(fa);
    case [Bool(a), Bool(b)]:
      a == b;
    case [Integer(a), Integer(b)]:
      a == b;
    case [Integer(a), Number(b)]:
      '$a' == '$b';
    case [Number(a), Integer(b)]:
      '$a' == '$b';
    case [Number(a), Number(b)]:
      !Math.isFinite(a) ? !Math.isFinite(b) : a == b;
    case [Text(a), Text(b)]:
      a == b;
    case [List(a), List(b)]:
      if (a.length != b.length) {
        false;
      }
      else {
        var matched = true;
        for (index in 0...a.length) {
          if (!jsonEquals(a[index], b[index])) {
            matched = false;
            break;
          }
        }
        matched;
      }
    case [Object(a), Object(b)]:
      if (a.length != b.length) {
        false;
      }
      else {
        var matched = true;
        for (index in 0...a.length) {
          var entry = a.fieldAt(index);
          var other = b.field(entry.name);
          if (other == null || !jsonEquals(entry.value, other)) {
            matched = false;
            break;
          }
        }
        matched;
      }
    case _:
      false;
  };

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
      value:Any, unit:Null<String>, _tokenDomain:Null<String>):TypedPropertyValue {
    return switch type {
      case TypeBoolean:
        if (!(value is Bool)) throw new ParametricError("boolean property value must be a bool");
        value;
      case TypeInteger:
        if (!(value is Int)) throw new ParametricError("integer property value must be an integer");
        value;
      case TypeText, TypeToken:
        if (!(value is String)) throw new ParametricError("text property value must be a string");
        value;
      case QuantityKind.Scalar, QuantityKind.Length, QuantityKind.Angle, QuantityKind.Area, QuantityKind.Volume:
        if (!(value is Float)) throw new ParametricError("quantity property value must be numeric");
        if (unit == null) throw new ParametricError("quantity property needs a unit");
        var numeric:Float = value;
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
        DocumentCodec.toJsonValue(value);
    };
  }

  private static function validateReference(value:Any, expectedType:String):PersistentReference {
    var reference = value as? PersistentReference
      ?? throw new ParametricError("persistent reference property value must be a typed reference");
    if (reference.targetType
      != expectedType) {
      throw new ParametricError("persistent reference property has the wrong target type");
    }
    return reference;
  }
}

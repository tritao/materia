package cadkit.parametric;

import std.Observable;
import std.collections.ReadonlyArray;
import std.json.JsonValue;

/** What a definition input or an instance override holds: a Bool, an Int, a Float in canonical units, or a text or token String. */
abstract DefinitionValue(Any) from Bool from Int from Float from String to Any {
  /** The scalar a document's JSON holds; a null, list or object is not an input value. */
  public static function fromJson(value:JsonValue):DefinitionValue return switch value {
    case Bool(flag): flag;
    case Integer(number): if (number >= -2147483648 && number <= 2147483647) number.toInt() else number.toFloat();
    case Number(number): number;
    case Text(text): text;
    case Null | List(_)
      | Object(_): throw new ParametricError("a definition value must be a bool, a number or a string");
  };

  /** The number a numeric input holds. */
  public function toFloat():Float {
    if (this is Float) return this;
    if (this is Int) return this;
    throw new ParametricError("definition value is not a number");
  }

  /** The boolean a boolean input holds. */
  public function toBool():Bool {
    if (this is Bool) return this;
    throw new ParametricError("definition value is not a boolean");
  }

  /** The integer an integer input holds. */
  public function toInt():Int {
    if (this is Int) return this;
    throw new ParametricError("definition value is not an integer");
  }

  /** The text or token string a string input holds. */
  public function toText():String {
    if (this is String) return this;
    throw new ParametricError("definition value is not text");
  }
}

/** One editable definition input, stored in canonical units when numeric. */
class DefinitionInput implements Observable {
  public final name:String;
  public final kind:String;
  public final unit:String;
  public final allowedValues:Null<Array<String>>;
  public private(set) var defaultValue:DefinitionValue;
  /** Whether a user explicitly changed this saved default from its generated value. */
  public private(set) var editedByUser:Bool;

  public function new(name:String,
      kind:String,
      unit:String,
      defaultValue:DefinitionValue,
      ?allowedValues:ReadonlyArray<String>,
      editedByUser:Bool = false) {
    if (name == null
      || name.trim() == "") {
      throw new ParametricError("definition input name must not be empty");
    }
    this.name = name;
    this.kind = switch kind {
      case TypedProperty.TypeBoolean, TypedProperty.TypeInteger, TypedProperty.TypeText, TypedProperty.TypeToken:
        kind;
      default:
        ParameterKind.validate(kind);
    };
    this.unit = isNumericKind(this.kind) ? UnitConversion.validateUnit(this.kind,
      unit) : (this.kind == TypedProperty.TypeInteger ? "count" : "1");
    if (this.kind == TypedProperty.TypeToken) {
      if (allowedValues == null
        || allowedValues.length == 0) {
        throw new ParametricError("token input needs allowed values: " + name);
      }
      var seen = new Map<String, Bool>();
      for (allowed in allowedValues) {
        if (allowed == null || allowed == ""
          || seen.exists(allowed)) {
          throw new ParametricError("token input has invalid allowed values: " + name);
        }
        seen.set(allowed, true);
      }
      this.allowedValues = allowedValues.copy();
    } else {
      if (allowedValues != null) throw new ParametricError("allowed values require a token input: " + name);
      this.allowedValues = null;
    }
    this.editedByUser = editedByUser;
    this.defaultValue = normalize(defaultValue, this.unit);
  }

  public static function boolean(name:String, value:Bool):DefinitionInput return new DefinitionInput(name,
    TypedProperty.TypeBoolean,
    "1",
    value);

  public static function integer(name:String, value:Int):DefinitionInput return new DefinitionInput(name,
    TypedProperty.TypeInteger,
    "count",
    value);

  public static function token(name:String,
      value:String, allowedValues:ReadonlyArray<String>):DefinitionInput return new DefinitionInput(name,
    TypedProperty.TypeToken,
    "1",
    value,
    allowedValues);

  static function isNumericKind(kind:String):Bool return kind != TypedProperty.TypeBoolean
    && kind != TypedProperty.TypeInteger && kind != TypedProperty.TypeToken && kind != TypedProperty.TypeText;

  public function isNumeric():Bool return isNumericKind(kind);

  /** The default in the input's own unit, as it was authored. */
  public function authoredValue():DefinitionValue
    return isNumeric() ? UnitConversion.fromCanonical(defaultValue.toFloat(), kind, unit) : defaultValue;

  public function normalize(value:DefinitionValue, ?sourceUnit:String):DefinitionValue {
    if (isNumeric()) {
      if (!(value is Int) && !(value is Float)) throw new ParametricError("numeric input requires a number: " + name);
      return UnitConversion.toCanonical(value.toFloat(), kind, sourceUnit ?? unit);
    }
    if (sourceUnit != null && sourceUnit != unit) throw new ParametricError("unit is not valid for input: " + name);
    switch kind {
      case TypedProperty.TypeBoolean:
        if (!(value is Bool)) throw new ParametricError("boolean input requires a bool: " + name);
      case TypedProperty.TypeInteger:
        if (!(value is Int)) throw new ParametricError("integer input requires an integer: " + name);
      case TypedProperty.TypeText:
        if (!(value is String)) throw new ParametricError("text input requires a string: " + name);
      case TypedProperty.TypeToken:
        var allowed = allowedValues;
        if (!(value is String) || allowed == null
          || !allowed.contains(value)) {
          throw new ParametricError("token is outside allowed values: " + name);
        }
    }
    return value;
  }

  public function restore(value:DefinitionValue, editedByUser:Bool):Void {
    defaultValue = value;
    this.editedByUser = editedByUser;
  }
}

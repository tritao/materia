package cadkit.sketch.edit;

import cadkit.parametric.ExpressionValue;
import cadkit.parametric.ParameterExpression;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.UnitConversion;
import cadkit.sketch.SketchNumbers;

/**
	What a user types into a dimension field, understood without any
	widget: `42`, `42 mm`, `1.5 in + 2`, `width / 2`, `45 deg`, or `x = 42 mm` (a new named parameter).
	A bare number is in the sketch's length unit, or in degrees for an angle. The result is canonical
	(millimetres or radians), plus the expression text when the value depends on named parameters, so
	the caller can bind it rather than store a number.
*/
class DimensionInput {
  /** The value in millimetres or radians; meaningful only when `error` is null. */
  public final canonical:Float;
  /** The same value in the sketch's length unit, or degrees for an angle: what the field shows back. */
  public final shown:Float;
  /** The text to store as an expression, or null for a plain number. */
  public final expression:Null<String>;
  /** The parameter to create or set (`x = 42 mm`), or null. */
  public final name:Null<String>;
  /** Named parameters the value depends on. */
  public final dependencies:Array<String>;
  /** Why the text was not understood, or null. */
  public final error:Null<String>;

  private function new(canonical:Float, shown:Float, expression:Null<String>, name:Null<String>,
      dependencies:Array<String>, error:Null<String>) {
    this.canonical = canonical;
    this.shown = shown;
    this.expression = expression;
    this.name = name;
    this.dependencies = dependencies;
    this.error = error;
  }

  public var ok(get, never):Bool;

  private function get_ok():Bool
    return error == null;

  /**
		`kind` is `ParameterKind.Length` or `ParameterKind.Angle`; `units` is the sketch's length unit;
		`resolve` finds a named parameter's canonical value (null for an unknown name).
	*/
  public static function parse(text:String, kind:String, units:String,
      ?resolve:String->Null<ExpressionValue>):DimensionInput {
    if (kind == ParameterKind.Count)
      return parseCount(text, resolve);
    if (kind != ParameterKind.Length && kind != ParameterKind.Angle)
      return failure("a dimension is a length or an angle");
    var source = text == null ? "" : StringTools.trim(text);
    if (source == "")
      return failure("type a value");
    var name:Null<String> = null;
    var assignment = std.regex.Regex.compile("^([A-Za-z_][A-Za-z0-9_.]*)\\s*=\\s*(.*)$").unwrap().find(source);
    if (assignment != null) {
      name = assignment.group(1);
      var rhs = assignment.group(2);
      source = rhs == null ? "" : StringTools.trim(rhs);
      if (source == "")
        return failure("type a value after " + name + " =");
    }
    try {
      var expression = new ParameterExpression(source);
      // Names first: an unknown or self-referencing name would otherwise show up as a confusing type error.
      if (name != null && expression.dependencies.indexOf(name) >= 0)
        return failure(name + " cannot depend on itself");
      for (dependency in expression.dependencies)
        if (resolve == null || resolve(dependency) == null)
          return failure("unknown parameter " + dependency);
      var value = expression.evaluate(function(identifier:String):ExpressionValue {
        var resolver = resolve;
        var found = resolver == null ? null : resolver(identifier);
        return found == null ? new ExpressionValue(1, ParameterKind.Scalar) : found;
      });
      var canonical:Float;
      if (value.kind == ParameterKind.Scalar) {
        // A bare number: the sketch's unit, or degrees.
        canonical = kind == ParameterKind.Angle
          ? value.value * Math.PI / 180.0 : UnitConversion.toCanonical(value.value, ParameterKind.Length, units);
      } else if (value.kind == kind) {
        canonical = value.value;
      } else {
        return failure("expected " + (kind == ParameterKind.Angle ? "an angle" : "a length") + ", got "
          + describe(value.kind));
      }
      var shown = kind == ParameterKind.Angle ? canonical * 180.0 / Math.PI : UnitConversion.fromCanonical(canonical,
        ParameterKind.Length, units);
      // Only a value that follows other parameters is kept as an expression; "42 mm" is just 42 mm.
      var stored:Null<String> = expression.dependencies.length > 0 ? source : null;
      return new DimensionInput(canonical, shown, stored, name, expression.dependencies.copy(), null);
    } catch (error:Dynamic) {
      return failure(Std.string(error));
    }
  }

  /** A whole number of things (the sides of a polygon): `6`, or an expression that comes to a whole number. */
  private static function parseCount(text:String, resolve:Null<String->Null<ExpressionValue>>):DimensionInput {
    var source = text == null ? "" : StringTools.trim(text);
    if (source == "")
      return failure("type a value");
    try {
      var expression = new ParameterExpression(source);
      for (dependency in expression.dependencies)
        if (resolve == null || resolve(dependency) == null)
          return failure("unknown parameter " + dependency);
      var value = expression.evaluate(function(identifier:String):ExpressionValue {
        var resolver = resolve;
        var found = resolver == null ? null : resolver(identifier);
        return found == null ? new ExpressionValue(1, ParameterKind.Scalar) : found;
      });
      if (value.kind != ParameterKind.Scalar && value.kind != ParameterKind.Count)
        return failure("expected a whole number, got " + describe(value.kind));
      if (value.value != SketchNumbers.round(value.value) || value.value < 1)
        return failure("expected a whole number of one or more");
      return new DimensionInput(value.value, value.value, expression.dependencies.length > 0 ? source : null, null,
        expression.dependencies.copy(), null);
    } catch (error:Dynamic) {
      return failure(Std.string(error));
    }
  }

  private static function describe(kind:String):String
    return switch kind {
      case ParameterKind.Length: "a length";
      case ParameterKind.Angle: "an angle";
      case ParameterKind.Area: "an area";
      case ParameterKind.Volume: "a volume";
      default: "a number";
    };

  private static function failure(message:String):DimensionInput
    return new DimensionInput(0, 0, null, null, [], message);
}

package materia.cad.sketch.edit;

import materia.cad.parametric.ExpressionValue;
import materia.cad.parametric.ParameterExpression;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.UnitConversion;
import materia.cad.sketch.SketchNumbers;
import materia.project.Patterns;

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

  public var ok:Bool {
    get return error == null;
  }

  /**
    `kind` is `ParameterKind.Length` or `ParameterKind.Angle`; `units` is the sketch's length unit;
    `resolve` finds a named parameter's canonical value (null for an unknown name).
   */
  public static function parse(text:String, kind:String, units:String,
      ?resolve:(String) -> Null<ExpressionValue>):DimensionInput {
    if (kind == ParameterKind.Count)
      return parseCount(text, resolve);
    if (kind != ParameterKind.Length && kind != ParameterKind.Angle)
      return failure("a dimension is a length or an angle");
    var source = text?.trim() ?? "";
    if (source == "")
      return failure("type a value");
    var name:Null<String> = null;
    final assignment = Patterns.compile("^([A-Za-z_][A-Za-z0-9_.]*)\\s*=\\s*(.*)$").find(source);
    if (assignment != null) {
      name = assignment.group(1);
      final rhs = assignment.group(2);
      source = rhs?.trim() ?? "";
      if (source == "")
        return failure("type a value after " + name + " =");
    }
    try {
      final expression = ParameterExpression(source);
      // Names first: an unknown or self-referencing name would otherwise show up as a confusing type error.
      if (name != null && expression.dependencies.contains(name))
        return failure(name + " cannot depend on itself");
      for (dependency in expression.dependencies) {
        if (resolve == null || resolve(dependency) == null)
          return failure("unknown parameter " + dependency);
      }
      final value = expression.evaluate(function(identifier:String):ExpressionValue {
        final resolver = resolve;
        final found = resolver == null ? null : resolver(identifier);
        return found ?? ExpressionValue(1, ParameterKind.Scalar);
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
      final shown = kind == ParameterKind.Angle ? canonical * 180.0 / Math.PI : UnitConversion.fromCanonical(canonical,
        ParameterKind.Length, units);
      // Only a value that follows other parameters is kept as an expression; "42 mm" is just 42 mm.
      final stored:Null<String> = expression.dependencies.length > 0 ? source : null;
      return DimensionInput(canonical, shown, stored, name, expression.dependencies.copy(), null);
    } catch (error:Exception) {
      return failure('$error');
    }
  }

  /** A whole number of things (the sides of a polygon): `6`, or an expression that comes to a whole number. */
  private static function parseCount(text:String, resolve:Null<(String) -> Null<ExpressionValue>>):DimensionInput {
    final source = text?.trim() ?? "";
    if (source == "")
      return failure("type a value");
    try {
      final expression = ParameterExpression(source);
      for (dependency in expression.dependencies) {
        if (resolve == null || resolve(dependency) == null)
          return failure("unknown parameter " + dependency);
      }
      final value = expression.evaluate(function(identifier:String):ExpressionValue {
        final resolver = resolve;
        final found = resolver == null ? null : resolver(identifier);
        return found ?? ExpressionValue(1, ParameterKind.Scalar);
      });
      if (value.kind != ParameterKind.Scalar && value.kind != ParameterKind.Count)
        return failure("expected a whole number, got " + describe(value.kind));
      if (value.value != SketchNumbers.round(value.value) || value.value < 1)
        return failure("expected a whole number of one or more");
      return DimensionInput(value.value, value.value, expression.dependencies.length > 0 ? source : null, null,
        expression.dependencies.copy(), null);
    } catch (error:Exception) {
      return failure('$error');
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
    return DimensionInput(0, 0, null, null, [], message);
}

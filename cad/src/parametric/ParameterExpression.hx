package materia.cad.parametric;

import std.text.Utf8Bytes;

/**
 * Small dimensional expression parser supporting identifiers, +, -, *, /, and parentheses. A number may
 * carry a unit (`10 mm`, `2.5in`, `45 deg`): it is then a length in canonical millimetres or an angle in radians.
 */
class ParameterExpression {
  public final dependencies:Array<String>;

  private final bytes:Utf8Bytes;
  private var index:Int;
  private var lookup:(String) -> ExpressionValue;

  public function new(public final source:String) {
    if (source == null
      || source.trim() == "") {
      throw ParametricError("parameter expression must not be empty");
    }
    bytes = source.utf8Bytes();
    dependencies = [];
    index = 0;
    lookup = name -> ExpressionValue(0, ParameterKind.Scalar);
    parse(name -> {
      if (!dependencies.contains(name)) dependencies.push(name);
      return ExpressionValue(1, ParameterKind.Scalar);
    }, false);
  }

  public function evaluate(resolve:(String) -> ExpressionValue):ExpressionValue {
    return parse(resolve, true);
  }

  private function byteAt(pos:Int):Int {
    return pos >= 0 && pos < bytes.length ? bytes.get(pos) : -1;
  }

  private function parse(resolve:(String) -> ExpressionValue, dimensional:Bool):ExpressionValue {
    index = 0;
    lookup = resolve;
    final result = addition(dimensional);
    skipSpace();
    if (index != bytes.length) throw ParametricError("unexpected expression token at " + index);
    if (dimensional
      && !Math.isFinite(result.value)) {
      throw ParametricError("parameter expression produced a non-finite value");
    }
    return result;
  }

  private function addition(dimensional:Bool):ExpressionValue {
    var left = multiplication(dimensional);
    while (true) {
      skipSpace();
      var operator = "";
      if (take("+".code)) operator = "+";
      else if (take("-".code)) operator = "-";
      else return left;
      final right = multiplication(dimensional);
      if (dimensional
        && left.kind != right.kind) {
        throw ParametricError("expression addition requires matching parameter types");
      }
      left = dimensional ? ExpressionValue(operator == "+" ? left.value + right.value : left.value - right.value,
        left.kind) : ExpressionValue(1,
        ParameterKind.Scalar);
    }
  }

  private function multiplication(dimensional:Bool):ExpressionValue {
    var left = unary(dimensional);
    while (true) {
      skipSpace();
      var operator = "";
      if (take("*".code)) operator = "*";
      else if (take("/".code)) operator = "/";
      else return left;
      final right = unary(dimensional);
      final kind = dimensional ? combinedKind(left.kind, right.kind, operator) : ParameterKind.Scalar;
      left = dimensional ? ExpressionValue(operator == "*" ? left.value * right.value : left.value / right.value,
        kind) : ExpressionValue(1,
        ParameterKind.Scalar);
    }
  }

  private function unary(dimensional:Bool):ExpressionValue {
    skipSpace();
    if (take("-".code)) {
      final value = unary(dimensional);
      return ExpressionValue(-value.value, value.kind);
    }
    if (take("+".code)) return unary(dimensional);
    return primary(dimensional);
  }

  private function primary(dimensional:Bool):ExpressionValue {
    skipSpace();
    if (take("(".code)) {
      final value = addition(dimensional);
      skipSpace();
      if (!take(")".code)) throw ParametricError("parameter expression is missing a closing parenthesis");
      return value;
    }
    final start = index;
    final first = byteAt(index);
    if (isDigit(first) || (first == 46 && isDigit(byteAt(index + 1)))) {
      while (isDigit(byteAt(index))) index++;
      if (byteAt(index) == 46) {
        index++;
        while (isDigit(byteAt(index))) index++;
      }
      final exponent = byteAt(index);
      if (exponent == 69 || exponent == 101) {
        index++;
        final sign = byteAt(index);
        if (sign == 43 || sign == 45) index++;
        final exponentStart = index;
        while (isDigit(byteAt(index))) index++;
        if (index == exponentStart) throw ParametricError("invalid expression number");
      }
      if (byteAt(index) == 46) throw ParametricError("invalid expression number");
      final number = Float.parse(source.slice(bytes.textIndex(start),
        bytes.textIndex(index)).trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(number)) throw ParametricError("invalid expression number");
      return withUnit(number);
    }
    final identifierStart = byteAt(index);
    if (!isLetter(identifierStart)
      && identifierStart != 95) {
      throw ParametricError("expected expression value at " + index);
    }
    while (index < bytes.length) {
      final code = bytes.get(index);
      if ((code >= 65 && code <= 90)
        || (code >= 97 && code <= 122) || (code >= 48 && code <= 57) || code == 95 || code == 46) {
        index++;
      }
      else {
        break;
      }
    }
    if (index == start) throw ParametricError("expected expression value at " + index);
    return lookup(source.slice(bytes.textIndex(start), bytes.textIndex(index)));
  }

  /** The number as written: scalar, or a length or angle when a unit follows it (after at most spaces). */
  private function withUnit(number:Float):ExpressionValue {
    final before = index;
    skipSpace();
    final wordStart = index;
    while (isLetter(byteAt(index))) index++;
    final word = source.slice(bytes.textIndex(wordStart), bytes.textIndex(index));
    // A letter run that continues into digits or an underscore is an identifier, not a unit.
    final next = byteAt(index);
    final factor:Null<Float> = word == "" || isDigit(next) || next == 95 || next == 46 ? null : unitFactor(word);
    if (factor == null) {
      index = before;
      return ExpressionValue(number, ParameterKind.Scalar);
    }
    return ExpressionValue(number * factor,
      word == "deg" || word == "rad" ? ParameterKind.Angle : ParameterKind.Length);
  }

  /** Canonical (millimetres or radians) per unit, or null for a word that is not a unit. */
  private static function unitFactor(word:String):Null<Float> {
    return switch word {
      case "mm": 1.0;
      case "cm": 10.0;
      case "m": 1000.0;
      case "in": 25.4;
      case "ft": 304.8;
      case "deg": Math.PI / 180.0;
      case "rad": 1.0;
      default: null;
    };
  }

  private static function isDigit(code:Int):Bool {
    return code >= 48 && code <= 57;
  }

  private static function isLetter(code:Int):Bool {
    return (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
  }

  private static function combinedKind(left:String, right:String, operator:String):String {
    if (operator == "*") {
      if (left == ParameterKind.Scalar) return right;
      if (right == ParameterKind.Scalar) return left;
      if (left == ParameterKind.Count) return right;
      if (right == ParameterKind.Count) return left;
      if (left == ParameterKind.Length && right == ParameterKind.Length) return ParameterKind.Area;
      if ((left == ParameterKind.Area && right == ParameterKind.Length)
        || (left == ParameterKind.Length && right == ParameterKind.Area)) {
        return ParameterKind.Volume;
      }
    } else {
      if (right == ParameterKind.Scalar || right == ParameterKind.Count) return left;
      if (left == right) return ParameterKind.Scalar;
      if (left == ParameterKind.Area && right == ParameterKind.Length) return ParameterKind.Length;
      if (left == ParameterKind.Volume && right == ParameterKind.Length) return ParameterKind.Area;
      if (left == ParameterKind.Volume && right == ParameterKind.Area) return ParameterKind.Length;
    }
    throw ParametricError("unsupported parameter types in expression: " + left + " " + operator + " " + right);
  }

  private function skipSpace():Void {
    while (index < bytes.length) {
      final c = bytes.get(index);
      if (c == 32 || (c >= 9 && c <= 13)) index++;
      else break;
    }
  }

  private function take(code:Int):Bool {
    if (byteAt(index) != code) return false;
    index++;
    return true;
  }
}

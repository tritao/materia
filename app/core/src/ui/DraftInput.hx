package app.core.ui;

import haxeon.ui.core.UiKey;
import materia.spatial.LengthUnit;
import std.collections.ReadonlyArray;

/**
 * A parsed Value Control Box entry typed during a drag gesture.
 * `VcbValue` is an exact distance (`unit` null means the document's length unit),
 * `VcbRepeat` repeats the dragged copy at the dragged spacing (`*5`, `5x`, `x5`), and
 * `VcbDivide` divides the dragged span evenly into `count` instances (`/5`, `5/`).
 */
enum VcbCommand {
  VcbValue(amount:Float, ?unit:String);
  VcbRepeat(count:Int);
  VcbDivide(count:Int);
}

class DraftInput {
  /** Largest `*N` / `/N` count accepted, so a stray keypress cannot spawn an unbounded pattern. */
  public static inline final MAX_VCB_COUNT:Int = 1000;

  static final VCB_UNITS:ReadonlyArray<String> = ["mm", "cm", "m", "in", "ft"];

  public static function integer(value:String):Result<Int, String> return Int.parse(value)
    .mapErr(_ -> "Expected an integer");
  /** A signed scalar, allowing partial input while the gesture is active. */
  public static function decimal(text:String, key:UiKey):Null<String> {
    if (key == UiKey.Backspace) {
      return text == "" ? "" : text.slice(text.startIndex(),
        text.indexBefore(text.endIndex()));
    }
    if (key == UiKey.Minus || key == UiKey.KpSubtract)
      return text.startsWith("-") ? text.removePrefix("-") : "-" + text;
    if (key == UiKey.Period || key == UiKey.Comma) return text.contains(".") ? text : text + ".";
    final code = key.rawValue;
    final zero = UiKey.Value0.rawValue;
    final keypad = UiKey.Kp0.rawValue;
    final digit = code >= keypad ? code - keypad : code - zero;
    if (digit < 0 || digit > 9) return null;
    return text.codePointCount() < 12 ? text + '${digit}' : text;
  }

  /** Return null for unrelated keys so tool shortcuts still work. */
  public static function type(text:String, key:UiKey):Null<String> {
    if (key == UiKey.Backspace) {
      return text == "" ? null : text.slice(text.startIndex(),
        text.indexBefore(text.endIndex()));
    }
    final component = text.splitOnceLast(",")?.after ?? text;
    if (key == UiKey.Comma) return text.contains(",") ? text : text + ",";
    if (key == UiKey.Minus || key == UiKey.KpSubtract) return component == "" ? text + "-" : text;
    if (key == UiKey.M) return component == "" || component.endsWith("mm") ? null : text + "m";
    if (component.endsWith("m")) return null;
    if (key == UiKey.Period) return component.contains(".") ? text : text + ".";
    final code = key.rawValue;
    final zero = UiKey.Value0.rawValue;
    final keypad = UiKey.Kp0.rawValue;
    final digit = code >= keypad ? code - keypad : code - zero;
    if (digit < 0 || digit > 9) return null;
    return component.codePointCount() < 12 ? text + '${digit}' : text;
  }

  /**
   * Parse a complete VCB entry: a signed decimal with an optional unit (`25`, `-12.5`, `25mm`,
   * `1.5cm`, `1in`), a repeat (`*5`, `5*`, `5x`, `x5`) or a divide (`/5`, `5/`). Counts must be
   * 2..`MAX_VCB_COUNT`. Surrounding whitespace and a space before the unit are allowed and letters are
   * case-insensitive; anything else
   * (including `*1`, `/0`, `5mmx`, or non-finite values) answers null.
   */
  public static function parseVcb(text:String):Null<VcbCommand> {
    final words = text.replace("\t", " ").toLowerCase().split(" ").filter(word -> word != "");
    // Whitespace may only separate a number from its unit (`25 mm`), never join two numbers.
    if (words.length == 0 || words.length > 2) return null;
    if (words.length == 2 && !VCB_UNITS.contains(words[1])) return null;
    final entry = words.join("");
    for (op in ["*", "x"]) {
      if (entry.startsWith(op)) return vcbCount(entry.removePrefix(op), VcbRepeat);
      if (entry.endsWith(op)) return vcbCount(entry.removeSuffix(op), VcbRepeat);
    }
    if (entry.startsWith("/")) return vcbCount(entry.removePrefix("/"), VcbDivide);
    if (entry.endsWith("/")) return vcbCount(entry.removeSuffix("/"), VcbDivide);
    var unit:Null<String> = null;
    var number = entry;
    for (candidate in VCB_UNITS) {
      if (entry.endsWith(candidate)) {
        unit = candidate;
        number = entry.removeSuffix(candidate);
        break;
      }
    }
    final amount = vcbDecimal(number);
    if (amount == null) return null;
    return unit == null ? VcbValue(amount) : VcbValue(amount, unit);
  }

  /** Millimetres for a `VcbValue`, reading a unitless amount in `defaultUnit`; null for other commands. */
  public static function vcbMillimetres(command:VcbCommand, defaultUnit:String = "mm"):Null<Float> {
    return switch command {
      case VcbValue(amount, unit):
        final scale = LengthUnit.tryMillimetresPerUnit(unit ?? defaultUnit);
        scale == null ? null : amount * scale;
      case VcbRepeat(_) | VcbDivide(_): null;
    };
  }

  /**
   * Append `key` to a partially typed VCB entry, accepting only text that can still become a
   * valid `parseVcb` entry. Main-row `Shift+8` types `*`. Answers null for keys unrelated to the
   * VCB (and Backspace on empty text) so tool shortcuts still work.
   */
  public static function vcbKey(current:String, key:UiKey, shift:Bool = false):Null<String> {
    if (key == UiKey.Backspace) {
      return current == "" ? null : current.slice(current.startIndex(), current.indexBefore(current.endIndex()));
    }
    final ch = vcbChar(key, shift);
    if (ch == null) return null;
    if (ch == "-") {
      if (isVcbCount(current)) return current;
      return current.startsWith("-") ? current.removePrefix("-") : "-" + current;
    }
    final next = current + ch;
    return next.codePointCount() <= 16 && isPartialVcb(next) ? next : current;
  }

  static function vcbChar(key:UiKey, shift:Bool):Null<String> {
    if (shift) return key == UiKey.Value8 ? "*" : null;
    return switch key {
      case UiKey.KpMultiply: "*";
      case UiKey.X: "x";
      case UiKey.Slash | UiKey.KpDivide: "/";
      case UiKey.Minus | UiKey.KpSubtract: "-";
      case UiKey.Period | UiKey.Comma | UiKey.KpDecimal: ".";
      case UiKey.M: "m";
      case UiKey.C: "c";
      case UiKey.I: "i";
      case UiKey.N: "n";
      case UiKey.F: "f";
      case UiKey.T: "t";
      default:
        final code = key.rawValue;
        final keypad = UiKey.Kp0.rawValue;
        final digit = code >= keypad ? code - keypad : code - UiKey.Value0.rawValue;
        digit < 0 || digit > 9 ? null : '${digit}';
    };
  }

  static function isVcbCount(text:String):Bool
    return text.startsWith("*") || text.startsWith("x") || text.startsWith("/") || text.endsWith("*")
      || text.endsWith("x") || text.endsWith("/");

  /** Whether `text` is a prefix of some valid VCB entry. */
  static function isPartialVcb(text:String):Bool {
    for (op in ["*", "x", "/"]) {
      if (text.startsWith(op)) return isDigits(text.removePrefix(op));
      if (text.endsWith(op)) {
        final count = text.removeSuffix(op);
        return count != "" && isDigits(count);
      }
    }
    var digits = text.removePrefix("-");
    var suffix = "";
    var index = digits.startIndex();
    while (index.isBefore(digits.endIndex())) {
      final code = digits.codePointAt(index);
      if (code >= "a".code && code <= "z".code) {
        suffix = digits.slice(index);
        digits = digits.slice(digits.startIndex(), index);
        break;
      }
      index = digits.indexAfter(index);
    }
    if (digits.split(".").length > 2 || !isDigits(digits.replace(".", ""))) return false;
    if (suffix == "") return true;
    if (digits.replace(".", "") == "") return false;
    return VCB_UNITS.exists(unit -> unit.startsWith(suffix));
  }

  static function isDigits(text:String):Bool {
    for (code in text.codePoints()) {
      if (code < "0".code || code > "9".code) return false;
    }
    return true;
  }

  static function vcbCount(text:String, make:(Int) -> VcbCommand):Null<VcbCommand> {
    if (text == "" || !isDigits(text)) return null;
    return switch Int.parse(text) {
      case Ok(count) if (count >= 2 && count <= MAX_VCB_COUNT): make(count);
      default: null;
    };
  }

  static function vcbDecimal(text:String):Null<Float> {
    final negative = text.startsWith("-");
    var body = text.removePrefix("-");
    if (body == "" || body == "." || body.split(".").length > 2 || !isDigits(body.replace(".", ""))) return null;
    if (body.startsWith(".")) body = "0" + body;
    if (body.endsWith(".")) body += "0";
    return switch Float.parse(body) {
      case Ok(value) if (Math.isFinite(value)): negative ? -value : value;
      default: null;
    };
  }
}

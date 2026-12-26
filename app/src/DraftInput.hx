package app;

import haxeon.ui.core.UiKey;
import std.Observable;

class DraftInput {
  public static function integer(value:String):Result<Int, String> return Int.parse(value)
    .mapErr(_ -> "Expected an integer");
  /** A signed scalar, allowing partial input while the gesture is active. */
  public static function decimal(text:String, key:UiKey):Null<String> {
    if (key == UiKey.Backspace) return text == "" ? "" : text.slice(text.startIndex(),
      text.indexBefore(text.endIndex()));
    if (key == UiKey.Minus || key == UiKey.KpSubtract)
      return text.startsWith("-") ? text.removePrefix("-") : "-" + text;
    if (key == UiKey.Period || key == UiKey.Comma) return text.contains(".") ? text : text + ".";
    final code = key.rawValue;
    final zero = UiKey.Value0.rawValue, keypad = UiKey.Kp0.rawValue;
    final digit = code >= keypad ? code - keypad : code - zero;
    if (digit < 0 || digit > 9) return null;
    return text.codePointCount() < 12 ? text + '${digit}' : text;
  }

  /** Return null for unrelated keys so tool shortcuts still work. */
  public static function type(text:String, key:UiKey):Null<String> {
    if (key == UiKey.Backspace) return text == "" ? null : text.slice(text.startIndex(),
      text.indexBefore(text.endIndex()));
    final comma = text.findLast(",");
    final component = comma == null ? text : text.slice(text.indexAfter(comma));
    if (key == UiKey.Comma) return text.contains(",") ? text : text + ",";
    if (key == UiKey.Minus || key == UiKey.KpSubtract) return component == "" ? text + "-" : text;
    if (key == UiKey.M) return component == "" || component.endsWith("mm") ? null : text + "m";
    if (component.endsWith("m")) return null;
    if (key == UiKey.Period) return component.contains(".") ? text : text + ".";
    final code = key.rawValue;
    final zero = UiKey.Value0.rawValue, keypad = UiKey.Kp0.rawValue;
    final digit = code >= keypad ? code - keypad : code - zero;
    if (digit < 0 || digit > 9) return null;
    return component.codePointCount() < 12 ? text + '${digit}' : text;
  }
}

/** A size typed in a tool's field: whole millimetres, or metres such as 2.5m. A comma is a decimal point here. */
class SizeInput implements Observable {
  public var text:String;

  public function new(text:String = "") this.text = text;

  /** The size in mm, zero while the field is blank and -1 for an invalid one. */
  public function mm():Int {
    final entry = text.trim();
    return entry == "" ? 0 : archkit.DraftDistance.parse(entry.replace(",", ".").replace(" ", ""));
  }

  /** What the plan reads: whole millimetres, or the text as typed when it is not a size, which the plan refuses. */
  public function digits():String {
    final size = mm();
    return size == 0 ? "" : size < 0 ? text.trim() : '${size}';
  }

  /** What to show beside the field: a converted size, or how to write one. Blank when the text says it all. */
  public function note():String {
    final size = mm();
    if (size < 0) return "Use mm or metres, like 2500 or 2.5m";
    return size == 0 || '${size}' == text.trim() ? "" : "= " + size + " mm";
  }
}

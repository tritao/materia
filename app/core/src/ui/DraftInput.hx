package app.core.ui;

import haxeon.ui.core.UiKey;

class DraftInput {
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
}

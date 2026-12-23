package app;

import haxeon.ui.core.UiKey;

class DraftInput {
  public static function integer(value:String):Result<Int, String> return Int.parse(value)
    .mapErr(_ -> "Expected an integer");
  /** Return null for unrelated keys so tool shortcuts still work. */
  public static function type(text:String, key:UiKey):Null<String> {
    if (key == UiKey.Backspace) return text == "" ? null : text.substr(0, text.length - 1);
    final component = text.substr(text.lastIndexOf(",") + 1);
    if (key == UiKey.Comma) return text.contains(",") ? text : text + ",";
    if (key == UiKey.Minus || key == UiKey.KpSubtract) return component == "" ? text + "-" : text;
    if (key == UiKey.M) return component == "" || component.endsWith("mm") ? null : text + "m";
    if (component.endsWith("m")) return null;
    if (key == UiKey.Period) return component.contains(".") ? text : text + ".";
    final code = key.rawValue;
    final zero = UiKey.Value0.rawValue, keypad = UiKey.Kp0.rawValue;
    final digit = code >= keypad ? code - keypad : code - zero;
    if (digit < 0 || digit > 9) return null;
    return component.length < 12 ? text + '${digit}' : text;
  }
}

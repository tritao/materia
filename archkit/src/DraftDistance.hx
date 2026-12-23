package archkit;

/** A positive whole-millimetre length. A bare number is in mm. */
class DraftDistance {
  public static function parse(text:String):Int {
    final mm = magnitude(text);
    return mm > 0 ? mm : -1;
  }

  static function magnitude(text:String):Int {
    final unit = text.endsWith("mm") ? "mm" : text.endsWith("m") ? "m" : "";
    final value = text.substr(0, text.length - unit.length);
    final digits = unit == "m" ? 3 : 0;
    var decimal = false, places = 0, mm = 0;
    for (i in 0...value.length) {
      final code = value.charCodeAt(i);
      if (code == 46 && !decimal) {
        decimal = true;
        continue;
      }
      if (code < 48 || code > 57) return -1;
      if (decimal && ++places > digits) {
        if (code != 48) return -1;
        continue;
      }
      if (mm > 10000000) return -1;
      mm = mm * 10 + (code - 48);
    }
    if (decimal && places == 0) return -1;
    while (places < digits) {
      if (mm > 10000000) return -1;
      mm *= 10;
      places++;
    }
    return value == "" ? -1 : mm;
  }

  /** Signed plan offsets. Each component has its own optional unit. */
  public static function pair(text:String):Null<{x:Int, y:Int}> {
    final parts = text.split(",");
    if (parts.length != 2) return null;
    final values:Array<Int> = [];
    for (part in parts) {
      final negative = part.startsWith("-");
      final mm = magnitude(negative ? part.substr(1) : part);
      if (mm < 0) return null;
      values.push(negative ? -mm : mm);
    }
    return {x: values[0], y: values[1]};
  }

  public static function project(dx:Float, dy:Float, mm:Int):Null<{x:Int, y:Int}> {
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length == 0 || mm <= 0) return null;
    return {x: Math.round(mm * dx / length), y: Math.round(mm * dy / length)};
  }
}

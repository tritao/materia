package archkit;

/** A positive whole-millimetre length. A bare number is in mm. */
class DraftDistance {
  public static function parse(text:String):Int {
    final mm = magnitude(text);
    return mm > 0 ? mm : -1;
  }

  static function magnitude(text:String):Int {
    final unit = text.endsWith("mm") ? "mm" : text.endsWith("m") ? "m" : "";
    final end = if (unit == "mm") text.indexBefore(text.indexBefore(text.endIndex()))
      else if (unit == "m") text.indexBefore(text.endIndex())
      else text.endIndex();
    final value = text.slice(text.startIndex(), end);
    final digits = unit == "m" ? 3 : 0;
    var decimal = false, places = 0, mm = 0;
    for (code in value.codePoints()) {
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

  public static function signed(text:String):Null<Int> {
    final negative = text.startsWith("-");
    final mm = magnitude(negative || text.startsWith("+") ? text.slice(text.indexAfter(text.startIndex())) : text);
    if (mm < 0) return null;
    return negative ? -mm : mm;
  }

  /** Signed plan offsets. Each component has its own optional unit. */
  public static function pair(text:String):Null<{x:Int, y:Int}> {
    final parts = text.split(",");
    if (parts.length != 2) return null;
    final x = signed(parts[0]), y = signed(parts[1]);
    return x == null || y == null ? null : {x: x, y: y};
  }

  public static function project(dx:Float, dy:Float, mm:Int):Null<{x:Int, y:Int}> {
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length == 0 || mm <= 0) return null;
    return {x: Math.round(mm * dx / length), y: Math.round(mm * dy / length)};
  }
}

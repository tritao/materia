package materia.drawing.dxf;

import std.text.StringBuilder;

/** Shared low-level AutoCAD R12 (`AC1009`) ASCII group-code writer primitives. */
internal class DxfR12 {
  public static function pair(out:StringBuilder, code:Int, value:String):Void {
    out.append('$code\n$value\n');
  }

  public static function number(out:StringBuilder, code:Int, value:Float):Void {
    if (!Math.isFinite(value)) throw "DXF coordinate must be finite";
    pair(out, code, '${value == 0 ? 0.0 : value}');
  }

  public static function rounded(out:StringBuilder, code:Int, value:Float, digits:Int = 3):Void {
    if (!Math.isFinite(value)) throw "DXF coordinate must be finite";
    final r = value.roundTo(digits);
    pair(out, code, '${Math.abs(r) < 1e-9 ? 0.0 : r}');
  }

  public static function normalizeDegrees(deg:Float):Float {
    var a = deg % 360.0;
    if (a < 0.0) a += 360.0;
    return a >= 360.0 ? 0.0 : a;
  }

  public static function radiansToDegrees(rad:Float):Float {
    return normalizeDegrees(rad * 180.0 / Math.PI);
  }

  public static function layer(out:StringBuilder, name:String, color:Int = 7,
      lineType:String = "CONTINUOUS"):Void {
    pair(out, 0, "LAYER");
    pair(out, 2, name);
    pair(out, 70, "0");
    pair(out, 62, '$color');
    pair(out, 6, lineType);
  }

  public static function ltype(out:StringBuilder, name:String, desc:String, pattern:Array<Float>):Void {
    pair(out, 0, "LTYPE");
    pair(out, 2, name);
    pair(out, 70, "0");
    pair(out, 3, desc);
    pair(out, 72, "65");
    pair(out, 73, '${pattern.length}');
    var total = 0.0;
    for (p in pattern) total += Math.abs(p);
    rounded(out, 40, total);
    for (p in pattern) rounded(out, 49, p);
  }
}

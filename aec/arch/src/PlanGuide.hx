package materia.arch;

/** A vertical guide fixes X, a horizontal guide fixes Y. Coordinates are in mm. */
struct PlanGuide {
  public final vertical:Bool;
  public final at:Int;

  public function same(other:PlanGuide):Bool return vertical == other.vertical && at == other.at;

  public static function offset(vertical:Bool, base:Float, text:String):Null<PlanGuide> {
    final value = text.trim();
    final parsed = DraftDistance.signed(value == "" ? "0" : value);
    if (parsed == null) return null;
    final at = Math.fround(base) + parsed;
    if (!Math.isFinite(at) || at < -2147483648.0 || at > 2147483647.0) return null;
    return PlanGuide(vertical, Math.round(at));
  }

  public static function nearest(lines:Array<PlanGuide>, x:Float, y:Float, radius:Float,
      ?vertical:Bool):Null<PlanGuide> {
    var found:Null<PlanGuide> = null;
    var best = radius;
    for (line in lines) {
      if (vertical != null && vertical != line.vertical) continue;
      final distance = Math.abs(line.at - (line.vertical ? x : y));
      if (distance > best || (distance == best && found != null && line.at >= found.at)) continue;
      found = line;
      best = distance;
    }
    return found;
  }
}

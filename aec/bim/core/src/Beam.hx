package materia.bim.core;

/** A horizontal rectangular beam. Width runs across the span and depth down from the clear ceiling. */
struct BeamSpec {
  public final id:String;
  public final label:String;
  public final level:String;
  public final start:String;
  public final end:String;
  public final width:Int;
  public final depth:Int;
}

/** Geometry derived from the current storey and column faces. Half-millimetre ends are preserved. */
struct Beam {
  public final spec:BeamSpec;
  public final vertical:Bool;
  public final left:Float;
  public final south:Float;
  public final bottom:Float;
  public final span:Float;

  public function sizeX():Float return vertical ? spec.width : span;
  public function sizeY():Float return vertical ? span : spec.width;
  public function volume():Float return span * spec.width * spec.depth;

  internal static function resolve(s:BeamSpec, levels:Array<Storey>,
      supports:Map<String, Column>):Result<Beam, String> {
    final level = levels.find(l -> l.id == s.level);
    final a = supports.get(s.start);
    final b = supports.get(s.end);
    if (level == null || a == null
      || b == null) {
      return Err('Missing storey or support for beam #${s.id}. Reassign or remove the beam first');
    }
    if (!a.crosses(level) || !b.crosses(level)) return Err('Both columns must reach the storey of beam #${s.id}');
    if (a.id == b.id || (a.x == b.x && a.y == b.y)) return Err("Choose two distinct column centres");
    if (a.x != b.x && a.y != b.y) return Err('Beam #${s.id} needs columns aligned along X or Y');
    final vertical = a.x == b.x;
    final first = if ((if (vertical) a.y < b.y else a.x < b.x)) a else b;
    final last = first == a ? b : a;
    final low = vertical ? first.south() + first.depth : first.left() + first.width;
    final high = vertical ? last.south() : last.left();
    if (high <= low) return Err('No clear span for beam #${s.id}');
    if (s.width <= 0 || s.depth <= 0 || s.depth > level.clearHeight)
      return Err('Invalid section for beam #${s.id}');
    final left = vertical ? a.x - s.width / 2 : low;
    final south = vertical ? low : a.y - s.width / 2;
    final beam = Beam(s, vertical, left, south, level.elevation * 1.0 + level.clearHeight - s.depth, high - low);
    for (c in supports) {
      if (c != a && c != b && c.crosses(level)
        && c.left() < left + beam.sizeX() && c.left() + c.width > left
        && c.south() < south + beam.sizeY() && c.south() + c.depth > south) {
        return Err('Beam #${s.id} crosses column #${c.id}. Connect adjacent supports');
      }
    }
    return Ok(beam);
  }
}

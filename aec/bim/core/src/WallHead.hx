package materia.bim.core;

import materia.bim.core.Roof.ProfilePoint;

/** Roof underside over a trimmed wall rectangle. For the supported roof forms,
    height is the minimum of the two perpendicular upper profiles. Coordinates
    are absolute mm. Each profile is the maximum across the other dimension. */
class WallHead {
  public final x:Array<ProfilePoint>;
  public final y:Array<ProfilePoint>;
  public final base:Float;
  public final key:String;
  public final volume:Float;
  public final patches:Null<RoofPanels>;

  public function new(surface:RoofSurface, wall:Wall, level:Storey, summitX:Float, summitY:Float, ?panels:RoofPanels) {
    base = level.elevation * 1.0 + level.clearHeight;
    final left = wall.left();
    final right = wall.right();
    final south = wall.bottom();
    final north = wall.top();
    patches = panels?.over(wall);
    final local = patches;
    final xs = local != null ? local.profiles(true)[0] : trim(surface.section(true, summitY), left, right);
    final ys = local != null ? local.profiles(false)[0] : trim(surface.section(false, summitX), south, north);
    final peak = Math.min(maximum(xs), maximum(ys));
    x = local != null ? xs : limit(xs, peak);
    y = local != null ? ys : limit(ys, peak);
    function signature(path:Array<ProfilePoint>):String
      return [for (p in path)(p.u - path[0].u) + "," + (p.z - level.elevation)].join("/");
    key = wall.vertical + ":" + level.clearHeight + ":"
      + (local?.key(left, south, level.elevation) ?? signature(x) + ":" + signature(y));
    volume = local?.volumeAbove(base) ?? integrate(x, y);
  }

  static function maximum(path:Array<ProfilePoint>):Float {
    var top = path[0].z;
    for (p in path) top = Math.max(top, p.z);
    return top;
  }

  static function height(path:Array<ProfilePoint>, u:Float):Float {
    for (i in 1...path.length) {
      final a = path[i - 1];
      final b = path[i];
      if (u <= b.u) return a.z + (b.z - a.z) * ((u - a.u) / (b.u - a.u));
    }
    return path[path.length - 1].z;
  }

  internal static function trim(path:Array<ProfilePoint>, start:Float, end:Float):Array<ProfilePoint> {
    final result:Array<ProfilePoint> = [{u: start, z: height(path, start)}];
    for (p in path) {
      if (p.u > start && p.u < end) result.push(p);
    }
    result.push({u: end, z: height(path, end)});
    return result;
  }

  static function limit(path:Array<ProfilePoint>, z:Float):Array<ProfilePoint> {
    final result:Array<ProfilePoint> = [];
    var a = path[0];
    for (b in path) {
      if ((a.z < z && b.z > z) || (a.z > z && b.z < z))
        result.push({u: a.u + (b.u - a.u) * ((z - a.z) / (b.z - a.z)), z: z});
      result.push({u: b.u, z: Math.min(b.z, z)});
      a = b;
    }
    return result;
  }

  public function section(horizontal:Bool, offset:Float):Array<ProfilePoint>
    return patches != null ? patches.profiles(horizontal, offset)[0] : limit(horizontal ? x : y,
      height(horizontal ? y : x, offset));

  static function width(path:Array<ProfilePoint>, z:Float):Float {
    var total = 0.0;
    for (i in 1...path.length) {
      final a = path[i - 1];
      final b = path[i];
      final low = Math.min(a.z, b.z);
      final high = Math.max(a.z, b.z);
      if (z <= low) total += b.u - a.u;
      else if (z < high) total += (b.u - a.u) * ((high - z) / (high - low));
    }
    return total;
  }

  // Horizontal area is quadratic between vertex heights. Two interior
  // Gauss points integrate it exactly, even at a horizontal plateau.
  /** Clip across the wall depth before integrating. A sloping head gives
      different net volumes even to layers of equal thickness. */
  public function bandVolume(acrossX:Bool, low:Float, high:Float):Float {
    if (patches != null) return patches.band(acrossX, low, high).volumeAbove(base);
    return acrossX ? integrate(trim(x, low, high), y) : integrate(x, trim(y, low, high));
  }

  function integrate(x:Array<ProfilePoint>, y:Array<ProfilePoint>):Float {
    final breaks = [base];
    for (path in [x, y]) {
      for (p in path) {
        if (p.z > base) breaks.push(p.z);
      }
    }
    breaks.sort((a, b) -> std.Comparison.compare(a, b));
    var total = 0.0;
    for (i in 1...breaks.length) {
      final half = (breaks[i] - breaks[i - 1]) / 2;
      if (half == 0) continue;
      final mid = breaks[i - 1] + half;
      for (z in [mid - half / Math.sqrt(3), mid + half / Math.sqrt(3)])
        total += half * width(x, z) * width(y, z);
    }
    return total;
  }
}

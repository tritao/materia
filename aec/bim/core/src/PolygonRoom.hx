package materia.bim.core;

/** Local XY in millimetres. A corner owns its outgoing wall. */
struct Corner {
  public final id:String;
  public final label:String;
  public final x:Float;
  public final y:Float;
  public final bearing:String = "auto";
  public final bearingSpans:String = "";
}

// Key a shared length by its two outgoing corner IDs, independent of coordinates.
struct BearingSpan {
  public final owner:Corner;
  public final peer:String;
  public final start:Corner;
  public final end:Corner;
  public final inherited:String;
  public final overrideMode:String;

  public function included():Bool return (overrideMode == "" ? inherited : overrideMode) != "no";
}

struct PolygonPart {
  public final id:String;
  public final label:String;
  public final floor:Bool;
  public final path:Array<Corner>;
  public final bottom:Float;
  public final height:Float;

  public final start:Corner;
  public final end:Corner;
  public final depth:Float;
  public final openings:Array<Opening> = [];
  public final assembly:Null<Assembly> = null;

  /** Vertical rise per horizontal mm, referenced to the first path vertex. */
  public final slopeX:Float = 0;
  public final slopeY:Float = 0;
  public final role:String = "";
  public function rise(x:Float, y:Float):Float return slopeX * (x - path[0].x) + slopeY * (y - path[0].y);
  public function sloping():Bool return slopeX != 0 || slopeY != 0;

  // Shared walls trim the slab outline after room creation.
  public function layers():Array<PanelLayer>
    return PanelLayer.resolve(assembly, Math.abs(PolygonRoom.area(path)));

  public function length():Float {
    final x = end.x - start.x;
    final y = end.y - start.y;
    return Math.sqrt(x * x + y * y);
  }
  public function ux():Float return (end.x - start.x) / length();
  public function uy():Float return (end.y - start.y) / length();
  public function along(x:Float, y:Float):Float return (x - start.x) * ux() + (y - start.y) * uy();
  public function across(x:Float, y:Float):Float return (y - start.y) * ux() - (x - start.x) * uy();
  public function point(u:Float, v:Float):Corner
    return Corner("", "", start.x + ux() * u - uy() * v, start.y + uy() * u + ux() * v);

  public function volume():Float {
    var value = Math.abs(PolygonRoom.area(path)) * height;
    for (o in openings) value -= o.cutArea() * depth;
    return value;
  }
  public function validate():Result<Void, String> {
    for (i in 0...openings.length) {
      final o = openings[i];
      final issue = o.detailProblem(depth);
      if (issue != null) return Err('$issue #${o.id}');
      if (o.slabPocket() > 0) return Err("Threshold pockets below the slab surface require a rectangular floor");
      final casing = o.trim != null && o.trim.cased() ? o.trim.overhang(o) : 0.0;
      final extra = Math.max(casing, o.bearing());
      if (o.width <= 0 || o.height <= 0 || o.sill < o.sillThickness || o.along < extra
        || o.along + 1.0 * o.width + extra > length()
        || o.sill + 1.0 * o.height + Math.max(casing, Math.max(o.lintelHeight, o.shadeHeight())) > height
        || o.openPercent < 0 || o.openPercent > 100 || (switch o.hinge {
          case "start" | "end": false;
          default: true;
        })
          || (switch o.openingMode {
        case "turn" | "tilt": false;
        default: true;
      })) {
        return Err('Opening #${o.id} outside wall #$id');
      }
      for (u in [o.along - extra + 0.0001, o.along + o.width + extra - 0.0001]) {
        for (side in [-1, 1]) {
          final q = point(u, side * (depth / 2 - 0.00001));
          if (!PolygonRoom.contains(path, q.x, q.y)) return Err('Opening #${o.id} crosses a mitre');
        }
      }
      for (p in path) {
        final u = along(p.x, p.y);
        if (u > o.along - extra + 0.0001 && u < o.along + o.width + extra - 0.0001)
          return Err('Opening #${o.id} crosses a mitre');
      }
      for (j in 0...i) {
        if (o.overlaps(openings[j])) return Err('Overlapping opening #${o.id}');
      }
    }
    return Ok();
  }
  public function key():String return 'polygon:$floor:$bottom:$height:$slopeX:$slopeY:$role:${start.x}:${start.y}:${end.x}:${end.y}:'
    + [for (p in path) p.x + "," + p.y].join("|")
    + (assembly == null ? "" : [for (layer in assembly.layers) ':h:${layer.id}:${layer.thickness}'].join(""))
    + [for (o in openings)
    ':${o.id}:${o.label}:${o.kind}:${o.along}:${o.sill}:${o.width}:${o.height}:${o.frame()}:${o.layoutKey(depth)}']
    .join("");
}

/** Wall thickness, vertical levels, and optional slab assembly for `PolygonRoom.create`. */
typedef PolygonElevation = {
  thickness:Float,
  z:Int,
  height:Int,
  slab:Int,
  ?assembly:Assembly
}

/** Simple closed centreline, symmetric constant-thickness wall offsets. */
class PolygonRoom {
  public final corners:Array<Corner>;
  public final parts:Array<PolygonPart> = [];
  public final supports:Array<BearingSpan> = [];
  public final areaM2:Float;
  public final usableM2:Float;
  public final perimeterM:Float;
  public final center:Corner;

  static inline final epsilon = 0.0001;

  static function cross(a:Corner, b:Corner, c:Corner):Float
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

  public static function area(path:Array<Corner>):Float {
    var total = 0.0;
    for (i in 2...path.length) total += cross(path[0], path[i - 1], path[i]);
    return total / 2;
  }

  /** The same outline in counterclockwise order. `path` is unchanged. */
  public static function ccwOutline(path:Array<Corner>):Array<Corner> {
    final outline = path.copy();
    if (area(path) < 0) outline.reverse();
    return outline;
  }

  internal static function intersects(a:Corner, b:Corner, c:Corner, d:Corner):Bool {
    if (Math.max(a.x, b.x) + epsilon < Math.min(c.x, d.x) || Math.max(c.x, d.x) + epsilon < Math.min(a.x, b.x)
      || Math.max(a.y, b.y) + epsilon < Math.min(c.y, d.y)
      || Math.max(c.y, d.y) + epsilon < Math.min(a.y, b.y)) {
      return false;
    }
    return cross(a, b, c) * cross(a, b, d) <= 0 && cross(c, d, a) * cross(c, d, b) <= 0;
  }

  internal static function simple(path:Array<Corner>):Bool {
    final n = path.length;
    for (i in 0...n) {
      final a = path[i];
      final b = path[(i + 1) % n];
      for (j in i + 2...n) {
        if (i == 0 && j == n - 1) continue;
        final c = path[j];
        final d = path[(j + 1) % n];
        if (intersects(a, b, c, d)) return false;
      }
    }
    return true;
  }

  public static function contains(path:Array<Corner>, x:Float, y:Float):Bool {
    var inside = false;
    var a = path[path.length - 1];
    for (b in path) {
      if ((a.y > y) != (b.y > y) && x < a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)) inside = !inside;
      a = b;
    }
    return inside;
  }

  /** The part of a path inside an axis-aligned rectangle. A concave path keeps its area, with coincident edges along
      the rectangle between separate pieces. */
  public static function clip(path:Array<Corner>, west:Float, south:Float, east:Float, north:Float):Array<Corner> {
    var result = path;
    for (side in 0...4) {
      function depth(p:Corner):Float return switch side {
        case 0: p.x - west;
        case 1: east - p.x;
        case 2: p.y - south;
        default: north - p.y;
      };
      final kept:Array<Corner> = [];
      for (i in 0...result.length) {
        final a = result[i];
        final b = result[(i + 1) % result.length];
        final u = depth(a);
        final v = depth(b);
        if (u >= 0) kept.push(a);
        if ((u > 0 && v < 0) || (u < 0 && v > 0)) {
          final t = u / (u - v);
          kept.push(Corner("", "", a.x + t * (b.x - a.x), a.y + t * (b.y - a.y)));
        }
      }
      result = kept;
    }
    return result;
  }

  /** Whether a path and a rectangle share more than an edge. */
  public static function overlaps(path:Array<Corner>, west:Float, south:Float, east:Float, north:Float):Bool
    return west < east && south < north && Math.abs(area(clip(path, west, south, east, north))) > 1;

  // A concave polygon's centroid may be outside. Choose a wide interior scanline span.
  static function anchor(path:Array<Corner>):Corner {
    final ys = [for (p in path) p.y];
    ys.sort((a, b) -> std.Comparison.compare(a, b));
    var best = -1.0;
    var x = 0.0;
    var y = 0.0;
    for (i in 1...ys.length) {
      if (ys[i] == ys[i - 1]) continue;
      final v = (ys[i] + ys[i - 1]) / 2;
      final xs:Array<Float> = [];
      var a = path[path.length - 1];
      for (b in path) {
        if ((a.y > v) != (b.y > v)) xs.push(a.x + (v - a.y) * (b.x - a.x) / (b.y - a.y));
        a = b;
      }
      xs.sort((u, w) -> std.Comparison.compare(u, w));
      var j = 1;
      while (j < xs.length) {
        final score = (xs[j] - xs[j - 1]) * (ys[i] - ys[i - 1]);
        if (score > best) {
          best = score;
          x = (xs[j] + xs[j - 1]) / 2;
          y = v;
        }
        j += 2;
      }
    }
    return Corner("", "", x, y);
  }

  function new(public final id:String, public final label:String, path:Array<Corner>, public final inner:Array<Corner>,
      public final outer:Array<Corner>, perimeter:Float, elevation:PolygonElevation) {
    corners = path;
    areaM2 = Math.abs(area(path)) / 1e6;
    usableM2 = Math.abs(area(inner)) / 1e6;
    perimeterM = perimeter / 1000;
    center = anchor(inner);
    parts.push(PolygonPart(id, label, true, outer, elevation.z - elevation.slab, elevation.slab, path[0], path[1], 0,
      assembly: elevation.assembly));
    for (i in 0...path.length) {
      final j = (i + 1) % path.length;
      supports.push(BearingSpan(path[i], "", path[i], path[j], path[i].bearing, ""));
      parts.push(PolygonPart(path[i].id, path[i].label, false, [outer[i], outer[j], inner[j], inner[i]], elevation.z,
        elevation.height, path[i], path[j], elevation.thickness));
    }
  }

  public static function create(id:String, label:String, path:Array<Corner>,
      elevation:PolygonElevation):Result<PolygonRoom, String> {
    final thickness = elevation.thickness;
    final height = elevation.height;
    final slab = elevation.slab;
    final n = path.length;
    if (n < 3 || n > 512) return Err("Supply 3 to 512 polygon corners");
    if (!thickness.isFinite() || thickness <= 0 || slab <= 0
      || height <= 0) {
      return Err("Polygon walls and slab need positive dimensions");
    }
    final ux:Array<Float> = [];
    final uy:Array<Float> = [];
    var perimeter = 0.0;
    for (i in 0...n) {
      final a = path[i];
      final b = path[(i + 1) % n];
      if ((switch a.bearing {
        case "auto" | "yes" | "no": false;
        default: true;
      })) {
        return Err('Invalid bearing setting on #${a.id}');
      }
      final x = b.x - a.x;
      final y = b.y - a.y;
      final length = Math.sqrt(x * x + y * y);
      if (!length.isFinite() || length < 1) return Err('Check polygon edge #${a.id}');
      ux.push(x / length);
      uy.push(y / length);
      perimeter += length;
    }
    if (!simple(path) || Math.abs(area(path)) < epsilon) return Err("Polygon must enclose a simple area");
    final half = (area(path) > 0 ? 1 : -1) * thickness / 2;
    final inner:Array<Corner> = [];
    final outer:Array<Corner> = [];
    for (i in 0...n) {
      final j = (i + n - 1) % n;
      final p = path[i];
      final dot = ux[j] * ux[i] + uy[j] * uy[i];
      if (1 + dot < 0.02 || Math.abs(ux[j] * uy[i] - uy[j] * ux[i]) < 1e-8)
        return Err('Remove straight or very sharp corner #${p.id}');
      // Intersect the two offset lines along their common normal bisector.
      final dx = -(uy[j] + uy[i]) * half / (1 + dot);
      final dy = (ux[j] + ux[i]) * half / (1 + dot);
      inner.push(Corner(p.id, p.label, p.x + dx, p.y + dy));
      outer.push(Corner(p.id, p.label, p.x - dx, p.y - dy));
    }
    for (ring in [inner, outer]) {
      if (!simple(ring)) return Err("Wall offsets intersect. Reduce the thickness");
      for (i in 0...n) {
        final a = ring[i];
        final b = ring[(i + 1) % n];
        if ((b.x - a.x) * ux[i] + (b.y - a.y) * uy[i] < epsilon || Math.abs(a.x) > 2147483646
          || Math.abs(a.y) > 2147483646) {
          return Err('Invalid offset at #${a.id}');
        }
      }
    }
    return Ok(PolygonRoom(id, label, path, inner, outer, perimeter, elevation));
  }
}

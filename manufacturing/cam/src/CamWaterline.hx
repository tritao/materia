package materia.cam;

import materia.cad.PlanarRegion;
import materia.cad.Shape;
import materia.spatial.LengthUnit;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;

/**
  A tool-centre path at one level: a closed loop, or a run of one that stops where the cutter may not go. `linked` means
  it is reached by feeding across from where the previous path ended; otherwise the tool comes down at `entry` when there
  is one (a lead-in, clear of the wall) and feeds from there to the path's start. With `guarded` nothing above the start is
  known to be clear, and the tool comes down at the plunge feed all the way.
 **/
typedef CamLevelLoop = {path:Array<PathGeometry>, linked:Bool, ?entry:Vec3, ?guarded:Bool};

/** One waterline level, metres: its height, the height cut before it (or the stock top), and its paths in cutting order. */
struct CamLevel {
  public final z:Float;
  public final prior:Float;
  public final loops:Array<CamLevelLoop>;
}

/** A flat end mill in a waterline pass, in the solids' units: cutter radius, cutter length out of the holder, holder radius. */
struct CamWaterlineTool {
  public final radius:Float;
  public final stickout:Float;
  public final holderRadius:Float;
}

/** Common geometry, levels and cutter parameters shared by waterline clearing and finishing passes. */
typedef CamWaterlineSpec = {
  part:Shape,
  ?fixture:Shape,
  stock:Shape,
  top:Float,
  levels:Array<Float>,
  tool:CamWaterlineTool,
  allowance:Float,
  ?sampling:Float
}

/**
  Z-level (waterline) machining of `stock` around `part` with a flat end mill, in work coordinates with the tool along +Z.

  At each level the tool centre keeps out of the part's shadow from above (every section of it at or above the level) grown
  by the cutter radius and an allowance, and the holder keeps out of the shadow above the stickout. A `fixture` (what holds
  the part) is kept out of the same way but never machined. That is gouge-free whatever the part's shape; what lies under
  an overhang is left for another setup or index. `clear` covers the stock's section with contour-parallel rings; `finish`
  runs the part's grown shadow. Solids are in millimetres; levels and paths come out in metres.
 **/
class CamWaterline {
  /** Sections are taken this far above a level, so a floor at the level is cut rather than counted as the part. */
  static inline final ABOVE:Float = 1e-3;
  /**
    How far inside the region the level above cleared a ring's start must be for the tool to rapid down to just above
    that level, millimetres. A start on the region's edge has its cutter flush with the wall that level left, where any
    drive displacement during the rapid grazes it; such a ring comes down twice this far off the wall and feeds across,
    or guarded when there is no room.
   **/
  public static inline final ENTRY_MARGIN:Float = 0.05;

  /**
    Clears the stock at each level, from the middle of the material outwards to the stock edge and in to the part, with
    rings `stepOver` apart, leaving `allowance` on the part. `levels` descend from below `top` (the stock top); the part
    is sampled every `sampling` millimetres for its shadow. A ring is reached by feeding across when it starts within
    `link` step-overs of where the last one ended. A ring whose start is not `ENTRY_MARGIN` inside the region the level
    above cleared comes down beside it, inside both levels' regions, or guarded.
   **/
  public static function clear(spec:CamWaterlineSpec, stepOver:Float, link:Float = 1.5):Array<CamLevel> {
    if (!(stepOver > 0)
      || stepOver > 2 * spec.tool.radius) {
      throw "Waterline step-over must be positive and at most the cutter diameter";
    }
    // Tool-centre region the level above cleared, shrunk by the entry margin; null above the stock top.
    var cleared:Null<Array<Array<{x:Float, y:Float}>>> = null;
    return run(spec, (limits, level) -> {
      var region = limits.reach;
      for (keep in [limits.keep, limits.fixture]) {
        if (keep != null) {
          region = region.cut(keep);
          limits.owned.push(region);
        }
      }
      // Rings in from the region's edge; cut innermost first.
      final rings:Array<Array<materia.cad.PlanarRegion.PlanarLoop>> = [];
      var k = 0, areas:Array<Float> = [];
      while (!region.isEmpty()) {
        final ring = k == 0 ? region : region.offset(-k * stepOver);
        limits.owned.push(ring);
        if (ring.isEmpty() || ring.area() < 1e-6) break;
        areas.push(ring.area());
        rings.push(ring.loops());
        if (++k >= 2000)
          throw 'Waterline rings at level $level do not close: areas ${areas.slice(0, 3)} … ${areas.slice(-3)}';
      }
      var paths:Array<CamLevelLoop> = [], at:Null<Vec3> = null, here = polygons(region.loops());
      for (i in 0...rings.length) {
        final ring = rings[rings.length - 1 - i].copy();
        while (ring.length > 0) {
          // Nearest loop of this ring next; feed across when it is a step away.
          var best = 0, bestLoop:Array<PathGeometry> = [], bestDistance = Math.POSITIVE_INFINITY;
          for (j in 0...ring.length) {
            final candidate = closedPath(ring[j], level, at);
            if (j == 0 || candidate.distance < bestDistance) {
              best = j;
              bestLoop = candidate.loop;
              bestDistance = candidate.distance;
            }
          }
          ring.splice(best, 1);
          final linked = at != null && bestDistance <= LengthUnit.mmToMetres(link * stepOver);
          at = GeometryTools.pointAt(bestLoop[0], 0);
          final above = cleared;
          if (!linked && above != null
            && !inside(above, {x: LengthUnit.metresToMm(at.x), y: LengthUnit.metresToMm(at.y)})) {
            final entry = beside(bestLoop, above, here);
            paths.push(entry == null ? {path: bestLoop, linked: false, guarded: true} : {
              path: bestLoop,
              linked: false,
              entry: entry
            });
          } else {
            paths.push({path: bestLoop, linked: linked});
          }
        }
      }
      final shrunk = region.isEmpty() ? null : region.offset(-ENTRY_MARGIN);
      if (shrunk != null) limits.owned.push(shrunk);
      cleared = shrunk == null || shrunk.isEmpty() ? [] : polygons(shrunk.loops());
      return paths;
    });
  }

  /**
    Finishing laps at each level, climb milling: the tool centre runs the part's shadow grown by the cutter radius and
    `allowance` wherever the cutter reaches stock and clears the fixture, and its holder clears both. Where it may not,
    the lap is cut into runs that stop short of it, checked every `spacing` millimetres. Each lap or run is entered from
    `leadIn` millimetres off the wall, away from the part, where it comes down clear of what roughing left on the wall.
   **/
  public static function finish(spec:CamWaterlineSpec, spacing:Float = 0.5, leadIn:Float = 1.0):Array<CamLevel> {
    if (!(spacing > 0)) throw "Waterline finishing spacing must be positive";
    return run(spec, (limits, level) -> {
      final keep = limits.keep;
      if (keep == null) return [];
      final allowed = limits.fixture == null ? limits.reach : limits.reach.cut(limits.fixture);
      limits.owned.push(allowed);
      final fence = polygons(allowed.loops()), keepPolygons = polygons(keep.loops());
      final paths:Array<CamLevelLoop> = [];
      for (loop in keep.loops()) {
        // The keep-out's own loops run with it on the left; reversed, the part is on the right: climb milling.
        final lap = loop.reversed(), n = lap.segments.length;
        final intervals:Array<{segment:Int, from:Float, to:Float, ok:Bool}> = [];
        for (i in 0...n) {
          final segment = lap.segments[i], count = Math.max(1, Math.ceil(segment.length() / spacing)).toInt();
          var previous = inside(fence, segment.pointAt(0));
          for (j in 0...count) {
            final next = inside(fence, segment.pointAt((j + 1) / count));
            intervals.push({segment: i, from: j / count, to: (j + 1) / count, ok: previous && next});
            previous = next;
          }
        }
        final blocked = [for (i in 0...intervals.length) if (!intervals[i].ok) i];
        // The lead-in point: off the path's start to its left, away from the part on a climbing lap, where the cutter
        // may be and clear of the part. Without one the tool comes down guarded.
        function entered(path:Array<PathGeometry>):CamLevelLoop {
          final start = GeometryTools.pointAt(path[0], 0),
            ahead = GeometryTools.pointAt(path[0], Math.min(1e-5, GeometryTools.length(path[0])));
          final tx = ahead.x - start.x, ty = ahead.y - start.y, length = Math.sqrt(tx * tx + ty * ty);
          if (length > 0) {
            final entry = Vec3(start.x - ty / length * LengthUnit.mmToMetres(leadIn),
              start.y + tx / length * LengthUnit.mmToMetres(leadIn),
              start.z);
            final at = {x: LengthUnit.metresToMm(entry.x), y: LengthUnit.metresToMm(entry.y)};
            if (inside(fence, at) && !inside(keepPolygons, at)) return {path: path, linked: false, entry: entry};
          }
          return {path: path, linked: false, guarded: true};
        }
        if (blocked.length == 0) {
          paths.push(entered(closedPath(lap, level, null).loop));
          continue;
        }
        // Runs between blocked intervals, starting after the first so none wraps the loop's start.
        var run:Array<PathGeometry> = [];
        function flush():Void {
          if (run.length > 0) paths.push(entered(run));
          run = [];
        }
        var start = blocked[0], m = intervals.length, piece:Null<{segment:Int, from:Float, to:Float}> = null;
        for (k in 1...m + 1) {
          final interval = intervals[(start + k) % m];
          if (!interval.ok) {
            if (piece != null) run.push(cut(lap.segments[piece.segment], piece.from, piece.to, level));
            piece = null;
            flush();
            continue;
          }
          // Contiguous pieces of one segment merge; a run wrapping past a closed segment's start begins a new piece.
          if (piece != null && piece.segment == interval.segment
            && Math.abs(piece.to - interval.from) < 1e-12) {
            piece = {segment: piece.segment, from: piece.from, to: interval.to};
          }
          else {
            if (piece != null) run.push(cut(lap.segments[piece.segment], piece.from, piece.to, level));
            piece = {segment: interval.segment, from: interval.from, to: interval.to};
          }
        }
        if (piece != null) run.push(cut(lap.segments[piece.segment], piece.from, piece.to, level));
        flush();
      }
      return paths;
    });
  }

  static function run(spec:CamWaterlineSpec,
      cutLevel:(WaterlineLimits, Float) -> Array<CamLevelLoop>):Array<CamLevel> {
    final part = spec.part;
    final fixture = spec.fixture;
    final stock = spec.stock;
    final top = spec.top;
    final levels = spec.levels;
    final tool = spec.tool;
    final allowance = spec.allowance;
    final sampling = spec.sampling ?? 1.0;
    if (part == null || stock == null || levels == null || levels.length == 0 || tool == null)
      throw "Waterline needs a part, stock, levels and a tool";
    if (!(tool.radius > 0) || !(tool.stickout > 0) || !(tool.holderRadius > 0) || !(allowance >= 0) || !(sampling > 0))
      throw "Waterline tool, allowance and sampling must be positive";
    for (i in 0...levels.length) {
      if (!Math.isFinite(levels[i]) || levels[i] >= (i == 0 ? top : levels[i - 1]))
        throw "Waterline levels must descend from below the stock top";
    }
    final owned:Array<PlanarRegion> = [];
    final partShadow = shadows(part, top, levels, sampling, owned);
    final fixtureShadow:(Float) -> Null<PlanarRegion> = fixture == null ? (_ -> null) : shadows(fixture, top, levels,
      sampling, owned);
    final result:Array<CamLevel> = [];
    var prior = top;
    {
      defer close(owned);
      for (level in levels) {
        final section = PlanarRegion.section(stock, level + ABOVE);
        owned.push(section);
        var paths:Array<CamLevelLoop> = [];
        if (!section.isEmpty()) {
          var reach = offset(section, tool.radius, 'stock', level);
          owned.push(reach);
          function grown(at:(Float) -> Null<PlanarRegion>, height:Float, by:Float, what:String):Null<PlanarRegion> {
            final shadow = at(height);
            if (shadow == null || shadow.isEmpty()) return null;
            final region = offset(shadow, by, what, level);
            owned.push(region);
            return region;
          }
          final keep = grown(partShadow, level, tool.radius + allowance, 'part shadow');
          // A fixture is not finished, so the cutter keeps only its radius off it.
          final held = grown(fixtureShadow, level, tool.radius, 'fixture shadow');
          // The holder clears the part and the fixture above the stickout.
          for (holder in [
            grown(partShadow, level + tool.stickout, tool.holderRadius, 'holder shadow'),
            grown(fixtureShadow, level + tool.stickout, tool.holderRadius, 'holder shadow')
          ]) {
            if (holder != null) {
              reach = reach.cut(holder);
              owned.push(reach);
            }
          }
          paths = cutLevel(WaterlineLimits(reach, keep, held, owned), level);
        }
        result.push(CamLevel(z: LengthUnit.mmToMetres(level), prior: LengthUnit.mmToMetres(prior), loops: paths));
        prior = level;
      }
    }
    return result;
  }

  /**
    Shadow snapshots of `solid`, highest first: the union of every section at or above each sampled height, from the
    solid's own top (which may stand above the stock) down to the last level. The result gives the shadow above a height.
   **/
  static function shadows(solid:Shape, top:Float, levels:Array<Float>, sampling:Float,
      owned:Array<PlanarRegion>):(Float) -> Null<PlanarRegion> {
    final heights:Array<Float> = [];
    final bottom = levels[levels.length - 1];
    var h = Math.max(top, solid.bounds().get_max().get_z());
    while (h > bottom + 1e-9) {
      heights.push(h);
      h -= sampling;
    }
    for (level in levels) heights.push(level);
    heights.sort((a, b) -> std.Comparison.compare(b, a));
    final snapshots:Array<{height:Float, shadow:PlanarRegion}> = [];
    var shadow:Null<PlanarRegion> = null;
    for (height in heights) {
      if (snapshots.length > 0 && Math.abs(snapshots[snapshots.length - 1].height - height) < 1e-9) continue;
      final section = PlanarRegion.section(solid, height + ABOVE);
      owned.push(section);
      if (shadow == null) shadow = section;
      else if (!section.isEmpty()) {
        shadow = shadow.fuse(section);
        owned.push(shadow);
      }
      snapshots.push({height: height, shadow: shadow});
    }
    // The highest snapshot at or below `height` covers everything above it.
    return height -> {
      for (s in snapshots) {
        if (s.height <= height + 1e-9) return s.shadow;
      }
      return null;
    };
  }

  static function offset(region:PlanarRegion, distance:Float, what:String, level:Float):PlanarRegion {
    try {
      return region.offset(distance);
    } catch (error:Exception) {
      final loops = [for (loop in region.loops())
        '${loop.outer ? "outer" : "hole"} ${Math.round(loop.signedArea())} mm² in ${loop.segments.length}'];
      throw 'Waterline at $level cannot offset the $what by $distance (${loops.join(", ")}): $error';
    }
  }

  static function close(regions:Array<PlanarRegion>):Void {
    final closed:Array<PlanarRegion> = [];
    for (region in regions) {
      if (!closed.contains(region)) {
        closed.push(region);
        region.shape.close();
      }
    }
  }

  /** `loop` at `level` (mm) in metres, starting at its point nearest `from` (metres), with that distance. */
  static function closedPath(loop:materia.cad.PlanarRegion.PlanarLoop, level:Float, from:Null<Vec3>):{
    loop:Array<PathGeometry>,
    distance:Float
  } {
    final s = LengthUnit.METRES_PER_MM, z = LengthUnit.mmToMetres(level);
    var bestIndex = 0, bestFraction = 0.0, bestDistance = Math.POSITIVE_INFINITY;
    if (from != null) {
      for (i in 0...loop.segments.length) {
        final segment = loop.segments[i], fraction = nearest(segment, from.x / s, from.y / s);
        final p = segment.pointAt(fraction), dx = p.x * s - from.x, dy = p.y * s - from.y;
        final distance = Math.sqrt(dx * dx + dy * dy + (z - from.z) * (z - from.z));
        if (distance < bestDistance) {
          bestDistance = distance;
          bestIndex = i;
          bestFraction = fraction;
        }
      }
    }
    final n = loop.segments.length;
    if (bestFraction >= 1 - 1e-9) {
      // Starting at a segment's end is starting the next one.
      bestIndex = (bestIndex + 1) % n;
      bestFraction = 0;
    }
    final pieces:Array<PathGeometry> = [];
    final first = loop.segments[bestIndex], split = bestFraction > 1e-9;
    pieces.push(cut(first, bestFraction, 1, level));
    for (j in 1...n) pieces.push(cut(loop.segments[(bestIndex + j) % n], 0, 1, level));
    if (split) pieces.push(cut(first, 0, bestFraction, level));
    return {loop: pieces, distance: from == null ? 0.0 : bestDistance};
  }

  static function nearest(segment:materia.cad.PlanarRegion.PlanarSegment, x:Float, y:Float):Float {
    if (!segment.arc) {
      final dx = segment.x1 - segment.x0;
      final dy = segment.y1 - segment.y0;
      final l2 = dx * dx + dy * dy;
      if (l2 < 1e-18) return 0;
      return Math.max(0, Math.min(1, ((x - segment.x0) * dx + (y - segment.y0) * dy) / l2));
    }
    // The arc's own parameter for the point's angle, if it lies on the arc; otherwise the nearer end.
    final angle = Math.atan2(y - segment.cy, x - segment.cx);
    for (turn in [-2, -1, 0, 1, 2]) {
      final fraction = (angle + turn * 2 * Math.PI - segment.startAngle) / segment.sweep;
      if (fraction >= 0 && fraction <= 1) return fraction;
    }
    final a = segment.pointAt(0);
    final b = segment.pointAt(1);
    return (a.x - x) * (a.x - x) + (a.y - y) * (a.y - y) <= (b.x - x) * (b.x - x) + (b.y - y) * (b.y - y) ? 0 : 1;
  }

  /** The part of `segment` from `from` to `to` (fractions) at `level` mm, in metres. */
  static function cut(segment:materia.cad.PlanarRegion.PlanarSegment, from:Float, to:Float, level:Float):PathGeometry {
    final s = LengthUnit.METRES_PER_MM;
    final z = LengthUnit.mmToMetres(level);
    if (segment.arc) {
      return Arc(Vec3(segment.cx * s, segment.cy * s, z), segment.radius * s,
        segment.startAngle + segment.sweep * from,
        segment.sweep * (to - from));
    }
    final a = segment.pointAt(from);
    final b = segment.pointAt(to);
    return Line(Vec3(a.x * s, a.y * s, z), Vec3(b.x * s, b.y * s, z));
  }

  /* Every loop as a polygon, arcs within about 0.01 of their radius, for point tests. */
  /** A point `2 ENTRY_MARGIN` to either side of `path`'s start, metres, that lies in both regions (polygons in mm), if any. */
  static function beside(path:Array<PathGeometry>, above:Array<Array<{x:Float, y:Float}>>, here:Array<Array<{
    x:Float,
    y:Float
  }>>):Null<Vec3> {
    final start = GeometryTools.pointAt(path[0], 0),
      ahead = GeometryTools.pointAt(path[0], Math.min(1e-5, GeometryTools.length(path[0])));
    final tx = ahead.x - start.x, ty = ahead.y - start.y, length = Math.sqrt(tx * tx + ty * ty);
    if (!(length > 0)) return null;
    final step = LengthUnit.mmToMetres(2 * ENTRY_MARGIN);
    for (side in [1.0, -1.0]) {
      final entry = Vec3(start.x - side * ty / length * step, start.y + side * tx / length * step, start.z);
      final at = {x: LengthUnit.metresToMm(entry.x), y: LengthUnit.metresToMm(entry.y)};
      if (inside(above, at) && inside(here, at)) return entry;
    }
    return null;
  }

  static function polygons(loops:Array<materia.cad.PlanarRegion.PlanarLoop>):Array<Array<{x:Float, y:Float}>> {
    return [for (loop in loops) {
      final points:Array<{x:Float, y:Float}> = [];
      for (segment in loop.segments) {
        final count = segment.arc ? Math.max(1, Math.ceil(Math.abs(segment.sweep) / 0.05)).toInt() : 1;
        for (i in 0...count) points.push(segment.pointAt(i / count));
      }
      points;
    }];
  }

  /** Even-odd: inside an outer loop and outside its holes. */
  static function inside(polygons:Array<Array<{x:Float, y:Float}>>, p:{x:Float, y:Float}):Bool {
    var crossings = 0;
    for (polygon in polygons) {
      final n = polygon.length;
      for (i in 0...n) {
        final a = polygon[i], b = polygon[(i + 1) % n];
        if ((a.y > p.y) != (b.y > p.y) && p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)) crossings++;
      }
    }
    return crossings % 2 == 1;
  }
}

/** What bounds the tool centre at one level: where it reaches stock and its holder clears part and fixture, and the grown
 * part shadow it keeps out of (none above the part). */
private class WaterlineLimits {
  /** The fixture's shadow grown by the cutter radius: kept out of, never followed. */
  public final fixture:Null<PlanarRegion>;
  /** Regions to close when the pass is done. */
  public final owned:Array<PlanarRegion>;

  public function new(public final reach:PlanarRegion, public final keep:Null<PlanarRegion>, fixture:Null<PlanarRegion>,
      owned:Array<PlanarRegion>) {
    this.fixture = fixture;
    this.owned = owned;
  }
}

package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.cad.sheetmetal.BendRadialCuts.RadialCutEvent;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.sheetmetal.BoundaryOrigin;
import materia.spatial.Vec2;

/** Exact hole-free, Y-monotone radial sectors derived from authored cuts at a collapsed hem axis. */
class BendRadialCuts {
  static function splitExtrema(outline:WallOutline):WallOutline {
    final segments:Array<Segment> = [];
    final identities:Array<String> = [];
    final origins:Array<BoundaryOrigin> = [];
    final loop = outline.loops()[0];
    for (i in 0...loop.length) {
      final segment = loop[i];
      final identity = outline.identity(0, i);
      final fractions = [0.0, 1.0];
      if (!segment.isLine()) {
        for (sign in [-1.0, 1.0]) {
          final center = segment.arcCenter();
          final extreme = Vec2(center.x, center.y + sign * segment.radius);
          final fraction = segment.fractionAt(extreme);
          if (fraction > 1e-10 && fraction < 1 - 1e-10) fractions.push(fraction);
        }
      }
      fractions.sort(function(a:Float, b:Float):Int {
        return if (a < b) -1 else if (a > b) 1 else 0;
      });
      for (j in 0...(fractions.length - 1)) {
        final first = fractions[j];
        final last = fractions[j + 1];
        origins.push(outline.origin(0, i));
        segments.push(segment.isLine() ? segment : Segment.arc(segment.arcCenter(),
          segment.radius,
          segment.startAngle + segment.sweep * first,
          segment.sweep * (last - first)));
        identities.push(fractions.length == 2
          ? identity : "radial:" + identity.byteLength() + ":" + identity + ":" + role(segment,
          first) + ":" + role(segment,
          last));
      }
    }
    return WallOutline(segments, [], [identities], [origins]);
  }
  static function role(segment:Segment, fraction:Float):String {
    if (fraction == 0) return "start";
    if (fraction == 1) return "end";
    return Math.sin(segment.startAngle + segment.sweep * fraction) < 0 ? "y:min" : "y:max";
  }

  static function events(region:WallOutline, axis:Int):Array<RadialCutEvent> {
    final result:Array<RadialCutEvent> = [];
    final loops = region.loops();
    for (i in 0...loops.length) {
      for (j in 0...loops[i].length) {
        final segment = loops[i][j];
        final identity = region.identity(i, j);
        result.push(RadialCutEvent(axis == 0 ? segment.start.x : segment.start.y, identity + ":start"));
        result.push(RadialCutEvent(axis == 0 ? segment.end.x : segment.end.y, identity + ":end"));
        if (!segment.isLine()) {
          for (cardinal in 0...4) {
            final center = segment.arcCenter();
            final angle = cardinal * Math.PI / 2;
            final point = Vec2(center.x + segment.radius * Math.cos(angle),
              center.y + segment.radius * Math.sin(angle));
            final fraction = segment.fractionAt(point);
            if (fraction >= 0 && fraction <= 1) {
              final role = if (cardinal == 0) "x:max" else if (cardinal == 1) "y:max" else if (cardinal == 2) "x:min"
                else "y:min";
              result.push(RadialCutEvent(axis == 0 ? point.x : point.y, identity + ":" + role));
            }
          }
        }
      }
    }
    result.sort(function(a:RadialCutEvent, b:RadialCutEvent):Int {
      return if (a.value < b.value) -1 else if (a.value > b.value) 1 else std.Comparison.compare(a.identity,
        b.identity);
    });
    final unique:Array<RadialCutEvent> = [];
    for (event in result) {
      if (unique.length == 0
        || event.value - unique[unique.length - 1].value > 1e-10) {
        unique.push(event);
      }
    }
    return unique;
  }
  public static function regions(bend:Bend, allowance:Float):Array<WallOutline> {
    final result:Array<WallOutline> = [];
    final strip = bend.developedRegion(allowance);
    for (cut in bend.cutTools()) {
      for (region in OutlineBoolean.intersection(cut.region, strip, cut.owner)) {
        // Both coordinates partition at authored vertices and arc extrema. A tangency
        // then lands on a cell corner, avoiding a pinched intermediate planar region.
        final xs = events(region, 0);
        final ys = events(region, 1);
        for (i in 0...(xs.length - 1)) {
          for (j in 0...(ys.length - 1)) {
            final left = xs[i];
            final right = xs[i + 1];
            final lower = ys[j];
            final upper = ys[j + 1];
            final cell = WallOutline(WallOutline.polygon([
              Vec2(left.value, lower.value),
              Vec2(right.value, lower.value),
              Vec2(right.value, upper.value),
              Vec2(left.value, upper.value)
            ]).loops()[0],
              [],
              [[
                "partition:y:" + lower.identity,
                "partition:x:" + right.identity,
                "partition:y:" + upper.identity,
                "partition:x:" + left.identity
              ]]);
            for (part in OutlineBoolean.intersection(region, cell, cut.owner)) {
              if (part.loops().length != 1) {
                throw SheetDiagnosis("sheet.radial-cut-partition",
                  "Radial sector retained a hole after analytic partition",
                  ["bend:" + bend.id]);
              }
              result.push(splitExtrema(part));
            }
          }
        }
      }
    }
    return result;
  }
}

/** An authored vertex or arc extremum names each partition boundary independently of its coordinate. */
struct RadialCutEvent {
  public final value:Float;
  public final identity:String;
}

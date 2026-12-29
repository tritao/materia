package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.cad.sheetmetal.BendSeam.SeamInterval;
import materia.spatial.Vec2;

/** Exact seam intervals from analytic boundary intersections, with material on one side only. */
class BendSeam {
  public static function intervals(outline:WallOutline, span:Segment, materialLeft:Bool):Array<SeamInterval> {
    final unique = parameters(outline, span);
    final dx = (span.end.x - span.start.x) / span.length();
    final dy = (span.end.y - span.start.y) / span.length();
    final result:Array<SeamInterval> = [];
    for (i in 0...(unique.length - 1)) {
      final midpoint = span.point((unique[i] + unique[i + 1]) / 2);
      final epsilon = Math.min(1e-6, (unique[i + 1] - unique[i]) * span.length() * 1e-4);
      final sign = materialLeft ? 1 : -1;
      final inside = Vec2(midpoint.x - dy * epsilon * sign, midpoint.y + dx * epsilon * sign);
      final outside = Vec2(midpoint.x + dy * epsilon * sign, midpoint.y - dx * epsilon * sign);
      if (outline.contains(inside) && !outline.contains(outside)) {
        result.push(SeamInterval(unique[i],
          unique[i + 1]));
      }
    }
    return union(result);
  }
  /** Material along a developed interior fold line, including holes and notches. */
  public static function materialIntervals(outline:WallOutline, span:Segment):Array<SeamInterval> {
    final unique = parameters(outline, span);
    final result:Array<SeamInterval> = [];
    for (i in 0...(unique.length - 1)) {
      if (outline.contains(span.point((unique[i] + unique[i + 1]) / 2)))
        result.push(SeamInterval(unique[i], unique[i + 1]));
    }
    return union(result);
  }
  static function parameters(outline:WallOutline, span:Segment):Array<Float> {
    final parameters = [0.0, 1.0];
    for (loop in outline.loops()) {
      for (edge in loop) {
        for (point in OutlineGeometry.intersections(span, edge)) {
          final fraction = span.fractionAt(point);
          if (fraction > 1e-10 && fraction < 1 - 1e-10) parameters.push(fraction);
        }
      }
    }
    parameters.sort(compare);
    final unique:Array<Float> = [];
    for (value in parameters) {
      if (unique.length == 0 || value - unique[unique.length - 1] > 1e-10) unique.push(value);
    }
    return unique;
  }
  public static function union(intervals:Array<SeamInterval>):Array<SeamInterval> {
    final sorted = intervals.copy();
    sorted.sort(function(a:SeamInterval, b:SeamInterval):Int {
      return compare(a.first, b.first);
    });
    final result:Array<SeamInterval> = [];
    for (interval in sorted) {
      if (result.length == 0 || interval.first > result[result.length - 1].last + 1e-10) {
        result.push(SeamInterval(interval.first, interval.last));
      }
      else {
        final previous = result[result.length - 1];
        result[result.length - 1] = SeamInterval(previous.first, Math.max(previous.last, interval.last));
      }
    }
    return result;
  }
  public static function matches(a:Array<SeamInterval>, b:Array<SeamInterval>):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (Math.abs(a[i].first - b[i].first) > 1e-8
        || Math.abs(a[i].last - b[i].last) > 1e-8) {
        return false;
      }
    }
    return true;
  }
  static function compare(a:Float, b:Float):Int {
    return if (a < b) -1 else if (a > b) 1 else 0;
  }
}

/** Fractions of a nominal seam, independent of its width in millimetres. */
struct SeamInterval implements Hashable {

  public function new(public final first:Float, public final last:Float) {}
}

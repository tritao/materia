package camkit.foam;

import camkit.foam.FoamKerfField.FoamKerfSample;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;

struct FoamKerfChord {
  public final sourceSpan:Int;
  public final from:Float;
  public final to:Float;
  public final start:FoamKerfSample;
  public final end:FoamKerfSample;
  public final errorBound:Float;
}

/** Bounded linear approximation of the local variable-offset field on
    exact paired lines/arcs. Fractions retain the original correspondence.
    Adjacent source spans remain separate: sharp corners require joins;
    these chords alone are not a closed executable compensation path.
    Bounds concern the nominal-speed field, not transient thermal accuracy. */
class FoamKerfTrace {
  public final chords:Array<FoamKerfChord> = [];
  public final cells:Int;
  public final maxError:Float;

  public function new(curves:RuledCurves, field:FoamKerfField, feed:Float, winding:Float, tolerance:Float = 0.000001,
      maxCells:Int = 100000, maxDepth:Int = 40) {
    if (!Math.isFinite(feed) || feed <= 0 || !Math.isFinite(winding) || winding == 0 || !Math.isFinite(tolerance)
      || tolerance <= 0 || maxCells < 1 || maxDepth < 0 || maxDepth > 50) {
      throw "Variable foam trace needs curves, field, positive feed/tolerance and bounded budgets";
    }
    var visits = 0;
    var worst = 0.0;
    for (index in 0...curves.spans.length) {
      var span = curves.spans[index];
      var length = RuledGeometry.length(span);
      var sides = RuledGeometry.sides(span);
      var stack = [{from: 0.0, to: 1.0, depth: 0}];
      while (stack.length > 0) {
        var cell = stack.pop();
        if (cell == null) break;
        if (++visits > maxCells) throw 'Variable foam trace cell budget exhausted at span $index';
        var bounds = widths(span, field, feed, cell.from, cell.to);
        var a = error(sides.a, bounds.a, cell.to - cell.from);
        var b = error(sides.b, bounds.b, cell.to - cell.from);
        var bound = Math.max(a, b);
        if (!Math.isFinite(bound)) throw 'Variable foam trace has a nonfinite bound at span $index';
        if (bound <= tolerance) {
          var first = field.at(span, length * cell.from, feed, winding);
          var last = field.at(span, length * cell.to, feed, winding);
          chords.push(new FoamKerfChord(sourceSpan: index,
            from: cell.from,
            to: cell.to,
            start: first,
            end: last,
            errorBound: bound));
          worst = Math.max(worst, bound);
        } else {
          if (cell.depth >= maxDepth) throw 'Variable foam trace depth budget exhausted at span $index';
          var mid = (cell.from + cell.to) / 2;
          stack.push({from: mid, to: cell.to, depth: cell.depth + 1});
          stack.push({from: cell.from, to: mid, depth: cell.depth + 1});
        }
      }
    }
    cells = visits;
    maxError = worst;
  }

  // For p(t)+r(t)n(t), split off a constant lower radius. The constant
  // part has linear interpolation error <= (R+r_low)*angle^2/8. Both
  // the remaining radius vector and its endpoint interpolation have norm
  // <= r_high-r_low, adding <= 2*(r_high-r_low). This bounds equal-parameter
  // error, which also bounds distance to the chord throughout the cell.
  static function error(side:PathGeometry, width:KerfInterval, fraction:Float):Float {
    var arc = switch side {
      case Arc(_, radius, _, sweep): (radius + width.lo / 2) * Math.pow(sweep * fraction, 2) / 8;
      case _: 0.0;
    };
    var size = GeometryTools.length(side);
    var first = GeometryTools.pointAt(side, 0);
    var last = GeometryTools.pointAt(side, size);
    var scale = Math.max(1,
      Math.max(size, Math.max(Math.abs(first.x) + Math.abs(first.y), Math.abs(last.x) + Math.abs(last.y))));
    var angularRoundoff = switch side {
      case Arc(_, radius, start, sweep): 1e-14 * (radius + width.hi / 2) * (1 + Math.abs(start) + Math.abs(sweep));
      case _: 0.0;
    };
    return arc + width.hi - width.lo + 1e-12 * scale + angularRoundoff;
  }

  static function widths(span:PathGeometry, field:FoamKerfField, feed:Float, lo:Float,
      hi:Float):{
        a:KerfInterval,
        b:KerfInterval
      } {
    var sides = RuledGeometry.sides(span);
    var a = ranges(sides.a, lo, hi);
    var b = ranges(sides.b, lo, hi);
    var dx = subtract(b.x, a.x);
    var dy = subtract(b.y, a.y);
    if (span is Ruled(Line(_, _), Line(_, _))) {
      // Preserve correlation: subtracting two independent position boxes
      // loses parallel translation and invents a changing wire slope.
      var length = RuledGeometry.length(span);
      var first = RuledGeometry.pointsAt(span, length * lo);
      var last = RuledGeometry.pointsAt(span, length * hi);
      dx = between(first.b.x - first.a.x, last.b.x - last.a.x);
      dy = between(first.b.y - first.a.y, last.b.y - last.a.y);
    }
    var points = RuledGeometry.pointsAt(span, 0);
    var dz = Math.abs(points.b.z - points.a.z);
    if (!(dz > 0)) throw "Variable foam trace needs distinct station planes";
    var x = square(dx);
    var y = square(dy);
    var lowLength = Math.sqrt(x.lo + y.lo + dz * dz);
    var highLength = Math.sqrt(x.hi + y.hi + dz * dz);
    var total = RuledGeometry.length(span);
    function face(side:PathGeometry, ranges:KerfRanges):KerfInterval {
      var ratio = RuledGeometry.sideLength(side) / total;
      if (!(ratio > 0)) throw "A stationary foam face needs a corner or pivot compensation rule";
      var cross = square(subtract(multiply(dx, ranges.ty), multiply(dy, ranges.tx)));
      var lowNormal = Math.sqrt(dz * dz + cross.lo);
      var highNormal = Math.sqrt(dz * dz + cross.hi);
      // |v_perp| = feed*ratio*sqrt(dz^2+(dx*ty-dy*tx)^2)/|wire|.
      // The station-plane tilt factor is |wire|/|dz|.
      var energy = field.material.k1 * field.powerPerLength / (feed * ratio);
      var low = (field.material.k0 + energy * lowLength / highNormal) * lowLength / dz;
      var high = (field.material.k0 + energy * highLength / lowNormal) * highLength / dz;
      if (Math.isNaN(low) || Math.isNaN(high)) throw "Variable foam kerf bound is indeterminate";
      function clamp(value:Float):Float
        return Math.max(field.wireDiameter, Math.max(field.material.minKerf, Math.min(field.material.maxKerf, value)));
      var result = interval(clamp(low), clamp(high));
      return result with {lo: Math.max(0, result.lo)};
    }
    return {a: face(sides.a, a), b: face(sides.b, b)};
  }

  static function ranges(side:PathGeometry, lo:Float, hi:Float):KerfRanges return switch side {
    case Line(a, b):
      var length = RuledGeometry.sideLength(side);
      if (!(length > 0)) throw "A stationary foam face needs a corner or pivot compensation rule";
      new KerfRanges(x: between(a.x + (b.x - a.x) * lo, a.x + (b.x - a.x) * hi),
        y: between(a.y + (b.y - a.y) * lo, a.y + (b.y - a.y) * hi),
        tx: interval((b.x - a.x) / length, (b.x - a.x) / length),
        ty: interval((b.y - a.y) / length, (b.y - a.y) / length));
    case Arc(center, radius, start, sweep):
      var cosine = trig(start + sweep * lo, start + sweep * hi, false);
      var sine = trig(start + sweep * lo, start + sweep * hi, true);
      var sign = sweep > 0 ? 1.0 : -1.0;
      new KerfRanges(x: interval(center.x + radius * cosine.lo, center.x + radius * cosine.hi),
        y: interval(center.y + radius * sine.lo, center.y + radius * sine.hi),
        tx: multiply(interval(-sign, -sign), sine),
        ty: multiply(interval(sign, sign), cosine));
    case _: throw "Variable foam trace needs local lines and arcs";
  };

  static function trig(a:Float, b:Float, sine:Bool):KerfInterval {
    var lo = Math.min(a, b);
    var hi = Math.max(a, b);
    var phase = sine ? Math.PI / 2 : 0.0;
    if (hi - lo >= 2 * Math.PI) return interval(-1, 1);
    var first = sine ? Math.sin(lo) : Math.cos(lo);
    var last = sine ? Math.sin(hi) : Math.cos(hi);
    var min = Math.min(first, last);
    var max = Math.max(first, last);
    var start = Math.ceil((lo - phase) / Math.PI);
    var end = Math.floor((hi - phase) / Math.PI);
    for (i in 0...(end - start + 1)) {
      var value = Math.cos((start + i) * Math.PI);
      min = Math.min(min, value);
      max = Math.max(max, value);
    }
    var angularRoundoff = 1e-14 * (1 + Math.max(Math.abs(a), Math.abs(b)));
    return interval(min - angularRoundoff, max + angularRoundoff);
  }

  static function interval(lo:Float, hi:Float):KerfInterval {
    if (!Math.isFinite(lo) || !Math.isFinite(hi) || lo > hi) throw "Variable foam interval must be finite and ordered";
    var pad = 1e-14 * Math.max(1e-6, Math.max(Math.abs(lo), Math.abs(hi)));
    return new KerfInterval(lo: lo - pad, hi: hi + pad);
  }

  static function between(a:Float, b:Float):KerfInterval return interval(Math.min(a, b), Math.max(a, b));

  static function subtract(a:KerfInterval, b:KerfInterval):KerfInterval return interval(a.lo - b.hi, a.hi - b.lo);

  static function multiply(a:KerfInterval, b:KerfInterval):KerfInterval {
    var values = [a.lo * b.lo, a.lo * b.hi, a.hi * b.lo, a.hi * b.hi];
    var lo = Math.POSITIVE_INFINITY;
    var hi = Math.NEGATIVE_INFINITY;
    for (value in values) {
      lo = Math.min(lo, value);
      hi = Math.max(hi, value);
    }
    return interval(lo, hi);
  }

  static function square(value:KerfInterval):KerfInterval {
    var low = value.lo <= 0 && value.hi >= 0 ? 0.0 : Math.min(value.lo * value.lo, value.hi * value.hi);
    var high = Math.max(value.lo * value.lo, value.hi * value.hi);
    var result = interval(low, high);
    return result with {lo: Math.max(0, result.lo)};
  }
}

private struct KerfInterval {
  public final lo:Float;
  public final hi:Float;
}

private struct KerfRanges {
  public final x:KerfInterval;
  public final y:KerfInterval;
  public final tx:KerfInterval;
  public final ty:KerfInterval;
}

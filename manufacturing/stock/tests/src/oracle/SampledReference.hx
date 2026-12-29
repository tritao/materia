package oracle;

import materia.stock.CutMove;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.tool.CutterProfile;

/** A closed interval of positions along a ray, in metres. */
typedef Span = {lo:Float, hi:Float};

/**
  The direction of a ray and how it is named: a `Z` ray runs along +Z at
  (u, v) = (x, y), an `X` ray along +X at (u, v) = (y, z) and a `Y` ray along
  +Y at (u, v) = (x, z). Spans are the ray's own coordinate (z, x or y).
 **/
enum ReferenceAxis {
  X;
  Y;
  Z;
}

/**
  Sets along a ray that bracket an unknown one: `inner` is certainly inside
  it and `outer` certainly contains it. Both are sorted and disjoint.
 **/
typedef SpanBounds = {inner:Array<Span>, outer:Array<Span>};

/** One tool motion for the reference: the tool shape and its tip path. */
typedef ReferenceMove = {profile:CutterProfile, geometry:PathGeometry};

/**
  Brute-force reference for the material one move sweeps along a ray, for
  moves the exact OCCT oracle refuses (ramps, helices). It shares no code
  with the simulator core and bounds the answer instead of approximating it.

  The tool axis is +Z and the tool tip follows the path, whose parameter
  `t` runs from 0 to 1 at constant speed. Poses are sampled at `t = i / N`.

  - Inner: the union over samples of the tool's exact intersection with the
    ray. Every sampled pose is part of the sweep, so this lies inside it.
  - Outer: between samples the tool is at most `rho = length / (2N)` from
    the nearest sampled pose (a chord is never longer than its arc), so the
    sweep lies inside the union of sampled tools grown by `rho`. For a solid
    of revolution, the distance from a point to the tool is the 2D distance
    from its (radius, height) to the tool's full, mirrored cross-section, so
    each grown tool meets the ray in a set computed in closed form.

  Vertical rays meet each tool in heights along a vertical line of the
  section. Horizontal rays meet it in a chord of the horizontal disc at the
  ray's height: radius R(h) for the tool and G(h) for the grown tool, where
  G(h) is the widest point at height h within `rho` of the profile.

  Checks against these bounds are set containment, so a wrong reference can
  only raise a false alarm, never pass a wrong answer.
 **/
class SampledReference {
  /**
    Bounds on the set of positions that `geometry` sweeps `profile` through
    along the `axis` ray at (u, v); see `ReferenceAxis` for the naming.
   **/
  public static function sweepAlong(axis:ReferenceAxis,
      profile:CutterProfile,
      geometry:PathGeometry,
      u:Float,
      v:Float,
      samples:Int):SpanBounds return switch axis {
        case Z:
          sweep(profile, geometry, u, v, samples);
        case X:
          sweepHorizontal(profile, geometry, true, u, v, samples);
        case Y:
          sweepHorizontal(profile, geometry, false, u, v, samples);
      };

  /**
    Horizontal rays: along +X at (y, z) when `alongX`, else along +Y at
    (x, z). At height h above the tip each pose is a disc of radius R(h),
    and grown by `rho` a disc of radius G(h), about the pose's axis.
   **/
  static function sweepHorizontal(profile:CutterProfile,
      geometry:PathGeometry,
      alongX:Bool,
      u:Float,
      v:Float,
      samples:Int):SpanBounds {
    if (samples < 1) throw "sampled reference needs at least one sample step";
    final path = SampledPath(geometry);
    final section = Section(profile);
    final rho = path.length / (2 * samples) * (1 + 1e-9);
    final inner:Array<Span> = [];
    final outer:Array<Span> = [];
    for (i in 0...samples + 1) {
      final t = i / samples;
      final d = Math.abs(u - (alongX ? path.y(t) : path.x(t)));
      if (d > section.reach + rho) continue;
      final h = v - path.z(t);
      final centre = alongX ? path.x(t) : path.y(t);
      final radius = section.radius(h);
      if (radius >= d) {
        final half = Math.sqrt(radius * radius - d * d);
        inner.push({lo: centre - half, hi: centre + half});
        outer.push({lo: centre - half, hi: centre + half});
      }
      final grown = section.grown(h, rho);
      if (grown >= d) {
        final half = Math.sqrt(grown * grown - d * d);
        outer.push({lo: centre - half, hi: centre + half});
      }
    }
    return {inner: merge(inner), outer: merge(outer)};
  }

  /** Bounds on the set of heights that `geometry` sweeps `profile` through along the ray at (x, y). */
  public static function sweep(profile:CutterProfile, geometry:PathGeometry, x:Float, y:Float, samples:Int):SpanBounds {
    if (samples < 1) throw "sampled reference needs at least one sample step";
    final path = SampledPath(geometry);
    final section = Section(profile);
    // Relative margin for rounding in the pose positions.
    final rho = path.length / (2 * samples) * (1 + 1e-9);
    final inner:Array<Span> = [];
    final outer:Array<Span> = [];
    for (i in 0...samples + 1) {
      final t = i / samples;
      final dx = x - path.x(t);
      final dy = y - path.y(t);
      final d = Math.sqrt(dx * dx + dy * dy);
      if (d > section.reach + rho) continue;
      final tipZ = path.z(t);
      final pose = section.inside(d);
      for (span in pose) inner.push({lo: span.lo + tipZ, hi: span.hi + tipZ});
      for (span in pose) outer.push({lo: span.lo + tipZ, hi: span.hi + tipZ});
      if (rho > 0) {
        for (span in section.near(d, rho)) outer.push({lo: span.lo + tipZ, hi: span.hi + tipZ});
      }
    }
    return {inner: merge(inner), outer: merge(outer)};
  }

  /**
    Bounds on the material left on the ray at (x, y) after cutting `initial`
    with `moves`: `inner` (initial minus every move's outer sweep) certainly
    remains and `outer` (initial minus every inner sweep) contains all that
    remains.
   **/
  public static function remaining(initial:Array<Span>,
      moves:Array<ReferenceMove>, x:Float, y:Float, samples:Int):SpanBounds return remainingAlong(Z,
    initial,
    moves,
    x,
    y,
    samples);

  /** `remaining` along the `axis` ray at (u, v); see `ReferenceAxis` for the naming. */
  public static function remainingAlong(axis:ReferenceAxis,
      initial:Array<Span>,
      moves:Array<ReferenceMove>,
      u:Float,
      v:Float,
      samples:Int):SpanBounds {
    var inner = merge(initial);
    var outer = merge(initial);
    for (move in moves) {
      final swept = sweepAlong(axis, move.profile, move.geometry, u, v, samples);
      inner = subtract(inner, swept.outer);
      outer = subtract(outer, swept.inner);
    }
    return {inner: inner, outer: outer};
  }

  /** Reference moves cutting with each move's whole tool profile. */
  public static function fromCutMoves(moves:Array<CutMove>):Array<ReferenceMove> return [for (move in moves)
    switch move.motion {
      case Path(geometry):
        {profile: move.tool.profile(), geometry: geometry};
      case Framed(_, _):
        throw "the sampled reference covers moves along +Z only";
      case Wire(_):
        throw "the mill reference does not support wire sweeps";
    }];

  /**
    True when `inner` ⊆ `candidate` ⊆ `outer`, allowing `slack` metres of
    rounding: each set is shrunk by `slack` before it must fit inside the
    next one grown by `slack`.
   **/
  public static function contains(inner:Array<Span>,
      candidate:Array<Span>, outer:Array<Span>, slack:Float):Bool return subset(erode(inner, slack),
    dilate(candidate, slack)) && subset(erode(candidate, slack),
    dilate(outer, slack));

  /** Total length of a set of spans. */
  public static function measure(spans:Array<Span>):Float {
    var total = 0.0;
    for (span in merge(spans)) total += span.hi - span.lo;
    return total;
  }

  /** Sorted, disjoint union; touching spans join. */
  public static function merge(spans:Array<Span>):Array<Span> {
    final sorted = [for (span in spans) if (span.hi >= span.lo) {
      lo: span.lo, hi: span.hi
    }];
    sorted.sort((a, b) -> std.Comparison.compare(a.lo, b.lo));
    final merged:Array<Span> = [];
    for (span in sorted) {
      final last = merged.length == 0 ? null : merged[merged.length - 1];
      if (last != null && span.lo <= last.hi)
        merged[merged.length - 1] = {lo: last.lo, hi: Math.max(last.hi, span.hi)};
      else merged.push({lo: span.lo, hi: span.hi});
    }
    return merged;
  }

  /** `a` minus the open interior of `b`: a closed set minus a closed set, closed again. */
  public static function subtract(a:Array<Span>, b:Array<Span>):Array<Span> {
    final cut = merge(b);
    final result:Array<Span> = [];
    for (span in merge(a)) {
      var lo = span.lo;
      var alive = true;
      for (hole in cut) {
        if (hole.hi <= lo || hole.lo >= span.hi) continue;
        if (hole.lo > lo) result.push({lo: lo, hi: hole.lo});
        if (hole.hi >= span.hi) {
          alive = false;
          break;
        }
        lo = hole.hi;
      }
      if (alive) result.push({lo: lo, hi: span.hi});
    }
    return merge(result);
  }

  static function dilate(spans:Array<Span>, by:Float):Array<Span> return merge([for (span in spans) {
    lo: span.lo - by, hi: span.hi + by
  }]);

  static function erode(spans:Array<Span>,
      by:Float):Array<Span> return [for (span in merge(spans)) if (span.hi - span.lo > 2 * by) {
        lo: span.lo + by, hi: span.hi - by
      }];

  /** Every span of `a` lies inside one span of `b` (both merged). */
  static function subset(a:Array<Span>, b:Array<Span>):Bool {
    for (span in a) {
      var covered = false;
      for (other in b) {
        if (other.lo <= span.lo && span.hi <= other.hi) {
          covered = true;
          break;
        }
      }
      if (!covered) return false;
    }
    return true;
  }
}

/** A tool-tip path with constant-speed parameter t in [0, 1]. */
private class SampledPath {
  public final length:Float;

  public function new(final geometry:PathGeometry) {
    length = switch geometry {
      case Ruled(_, _):
        throw "Point-tool reference cannot certify a wire slab";
      case Line(a, b):
        Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y) + (b.z - a.z) * (b.z - a.z));
      case Arc(_, radius, _, sweep):
        Math.abs(radius * sweep);
      case Circular(_, radius, _, sweep, plane, rise):
        if (plane != XY) throw "sampled reference only sweeps XY arcs and helices";
        Math.sqrt(radius * sweep * radius * sweep + rise * rise);
    };
  }

  public function x(t:Float):Float return switch geometry {
    case Ruled(_, _):
      throw "Point-tool reference cannot certify a wire slab";
    case Line(a, b):
      a.x + (b.x - a.x) * t;
    case Arc(c, radius, start, sweep):
      c.x + radius * Math.cos(start + sweep * t);
    case Circular(c, radius, start, sweep, _, _):
      c.x + radius * Math.cos(start + sweep * t);
  };

  public function y(t:Float):Float return switch geometry {
    case Ruled(_, _):
      throw "Point-tool reference cannot certify a wire slab";
    case Line(a, b):
      a.y + (b.y - a.y) * t;
    case Arc(c, radius, start, sweep):
      c.y + radius * Math.sin(start + sweep * t);
    case Circular(c, radius, start, sweep, _, _):
      c.y + radius * Math.sin(start + sweep * t);
  };

  public function z(t:Float):Float return switch geometry {
    case Ruled(_, _):
      throw "Point-tool reference cannot certify a wire slab";
    case Line(a, b):
      a.z + (b.z - a.z) * t;
    case Arc(c, _, _, _):
      c.z;
    case Circular(c, _, _, _, _, rise):
      c.z + rise * t;
  };
}

/**
  The tool's cross-section in (r, z) with the tip at the origin. `inside`
  and `near` answer for the vertical line at radius `d` >= 0.
 **/
private class Section {
  /** No part of the tool is further than this from its axis. */
  public final reach:Float;
  final height:Float;
  final top:Float;

  public function new(final profile:CutterProfile) {
    height = profile.height();
    top = profile.topRadius();
    var widest = 0.0;
    for (segment in profile.segments) {
      switch segment {
        case Line(r0, _, r1, _, _):
          widest = Math.max(widest, Math.max(r0, r1));
        case Arc(cr, cz, r0, z0, _, _, _):
          widest = Math.max(widest, cr + Math.sqrt((r0 - cr) * (r0 - cr) + (z0 - cz) * (z0 - cz)));
      }
    }
    reach = widest;
  }

  /**
    Heights where the line r = d is inside the tool. Heights never decrease
    along the profile, so the tool at height z is r <= R(z), and each segment
    contributes the heights in its range where its radius reaches d.
   **/
  public function inside(d:Float):Array<Span> {
    final spans:Array<Span> = [];
    for (segment in profile.segments) {
      switch segment {
        case Line(r0, z0, r1, z1, _):
          if (z1 == z0) {
            if (Math.max(r0, r1) >= d) spans.push({lo: z0, hi: z0});
          } else if (r1 == r0) {
            if (r0 >= d) spans.push({lo: z0, hi: z1});
          } else {
            // r(z) = r0 + (r1 - r0) s with s = (z - z0) / (z1 - z0) in [0, 1].
            final s = (d - r0) / (r1 - r0);
            if (r1 > r0) {
              if (s <= 1) spans.push({lo: z0 + (z1 - z0) * Math.max(0.0, s), hi: z1});
            } else if (s >= 0) {
              spans.push({lo: z0, hi: z0 + (z1 - z0) * Math.min(1.0, s)});
            }
          }
        case Arc(cr, cz, r0, z0, r1, z1, _):
          final arc = ArcGeometry.of(cr, cz, r0, z0, r1, z1);
          // Points of the arc with cr + R cos(a) >= d.
          final k = (d - cr) / arc.radius;
          if (k > 1) continue;
          final half = k <= -1 ? Math.PI : Math.acos(k);
          for (turn in -1...2) {
            final lo = Math.max(arc.low, -half + 2 * Math.PI * turn);
            final hi = Math.min(arc.high, half + 2 * Math.PI * turn);
            if (lo <= hi) spans.push(arc.heights(lo, hi));
          }
      }
    }
    return SampledReference.merge(spans);
  }

  /**
    Heights on the line r = d within `rho` of the boundary of the full,
    mirrored section: the profile, its mirror image and the flat top.
   **/
  public function near(d:Float, rho:Float):Array<Span> {
    final spans:Array<Span> = [];
    for (mirror in [1.0, -1.0]) {
      for (segment in profile.segments) {
        switch segment {
          case Line(r0, z0, r1, z1, _):
            capsule(mirror * r0, z0, mirror * r1, z1, d, rho, spans);
          case Arc(cr, cz, r0, z0, r1, z1, _):
            annularSector({cr: mirror * cr, cz: cz, r0: mirror * r0, z0: z0, r1: mirror * r1, z1: z1}, d, rho, spans);
        }
      }
    }
    capsule(-top, height, top, height, d, rho, spans);
    return SampledReference.merge(spans);
  }

  /**
    The tool's radius R(h) at height `h` above the tip, the larger one at a
    horizontal step, or -1 outside the tool's heights. Each segment gives its
    widest point at that height; R is the widest of those.
   **/
  public function radius(h:Float):Float {
    var widest = -1.0;
    for (segment in profile.segments) {
      switch segment {
        case Line(r0, z0, r1, z1, _):
          if (h < Math.min(z0, z1) || h > Math.max(z0, z1)) continue;
          if (z1 == z0) widest = Math.max(widest, Math.max(r0, r1));
          else widest = Math.max(widest, r0 + (r1 - r0) * (h - z0) / (z1 - z0));
        case Arc(cr, cz, r0, z0, r1, z1, _):
          if (h < Math.min(z0, z1) || h > Math.max(z0, z1)) continue;
          final arc = ArcGeometry.of(cr, cz, r0, z0, r1, z1);
          // Points cz + R sin(a) = h, on either side of the centre.
          final a = Math.asin(Math.max(-1.0, Math.min(1.0, (h - cz) / arc.radius)));
          for (angle in [a, Math.PI - a]) {
            if (arc.covers(angle)) {
              widest = Math.max(widest,
                cr + arc.radius * Math.cos(angle));
            }
          }
      }
    }
    return widest;
  }

  /**
    The radius G(h) of the tool grown by `rho` at height `h` above the tip, or
    -1 where the grown tool does not reach. A point at radius r >= 0 is within
    `rho` of the tool exactly when its (r, h) is within `rho` of the half
    section {0 <= r' <= R(h')}; the widest such point at height h comes from
    the profile curve, so G(h) is the widest point at height h of the union of
    discs of radius `rho` centred on the profile, taken segment by segment,
    and the grown tool at height h is the disc of radius G(h).
   **/
  public function grown(h:Float, rho:Float):Float {
    var widest = -1.0;
    for (segment in profile.segments) {
      switch segment {
        case Line(r0, z0, r1, z1, _):
          // The profile allows a rounding-sized dip in height; order the ends.
          widest = Math.max(widest, z0 <= z1 ? grownLine(r0, z0, r1, z1, h, rho) : grownLine(r1, z1, r0, z0, h, rho));
        case Arc(cr, cz, r0, z0, r1, z1, _):
          widest = Math.max(widest, grownArc({cr: cr, cz: cz, r0: r0, z0: z0, r1: r1, z1: z1}, h, rho));
      }
    }
    return widest;
  }

  /**
    Widest point at height `h` within `rho` of segment A-B with z0 <= z1:
    the maximum over its heights z in reach of r(z) + sqrt(rho² - (z - h)²),
    a linear plus a concave function of z, found where its slope vanishes and
    clamped to the heights in reach.
   **/
  static function grownLine(r0:Float, z0:Float, r1:Float, z1:Float, h:Float, rho:Float):Float {
    final lo = Math.max(z0, h - rho);
    final hi = Math.min(z1, h + rho);
    if (lo > hi) return -1;
    if (z1 == z0) return Math.max(r0, r1) + lift(rho, z0 - h);
    final slope = (r1 - r0) / (z1 - z0);
    // d/dz: slope - (z - h) / sqrt(rho² - (z - h)²) = 0.
    final z = Math.max(lo, Math.min(hi, h + rho * slope / Math.sqrt(1 + slope * slope)));
    return r0 + slope * (z - z0) + lift(rho, z - h);
  }

  /**
    Widest point at height `h` within `rho` of a profile arc. That set is the
    discs about the two ends and the points whose angle about the centre lies
    in the arc's range and whose distance from the centre is within `rho` of
    the arc radius; the latter is bounded by the circles of radius R ± rho
    and radial pieces that lie inside the end discs. So the widest point is
    an end disc's, or a crossing of the line with one of those circles at an
    angle in range.
   **/
  static function grownArc(segment:ProfileArc, h:Float, rho:Float):Float {
    final arc = ArcGeometry.of(segment.cr, segment.cz, segment.r0, segment.z0, segment.r1, segment.z1);
    var widest = -1.0;
    if (Math.abs(segment.z0 - h) <= rho) widest = Math.max(widest, segment.r0 + lift(rho, segment.z0 - h));
    if (Math.abs(segment.z1 - h) <= rho) widest = Math.max(widest, segment.r1 + lift(rho, segment.z1 - h));
    final dz = h - arc.cz;
    for (circle in [arc.radius + rho, arc.radius - rho]) {
      if (circle <= 0 || Math.abs(dz) > circle) continue;
      final dr = Math.sqrt(circle * circle - dz * dz);
      for (side in [dr, -dr]) {
        if (arc.covers(Math.atan2(dz, side))) widest = Math.max(widest, segment.cr + side);
      }
    }
    return widest;
  }

  /** sqrt(rho² - dz²), zero where rounding takes it below. */
  static function lift(rho:Float, dz:Float):Float return Math.sqrt(Math.max(0.0, rho * rho - dz * dz));

  /** The rho-neighbourhood of segment A-B, on the line r = d. */
  static function capsule(ar:Float, az:Float, br:Float, bz:Float, d:Float, rho:Float, spans:Array<Span>):Void {
    disk(ar, az, rho, d, spans);
    disk(br, bz, rho, d, spans);
    final length = Math.sqrt((br - ar) * (br - ar) + (bz - az) * (bz - az));
    if (length == 0) return;
    final ur = (br - ar) / length;
    final uz = (bz - az) / length;
    // Points (d, z) with 0 <= u.(p - A) <= length and -rho <= n.(p - A) <= rho.
    final clip = Clip();
    final along = ur * (d - ar) - uz * az;
    clip.within(along, uz, 0, length);
    final across = -uz * (d - ar) - ur * az;
    clip.within(across, ur, -rho, rho);
    if (clip.lo <= clip.hi) spans.push({lo: clip.lo, hi: clip.hi});
  }

  /** The rho-neighbourhood of a minor arc, on the line r = d. */
  static function annularSector(segment:ProfileArc, d:Float, rho:Float, spans:Array<Span>):Void {
    final cr = segment.cr;
    final cz = segment.cz;
    final r0 = segment.r0;
    final z0 = segment.z0;
    final r1 = segment.r1;
    final z1 = segment.z1;
    disk(r0, z0, rho, d, spans);
    disk(r1, z1, rho, d, spans);
    final radius = Math.sqrt((r0 - cr) * (r0 - cr) + (z0 - cz) * (z0 - cz));
    final outerR = radius + rho;
    final innerR = radius - rho;
    final dr = d - cr;
    if (Math.abs(dr) > outerR) return;
    final h = Math.sqrt(outerR * outerR - dr * dr);
    final rings:Array<Span> = [];
    if (innerR <= 0 || Math.abs(dr) >= innerR) {
      rings.push({lo: cz - h, hi: cz + h});
    } else {
      final g = Math.sqrt(innerR * innerR - dr * dr);
      rings.push({lo: cz - h, hi: cz - g});
      rings.push({lo: cz + g, hi: cz + h});
    }
    // The wedge swept by a minor arc is convex: the two half-planes on the
    // arc's side of its end radii.
    final ar = r0 - cr;
    final az = z0 - cz;
    final br = r1 - cr;
    final bz = z1 - cz;
    final turn = ar * bz - az * br >= 0 ? 1.0 : -1.0;
    for (ring in rings) {
      final clip = Clip {lo = ring.lo, hi = ring.hi};
      // cross(A, p - c) * turn >= 0 and cross(p - c, B) * turn >= 0, with
      // p - c = (dr, z - cz) and cross(u, v) = u.r v.z - u.z v.r.
      clip.within(turn * (-ar * cz - az * dr), turn * ar, 0, Math.POSITIVE_INFINITY);
      clip.within(turn * (dr * bz + cz * br), -turn * br, 0, Math.POSITIVE_INFINITY);
      if (clip.lo <= clip.hi) spans.push({lo: clip.lo, hi: clip.hi});
    }
  }

  static function disk(cr:Float, cz:Float, rho:Float, d:Float, spans:Array<Span>):Void {
    final dr = d - cr;
    if (Math.abs(dr) > rho) return;
    final h = Math.sqrt(rho * rho - dr * dr);
    spans.push({lo: cz - h, hi: cz + h});
  }
}

private typedef ProfileArc = {
  cr:Float,
  cz:Float,
  r0:Float,
  z0:Float,
  r1:Float,
  z1:Float
}

/** Heights z where `offset + slope * z` lies in [min, max], narrowed in place. */
private class Clip {
  public var lo = Math.NEGATIVE_INFINITY;
  public var hi = Math.POSITIVE_INFINITY;

  public function new() {}

  public function within(offset:Float, slope:Float, min:Float, max:Float):Void {
    if (slope == 0) {
      if (offset < min || offset > max) {
        lo = Math.POSITIVE_INFINITY;
        hi = Math.NEGATIVE_INFINITY;
      }
      return;
    }
    final a = (min - offset) / slope;
    final b = (max - offset) / slope;
    lo = Math.max(lo, Math.min(a, b));
    hi = Math.min(hi, Math.max(a, b));
  }
}

/** A profile arc as a centre, radius and angle range [low, high]. */
private class ArcGeometry {

  function new(public final cz:Float, public final radius:Float, public final low:Float, public final high:Float) {}

  public static function of(cr:Float, cz:Float, r0:Float, z0:Float, r1:Float, z1:Float):ArcGeometry {
    final start = Math.atan2(z0 - cz, r0 - cr);
    var sweep = Math.atan2(z1 - cz, r1 - cr) - start;
    while (sweep > Math.PI) sweep -= 2 * Math.PI;
    while (sweep <= -Math.PI) sweep += 2 * Math.PI;
    final radius = Math.sqrt((r0 - cr) * (r0 - cr) + (z0 - cz) * (z0 - cz));
    return ArcGeometry(cz, radius, Math.min(start, start + sweep), Math.max(start, start + sweep));
  }

  /** True when angle `a`, taken modulo a turn, lies in [low, high]. */
  public function covers(a:Float):Bool {
    for (turn in -2...3) {
      final turned = a + 2 * Math.PI * turn;
      if (turned >= low - 1e-12 && turned <= high + 1e-12) return true;
    }
    return false;
  }

  /** Range of cz + R sin(a) for a in [lo, hi]. */
  public function heights(lo:Float, hi:Float):Span {
    final a = cz + radius * Math.sin(lo);
    final b = cz + radius * Math.sin(hi);
    var min = Math.min(a, b);
    var max = Math.max(a, b);
    for (turn in -2...3) {
      final top = Math.PI / 2 + 2 * Math.PI * turn;
      if (top >= lo && top <= hi) max = cz + radius;
      final bottom = -Math.PI / 2 + 2 * Math.PI * turn;
      if (bottom >= lo && bottom <= hi) min = cz - radius;
    }
    return {lo: min, hi: max};
  }
}

package materia.cad;

import CadKit;
/** Geometry fields for a planar line or circular-arc boundary segment. */
typedef PlanarSegmentSpec = {
  arc:Bool,
  x0:Float,
  y0:Float,
  x1:Float,
  y1:Float,
  ?cx:Float,
  ?cy:Float,
  ?radius:Float,
  ?startAngle:Float,
  ?sweep:Float
}

/** One piece of a planar boundary, in the plane's units: a line, or an arc about (cx, cy) running `sweep` radians from `startAngle`. */
class PlanarSegment {
  public final arc:Bool;
  public final x0:Float;
  public final y0:Float;
  public final x1:Float;
  public final y1:Float;
  public final cx:Float;
  public final cy:Float;
  public final radius:Float;
  public final startAngle:Float;
  /** Signed, about +z: positive runs counter-clockwise. Zero for a line. */
  public final sweep:Float;

  public function new(spec:PlanarSegmentSpec) {
    this.arc = spec.arc;
    this.x0 = spec.x0;
    this.y0 = spec.y0;
    this.x1 = spec.x1;
    this.y1 = spec.y1;
    this.cx = spec.cx ?? 0.0;
    this.cy = spec.cy ?? 0.0;
    this.radius = spec.radius ?? 0.0;
    this.startAngle = spec.startAngle ?? 0.0;
    this.sweep = spec.sweep ?? 0.0;
  }

  public function length():Float return arc
    ? radius * Math.abs(sweep) : Math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));

  /** The same piece run the other way. */
  public function reversed():PlanarSegment return PlanarSegment({
    arc: arc,
    x0: x1,
    y0: y1,
    x1: x0,
    y1: y0,
    cx: cx,
    cy: cy,
    radius: radius,
    startAngle: startAngle + sweep,
    sweep: -sweep
  });

  /** The point `fraction` (0 to 1) of the way along, by arc angle or by chord. */
  public function pointAt(fraction:Float):{x:Float, y:Float} {
    if (!arc) return {x: x0 + (x1 - x0) * fraction, y: y0 + (y1 - y0) * fraction};
    final angle = startAngle + sweep * fraction;
    return {x: cx + radius * Math.cos(angle), y: cy + radius * Math.sin(angle)};
  }

  /** The integral of (x dy - y dx) / 2 along the piece: summed round a loop it is the loop's signed area. */
  public function areaTerm():Float {
    if (!arc) return (x0 * y1 - x1 * y0) * 0.5;
    final end = startAngle + sweep;
    return (radius * radius * sweep
      + radius * (cx * (Math.sin(end) - Math.sin(startAngle)) - cy * (Math.cos(end) - Math.cos(startAngle)))) * 0.5;
  }
}

/** A closed boundary of a planar face: its segments end to end. */
class PlanarLoop {
  /** Which face of the region it bounds. */
  public final face:Int;

  public function new(face:Int, public final outer:Bool, public final z:Float,
      public final segments:Array<PlanarSegment>) {
    this.face = face;
  }

  /** Positive when the loop runs counter-clockwise seen from +z. */
  public function signedArea():Float {
    var total = 0.0;
    for (segment in segments) total += segment.areaTerm();
    return total;
  }

  public function length():Float {
    var total = 0.0;
    for (segment in segments) total += segment.length();
    return total;
  }

  public function reversed():PlanarLoop {
    final back = [for (index in 0...segments.length) segments[segments.length - 1 - index].reversed()];
    return PlanarLoop(face, outer, z, back);
  }

  /** Starts at segment `index`. */
  public function startingAt(index:Int):PlanarLoop return PlanarLoop(face,
    outer,
    z,
    segments.slice(index).concat(segments.slice(0, index)));
}

/**
 * A planar region: a planar face, or several, with holes. Slicing works on these: a section of a
 * solid, its offsets, and booleans between regions all give regions. Owns its shape.
 */
class PlanarRegion implements std.Disposable {

  public function new(public final shape:Shape) {}

  /**
   * The region of `solid` on the plane z = `height` (the solid's own units), moved down to z = 0 so that
   * the sections of every layer lie in one plane and can be combined with booleans.
   */
  public static function section(solid:Shape, height:Float):PlanarRegion {
    final cut = solid.section(Geometry.vec3(0.0, 0.0, height), Geometry.vec3(0.0, 0.0, 1.0));
    defer cut.close();
    final level = cut.translate(Geometry.vec3(0.0, 0.0, -height));
    return PlanarRegion(level);
  }

  public function faceCount():Int return shape.subshapeCount(CadKit.ShapeKind.Face);

  public function isEmpty():Bool return faceCount() == 0;

  public function area():Float return isEmpty() ? 0.0 : shape.area();

  /** Positive grows the region (holes shrink); negative shrinks it. */
  public function offset(distance:Float):PlanarRegion return PlanarRegion(shape.planarOffset(distance));

  public function cut(other:PlanarRegion):PlanarRegion return PlanarRegion(shape.planarCut(other.shape));

  public function common(other:PlanarRegion):PlanarRegion return PlanarRegion(shape.planarCommon(other.shape));

  public function fuse(other:PlanarRegion):PlanarRegion return PlanarRegion(shape.planarFuse(other.shape));

  /**
   * Every boundary loop, outer loops counter-clockwise and holes clockwise, so the material is always on
   * the left. Lines and circular arcs are exact; other curves are cut into lines within `chordTolerance`.
   */
  public function loops(chordTolerance:Float = 0.00001):Array<PlanarLoop> {
    if (isEmpty()) return [];
    final bytes = shape.planarBoundary(chordTolerance);
    final count = (bytes.length / 112).toInt();
    final result:Array<PlanarLoop> = [];
    var current:Array<PlanarSegment> = [];
    var key = -1;
    var face = 0;
    var outer = false;
    var z = 0.0;
    function finish():Void {
      if (current.length == 0) return;
      final loop = PlanarLoop(face, outer, z, current);
      final area = loop.signedArea();
      result.push((outer && area < 0.0) || (!outer && area > 0.0) ? loop.reversed() : loop);
      current = [];
    }
    for (index in 0...count) {
      final at = index * 112;
      function value(slot:Int):Float return bytes.getDouble(at + slot * 8);
      final segmentFace = value(0).toInt();
      final wire = value(1).toInt();
      final wireKey = segmentFace * 100000 + wire;
      if (wireKey != key) {
        finish();
        key = wireKey;
        face = segmentFace;
        outer = value(2) != 0.0;
        z = value(6);
      }
      current.push(PlanarSegment({
        arc: value(3) != 0.0,
        x0: value(4),
        y0: value(5),
        x1: value(7),
        y1: value(8),
        cx: value(9),
        cy: value(10),
        radius: value(11),
        startAngle: value(12),
        sweep: value(13)
      }));
    }
    finish();
    return result;
  }

  public function close():Void shape.close();

  public function dispose():Void {
    close();
  }
}

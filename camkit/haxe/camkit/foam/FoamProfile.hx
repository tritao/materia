package camkit.foam;

import cadkit.PlanarRegion;
import cadkit.Shape;
import camkit.CamContour;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;

typedef SampledFoamProfile = {
  final contour:CamContour;
  final knots:Array<Int>;
}

/** Closed section in local XY, at station Z. Exact lines/arcs, SI units.
    CAD section input uses millimetres; its noncircular curves are sampled by
    CadKit to the requested chord tolerance. No native handles are retained. */
class FoamProfile {
  public final segments:Array<PathGeometry>;
  public final station:Float;
  public final length:Float;
  public final signedArea:Float;

  public function new(segments:Array<PathGeometry>) {
    if (segments.length == 0) throw "Foam profile needs a closed boundary";
    this.segments = segments.copy();
    var total = 0.0;
    var area = 0.0;
    var z = 0.0;
    for (i in 0...segments.length) {
      var geometry = segments[i];
      switch geometry {
        case Line(a, b):
          area += (a.x * b.y - b.x * a.y) / 2;
        case Arc(center, radius, start, sweep):
          if (!Math.isFinite(radius) || radius <= 0 || !Math.isFinite(start) || !Math.isFinite(sweep) || sweep == 0
            || Math.abs(sweep) > 2 * Math.PI + 1e-12) {
            throw "Invalid foam profile arc";
          }
          var end = start + sweep;
          area += (radius * radius * sweep
            + radius * (center.x * (Math.sin(end) - Math.sin(start)) - center.y * (Math.cos(end) - Math.cos(start))))
            / 2;
        case _: throw "Foam profile needs local XY lines or arcs";
      }
      var size = GeometryTools.length(geometry);
      var a = GeometryTools.pointAt(geometry, 0);
      var b = GeometryTools.pointAt(geometry, size);
      if (i == 0) z = a.z;
      for (point in [a, b]) {
        if (!Math.isFinite(point.x) || !Math.isFinite(point.y) || !Math.isFinite(point.z)
          || Math.abs(point.z - z) > 1e-12) {
          throw "Foam profile must be finite and lie in one section plane";
        }
      }
      if (!Math.isFinite(size) || size <= 0) throw "Foam profile segments must have positive length";
      var next = GeometryTools.pointAt(segments[(i + 1) % segments.length], 0);
      if (b.distanceTo(next) > 1e-9) throw "Foam profile boundary is not closed and continuous";
      total += size;
    }
    if (!Math.isFinite(total) || !Math.isFinite(area) || area == 0) throw "Foam profile has no finite area";
    station = z;
    length = total;
    signedArea = area;
  }

  /** A single outer boundary of a borrowed CAD shape already in the section
      frame. Station and chordTolerance are metres; shape coordinates are mm. */
  public static function section(local:Shape, station:Float, chordTolerance:Float,
      maxSegments:Int = 100000):FoamProfile {
    if (!Math.isFinite(station) || !Math.isFinite(chordTolerance) || chordTolerance <= 0 || maxSegments < 1) {
      throw "Foam section needs finite geometry and positive tolerance/budget";
    }
    var region = PlanarRegion.section(local, station * 1000);
    try {
      var result = fromRegion(region, station, chordTolerance, maxSegments);
      region.close();
      return result;
    } catch (error:Exception) {
      region.close();
      throw error;
    }
  }

  /** Borrow a CAD planar region in mm and restore its profile at station (m).
      Disconnected regions, holes and collapsed offsets are refused. */
  public static function fromRegion(region:PlanarRegion, station:Float, chordTolerance:Float,
      maxSegments:Int = 100000):FoamProfile {
    if (!Math.isFinite(station) || !Math.isFinite(chordTolerance) || chordTolerance <= 0 || maxSegments < 1) {
      throw "Foam region needs finite station and positive tolerance/budget";
    }
    var loops = region.loops(chordTolerance * 1000);
    if (loops.length != 1 || !loops[0].outer) {
      throw 'Foam profile at station ${station * 1000} mm needs one outer boundary; got ${loops.length} boundaries';
    }
    if (loops[0].segments.length > maxSegments) throw "Foam section segment budget exhausted";
    var segments:Array<PathGeometry> = [
      for (segment in loops[0].segments) segment.arc ? Arc(new Vec3(segment.cx / 1000, segment.cy / 1000, station),
        segment.radius / 1000, segment.startAngle, segment.sweep) : Line(new Vec3(segment.x0 / 1000, segment.y0 / 1000,
        station), new Vec3(segment.x1 / 1000, segment.y1 / 1000, station))
    ];
    // A full circle's seam carries no feature. Use the same radial origin at
    // both stations instead of inheriting arbitrary B-rep seam parameters.
    if (segments.length == 1) switch segments[0] {
      case Arc(center, radius, _, sweep):
        if (Math.abs(Math.abs(sweep) - 2 * Math.PI) < 1e-10) {
          segments[0] = Arc(center, radius, 0, sweep > 0 ? 2 * Math.PI : -2 * Math.PI);
        }
      case _:
    }
    return new FoamProfile(segments);
  }

  public function reversed():FoamProfile return new FoamProfile([for (i in 0...segments.length)
    switch segments[segments.length - 1 - i] {
      case Line(a, b): Line(b, a);
      case Arc(c, r, start, sweep): Arc(c, r, start + sweep, -sweep);
      case _: throw "Profile reversal needs local lines or arcs";
    }]);

  public function startingAt(index:Int):FoamProfile {
    if (index < 0 || index >= segments.length) throw "Profile start segment is out of range";
    return new FoamProfile(segments.slice(index).concat(segments.slice(0, index)));
  }

  public function pointAt(fraction:Float):Vec3 {
    if (!Math.isFinite(fraction) || fraction < 0 || fraction > 1) throw "Profile fraction must be in [0,1]";
    var distance = fraction * length;
    for (i in 0...segments.length) {
      var size = GeometryTools.length(segments[i]);
      if (distance <= size || i == segments.length - 1) {
        return GeometryTools.pointAt(segments[i], Math.min(size, Math.max(0.0, distance)));
      }
      distance -= size;
    }
    throw "Empty profile";
  }

  public function toContour(chordTolerance:Float, maxPoints:Int = 100000):CamContour
    return sample(chordTolerance, maxPoints).contour;

  /** Knot indices retain the exact segment boundaries for synchronized pairing. */
  public function sample(chordTolerance:Float, maxPoints:Int = 100000):SampledFoamProfile {
    if (!Math.isFinite(chordTolerance) || chordTolerance <= 0 || maxPoints < 1) {
      throw "Profile sampling needs positive tolerance and point budget";
    }
    var points:Array<Vec3> = [];
    var knots:Array<Int> = [];
    for (geometry in segments) {
      var pieces = switch geometry {
        case Arc(_, radius, _, sweep):
          var step = 4 * Math.asin(Math.sqrt(Math.min(1.0, chordTolerance / (2 * radius))));
          Math.max(1, Math.ceil(Math.abs(sweep) / Math.min(Math.PI / 2, step)));
        case _: 1.0;
      };
      if (!Math.isFinite(pieces) || pieces > maxPoints - points.length) throw "Foam profile point budget exhausted";
      knots.push(points.length);
      var count = pieces.toInt();
      var size = GeometryTools.length(geometry);
      for (i in 0...count) points.push(GeometryTools.pointAt(geometry, size * i / count));
    }
    return {contour: new CamContour(points), knots: knots};
  }
}

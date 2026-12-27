package terrainkit;

import terrainkit.Terrain.Vertex;

/** Setback clearance measured against one property boundary edge, in mm. */
struct EdgeClearance {
  public final edgeIndex:Int;
  public final requiredMm:Float;
  public final actualMm:Float;
  public final marginMm:Float;
  public final compliant:Bool;
}

/** Result of checking one or more footprints against a parcel's boundary and setbacks. */
struct ParcelCheck {
  public final insideBoundary:Bool;
  public final insideBuildable:Bool;
  public final minBoundaryClearanceMm:Float;
  public final minSetbackMarginMm:Float;
  public final edgeClearances:Array<EdgeClearance>;

  public function compliant():Bool return insideBoundary && insideBuildable;
}

/** A local property outline. Each setback belongs to the outgoing edge. */
class Parcel {
  public final boundary:GradeFootprint;
  public final buildable:GradeFootprint;
  public final setbacks:Array<Float>;

  function new(boundary:GradeFootprint, buildable:GradeFootprint, setbacks:Array<Float>) {
    this.boundary = boundary;
    this.buildable = buildable;
    this.setbacks = setbacks;
  }

  internal function inBuilding(pose:geokit.SurveyFrame):Parcel {
    function convert(shape:GradeFootprint):GradeFootprint
      return new GradeFootprint([[for (p in shape.rings[0]) new Vertex(pose.x(p.x, p.y), pose.y(p.x, p.y), 0)]]);
    return new Parcel(convert(boundary), convert(buildable), setbacks);
  }

  /** Check one footprint polygon against the property boundary and per-edge setbacks. */
  public function checkFootprint(footprint:GradeFootprint):ParcelCheck return checkFootprints([footprint]);

  /** Check a composite footprint (such as a multi-room building) against the parcel boundary and setbacks. */
  public function checkFootprints(footprints:Array<GradeFootprint>):ParcelCheck {
    if (footprints.length == 0)
      return new ParcelCheck(true, true, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, []);
    var inBounds = true;
    var inBuild = true;
    for (fp in footprints) {
      if (!boundary.containsFootprint(fp)) inBounds = false;
      if (!buildable.containsFootprint(fp)) inBuild = false;
    }
    final ring = boundary.rings[0];
    var signedArea = 0.0;
    for (e in boundary.edges)
      signedArea += (e.a.x - ring[0].x) * (e.b.y - ring[0].y) - (e.a.y - ring[0].y) * (e.b.x - ring[0].x);
    final sign = signedArea > 0 ? 1.0 : -1.0;

    final edgeResults:Array<EdgeClearance> = [];
    var minBoundary = Math.POSITIVE_INFINITY;
    var minMargin = Math.POSITIVE_INFINITY;
    for (i in 0...boundary.edges.length) {
      final edge = boundary.edges[i];
      final req = setbacks[i];
      final dx = edge.b.x - edge.a.x, dy = edge.b.y - edge.a.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      final nx = -dy * sign / len, ny = dx * sign / len;
      var bestDist = Math.POSITIVE_INFINITY;
      for (fp in footprints) {
        for (fpRing in fp.rings) {
          for (p in fpRing) {
            final dist = GradeFootprint.pointToSegmentDistance(p.x, p.y, edge.a, edge.b);
            final proj = (p.x - edge.a.x) * nx + (p.y - edge.a.y) * ny;
            final signedDist = !boundary.containsPoint(p.x, p.y) && proj < -1e-6 ? -dist : dist;
            bestDist = Math.min(bestDist, signedDist);
          }
        }
        // Check if any boundary vertex is closest to a footprint edge.
        for (e in fp.edges) {
          bestDist = Math.min(bestDist, GradeFootprint.pointToSegmentDistance(edge.a.x, edge.a.y, e.a, e.b));
          bestDist = Math.min(bestDist, GradeFootprint.pointToSegmentDistance(edge.b.x, edge.b.y, e.a, e.b));
        }
      }
      final margin = bestDist - req;
      final ok = margin >= -1e-5;
      edgeResults.push(new EdgeClearance(i, req, bestDist, margin, ok));
      minBoundary = Math.min(minBoundary, bestDist);
      minMargin = Math.min(minMargin, margin);
    }
    if (!inBuild && minMargin >= 0) {
      // Concave buildable corner encroachment where every individual edge distance stayed positive.
      var worst = 0.0;
      for (fp in footprints) {
        for (fpRing in fp.rings) {
          for (p in fpRing) {
            if (!buildable.containsPoint(p.x, p.y)) {
              var d = Math.POSITIVE_INFINITY;
              for (be in buildable.edges) d = Math.min(d, GradeFootprint.pointToSegmentDistance(p.x, p.y, be.a, be.b));
              worst = Math.max(worst, d);
            }
          }
        }
      }
      minMargin = -worst;
    }
    return new ParcelCheck(inBounds, inBuild, minBoundary, minMargin, edgeResults);
  }

  public static function create(points:Array<Vertex>, distances:Array<Float>):Result<Parcel, String> {
    final n = points.length;
    if (n < 3 || n > 256
      || n != distances.length) {
      return Err("Use 3 to 256 property corners with one setback per edge");
    }
    if (distances.exists(d -> !d.isFinite() || d < 0)) return Err("Setbacks must be non-negative");
    final shape = new GradeFootprint([points]);
    if (shape.validate().isErr()) return Err("Draw a closed property line without crossings or repeated corners");
    if (!distances.exists(d -> d > 0)) return Ok(new Parcel(shape, shape, distances));

    // Intersect consecutive inward-offset lines. Preserve edge numbering
    // for both winding orders and reject offsets that split the plot.
    var signed = 0.0;
    for (e in shape.edges)
      signed += (e.a.x - points[0].x) * (e.b.y - points[0].y) - (e.a.y - points[0].y) * (e.b.x - points[0].x);
    final sign = signed > 0 ? 1.0 : -1.0;
    final normals:Array<Vertex> = [];
    for (e in shape.edges) {
      final dx = e.b.x - e.a.x, dy = e.b.y - e.a.y;
      final k = sign / Math.sqrt(dx * dx + dy * dy);
      normals.push(new Vertex(-dy * k, dx * k, 0));
    }
    final inset:Array<Vertex> = [];
    for (i in 0...n) {
      final j = (i + n - 1) % n, p = points[i], a = normals[j], b = normals[i];
      final u = distances[j], v = distances[i], det = a.x * b.y - a.y * b.x;
      if (Math.abs(det) < 1e-10) {
        if (u != v) return Err("Use the same setback on adjoining straight segments");
        inset.push(new Vertex(p.x + b.x * v, p.y + b.y * v, 0));
      } else {
        inset.push(new Vertex(p.x + (u * b.y - v * a.y) / det, p.y + (v * a.x - u * b.x) / det, 0));
      }
    }
    final inner = new GradeFootprint([inset]);
    final error = "Reduce setbacks to keep one continuous buildable area";
    if (inner.validate().isErr() || inner.areaM2 > shape.areaM2 + 1e-8) return Err(error);
    for (i in 0...n) {
      final a = shape.edges[i], b = inner.edges[i];
      if ((a.b.x - a.a.x) * (b.b.x - b.a.x) + (a.b.y - a.a.y) * (b.b.y - b.a.y) <= 0) return Err(error);
    }
    return Ok(new Parcel(shape, inner, distances));
  }
}

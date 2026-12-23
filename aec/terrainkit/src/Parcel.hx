package terrainkit;

import terrainkit.Terrain.Vertex;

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

  public static function create(points:Array<Vertex>, distances:Array<Float>):Result<Parcel, String> {
    final n = points.length;
    if (n < 3 || n > 256
      || n != distances.length) return Err("Use 3 to 256 property corners with one setback per edge");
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
      } else inset.push(new Vertex(p.x + (u * b.y - v * a.y) / det, p.y + (v * a.x - u * b.x) / det, 0));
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

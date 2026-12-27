package terrainkit;

import geokit.SurveyFrame;

struct SurveyPoint {
  public final id:String;
  public final label:String;
  public final easting:Float;
  public final northing:Float;
  public final elevation:Float;

  /** What messages call the point: its label, or its ID when it has none. */
  public function name():String return label.trim() == "" ? "#" + id : label.trim();
}

struct Vertex {
  public final x:Float;
  public final y:Float;
  public final z:Float;
}

struct Segment {
  public final a:Vertex;
  public final b:Vertex;
}

struct Triangle {
  public final a:Int;
  public final b:Int;
  public final c:Int;
}

/** Existing ground. All lengths are mm. Only local coordinates reach the renderer. */
class Terrain {
  public final id:String;
  /** Building coordinates to survey grid, and building coordinates to the local site. */
  public final frame:SurveyFrame;
  public final placement:SurveyFrame;
  public final points:Array<SurveyPoint>;
  public final vertices:Array<Vertex>;
  public final faces:Array<Triangle>;
  public private(set) var parcel:Null<Parcel>;
  public final boundary:Array<Int> = [];
  public final exclusions:Array<Array<Int>> = [];
  public final breaklines:Array<Array<Int>> = [];
  public final meshLimits:Array<Segment> = [];
  public private(set) var areaM2 = 0.0;
  public final contours:Array<Segment> = [];
  public final interval:Float;
  public final low:Vertex;
  public final high:Vertex;

  function new(id:String, frame:SurveyFrame, points:Array<SurveyPoint>, vertices:Array<Vertex>,
      faces:Array<Triangle>, interval:Float, low:Vertex, high:Vertex, placement:SurveyFrame) {
    this.placement = placement;
    this.id = id;
    this.frame = frame;
    this.points = points;
    this.vertices = vertices;
    this.faces = faces;
    this.interval = interval;
    this.low = low;
    this.high = high;
  }

  public static function create(id:String, frame:SurveyFrame, points:Array<SurveyPoint>, interval:Float,
      connectivity:String = "", boundary:String = "", breaklines:String = "", ?parcel:Parcel, ?placement:SurveyFrame,
      exclusions:String = ""):Result<Terrain, String> {
    if (points.length < 3 || points.length > 2000) return Err("Supply 3 to 2000 survey points");
    if (!interval.isFinite() || interval < 1) return Err("Contour interval must be at least 1 mm");
    final v:Array<Vertex> = [];
    var x0 = Math.POSITIVE_INFINITY, y0 = x0, z0 = x0, x1 = -x0, y1 = -x0, z1 = -x0;
    final seen:Map<String, String> = [];
    for (p in points) {
      final x = frame.x(p.easting, p.northing), y = frame.y(p.easting, p.northing), z = frame.z(p.elevation);
      if ([x, y, z].exists(t -> !t.isFinite() || Math.abs(t) > 1e9) || Math.abs(p.elevation) > 1e9)
        return Err('Check survey origin and elevation for ${p.label}');
      final key = x + "," + y;
      if (seen.exists(key)) return Err('Duplicate survey position at ${p.label} and ${seen.get(key)}');
      seen.set(key, p.label);
      v.push(new Vertex(x, y, z));
      x0 = Math.min(x0, x);
      y0 = Math.min(y0, y);
      z0 = Math.min(z0, z);
      x1 = Math.max(x1, x);
      y1 = Math.max(y1, y);
      z1 = Math.max(z1, z);
    }
    final faces = connectivity == "" ? triangulate(v, (x0 + x1) / 2, (y0 + y1) / 2, Math.max(x1 - x0, y1 - y0)) : [];
    if (connectivity != "") {
      final ids = connectivity.split(" ");
      if (ids.length % 3 != 0 || ids.length > 12000) return Err("Invalid survey triangles");
      final index = [for (i in 0...points.length) points[i].id => i];
      final edges:Map<Int, Bool> = [];
      for (i in 0...(ids.length / 3).toInt()) {
        final a = index.get(ids[3 * i]), b = index.get(ids[3 * i + 1]), c = index.get(ids[3 * i + 2]);
        if (a == null || b == null || c == null) return Err("Unknown point in survey face");
        final cross = (v[b].x - v[a].x) * (v[c].y - v[a].y) - (v[c].x - v[a].x) * (v[b].y - v[a].y);
        if (cross == 0) return Err("Degenerate survey triangle");
        final f = cross > 0 ? new Triangle(a, b, c) : new Triangle(a, c, b);
        for (key in [f.a * points.length + f.b, f.b * points.length + f.c, f.c * points.length + f.a]) {
          if (edges.exists(key)) return Err("Duplicate or overlapping survey faces");
          edges.set(key, true);
        }
        faces.push(f);
      }
    }
    final used:Map<Int, Bool> = [];
    for (f in faces) {
      for (i in [f.a, f.b, f.c]) used.set(i, true);
    }
    for (i in 0...v.length) {
      if (!used.exists(i)) {
        return Err(connectivity != ""
          ? "Every point must belong to a supplied face. Update the mesh in Code or import a replacement"
          : "Survey points must span a surface. Check for collinear or coincident points");
      }
    }
    var mesh = faces;
    var ring:Array<Int> = [];
    final paths:Array<Array<Int>> = [];
    final holes:Array<Array<Int>> = [];
    if (boundary.trim() != "" || breaklines.trim() != "" || exclusions.trim() != "") {
      final lines = new SurveyLines(points, v, faces, connectivity != "");
      if (boundary.trim() != "") ring = try lines.path(boundary, true);
      for (path in breaklines.split(";")) {
        if (path.trim() != "") paths.push(try lines.path(path, false));
      }
      for (path in exclusions.split(";")) {
        if (path.trim() != "") holes.push(try lines.path(path, true));
      }
      mesh = try lines.restrict(ring, holes);
    }
    // Resolve connectivity before changing axes. Even a co-circular set
    // of samples must keep the same diagonal when the building rotates.
    final pose = placement ?? new SurveyFrame(0, 0, 0, 0);
    var local = frame;
    var plot = parcel;
    if (pose.easting != 0 || pose.northing != 0 || pose.degrees != 0) {
      if (!pose.degrees.isFinite() || Math.abs(pose.degrees) > 360)
        return Err("Use a building rotation between -360 and 360 degrees");
      local = new SurveyFrame(frame.east(pose.easting, pose.northing), frame.north(pose.easting, pose.northing),
        frame.datum, frame.degrees + pose.degrees);
      x0 = Math.POSITIVE_INFINITY;
      y0 = x0;
      x1 = -x0;
      y1 = -x0;
      for (i in 0...v.length) {
        final p = v[i], x = pose.x(p.x, p.y), y = pose.y(p.x, p.y);
        if (!x.isFinite() || !y.isFinite() || Math.abs(x) > 1e9 || Math.abs(y) > 1e9)
          return Err("Building origin is outside the site coordinate range");
        v[i] = new Vertex(x, y, p.z);
        x0 = Math.min(x0, x);
        y0 = Math.min(y0, y);
        x1 = Math.max(x1, x);
        y1 = Math.max(y1, y);
      }
      if (parcel != null) plot = parcel.inBuilding(pose);
    }
    final site = new Terrain(id, local, points, v, mesh, interval, new Vertex(x0, y0, z0), new Vertex(x1, y1, z1),
      pose);
    site.parcel = plot;
    for (i in ring) site.boundary.push(i);
    for (path in paths) site.breaklines.push(path);
    for (hole in holes) site.exclusions.push(hole);
    // A missing face can leave a gap even without an explicit hide ring.
    // Draw the exposed edges of the final mesh, excluding the authored perimeter.
    if (connectivity != "" || exclusions.trim() != "") {
      final count = v.length;
      final edges:Map<Int, Bool> = [];
      function toggle(a:Int, b:Int):Void {
        final key = a.min(b) * count + a.max(b);
        if (edges.exists(key)) edges.remove(key);
        else edges.set(key, true);
      }
      for (f in mesh) {
        toggle(f.a, f.b);
        toggle(f.b, f.c);
        toggle(f.c, f.a);
      }
      for (i in 0...ring.length) {
        final a = ring[i], b = ring[(i + 1) % ring.length];
        edges.remove(a.min(b) * count + a.max(b));
      }
      final keys = [for (key in edges.keys()) key];
      keys.sort((a, b) -> std.Comparison.compare(a, b));
      for (key in keys) site.meshLimits.push(new Segment(v[(key / count).toInt()], v[key % count]));
    }
    for (f in mesh) {
      final p = v[f.a], q = v[f.b], r = v[f.c];
      site.areaM2 += ((q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)) / 2e6;
      final a = points[f.a].elevation, b = points[f.b].elevation, c = points[f.c].elevation;
      final first = Math.ceil(Math.min(a, Math.min(b, c)) / interval);
      final end = Math.ceil(Math.max(a, Math.max(b, c)) / interval);
      if (end - first + site.contours.length > 30000) return Err("Increase the contour interval for this survey");
      for (i in first...end) slice(v, f, 2, frame.z(i * interval), site.contours);
    }
    return Ok(site);
  }

  // Bowyer-Watson. Keep counterclockwise faces and cancel paired cavity edges.
  static function triangulate(v:Array<Vertex>, x:Float, y:Float, span:Float):Array<Triangle> {
    final n = v.length, r = span * 1024;
    final order = [for (i in 0...n) i];
    order.sort((i, j) -> v[i].x == v[j].x ? std.Comparison.compare(v[i].y, v[j].y) : std.Comparison.compare(v[i].x,
      v[j].x));
    v.push(new Vertex(x - r, y - r, 0));
    v.push(new Vertex(x + r, y - r, 0));
    v.push(new Vertex(x, y + r, 0));
    var mesh = [new Triangle(n, n + 1, n + 2)];
    for (i in order) {
      final p = v[i];
      final next:Array<Triangle> = [];
      final boundary:Map<Int, Triangle> = [];
      function edge(a:Int, b:Int):Void {
        final key = a.min(b) * (n + 3) + a.max(b);
        if (!boundary.remove(key)) boundary.set(key, new Triangle(a, b, i));
      }
      for (f in mesh) {
        final a = v[f.a], b = v[f.b], c = v[f.c];
        final ax = a.x - p.x, ay = a.y - p.y, bx = b.x - p.x, by = b.y - p.y, cx = c.x - p.x, cy = c.y - p.y;
        final det = (ax * ax + ay * ay) * (bx * cy - cx * by) - (bx * bx + by * by) * (ax * cy - cx * ay)
          + (cx * cx + cy * cy) * (ax * by - bx * ay);
        if (det > 0) {
          edge(f.a, f.b);
          edge(f.b, f.c);
          edge(f.c, f.a);
        } else {
          next.push(f);
        }
      }
      for (f in boundary) {
        final a = v[f.a], b = v[f.b];
        if ((b.x - a.x) * (p.y - a.y) > (b.y - a.y) * (p.x - a.x)) next.push(f);
      }
      mesh = next;
    }
    v.truncate(n);
    return [for (f in mesh) if (f.a < n && f.b < n && f.c < n) f];
  }

  internal static function slice(vertices:Array<Vertex>, f:Triangle, axis:Int, at:Float, out:Array<Segment>):Void {
    function coord(v:Vertex):Float return axis == 0 ? v.x : axis == 1 ? v.y : v.z;
    final hits:Array<Vertex> = [];
    var a = vertices[f.c];
    for (i in [f.a, f.b, f.c]) {
      final b = vertices[i];
      final u = coord(a), w = coord(b);
      if ((u <= at) != (w <= at)) {
        final t = (at - u) / (w - u);
        hits.push(new Vertex(a.x + t * (b.x - a.x), a.y + t * (b.y - a.y), a.z + t * (b.z - a.z)));
      }
      a = b;
    }
    if (hits.length == 2 && (hits[0].x != hits[1].x || hits[0].y != hits[1].y || hits[0].z != hits[1].z))
      out.push(new Segment(hits[0], hits[1]));
  }

  public function section(alongX:Bool, offset:Float):Array<Segment> {
    final result:Array<Segment> = [];
    for (f in faces) slice(vertices, f, alongX ? 1 : 0, offset, result);
    return result;
  }

  public function toLocal(easting:Float, northing:Float, elevation:Float):Vertex
    return new Vertex(frame.x(easting, northing), frame.y(easting, northing), frame.z(elevation));

  public function elevationAt(x:Float, y:Float):Null<Float> {
    for (f in faces) {
      final a = vertices[f.a], b = vertices[f.b], c = vertices[f.c];
      final det = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
      final u = ((x - a.x) * (c.y - a.y) - (y - a.y) * (c.x - a.x)) / det;
      final w = ((b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)) / det;
      if (u >= -1e-10 && w >= -1e-10 && u + w <= 1.0000000001)
        return frame.datum + a.z + u * (b.z - a.z) + w * (c.z - a.z);
    }
    return null;
  }
}

package materia.toolpath.geometry;

import materia.spatial.Vec3;
/** Translates paths and offsets planar closed contours without CAM dependencies. */
class GeometryOffset {
  /**
    Offset in the geometry's own coordinates. Ruled geometry stays local
    to its wire frame; use ToolpathFrame.wirePoints for machine projection.
   **/
  public static function translate(geometry:PathGeometry, offset:Array<Float>):PathGeometry {
    if (geometry == null
      || offset == null || offset.length != 3) {
      throw "geometry translation needs a path and three offsets";
    }
    for (value in offset) {
      if (!Math.isFinite(value)) throw "geometry translation needs finite offsets";
    }
    return switch geometry {
      case Line(start, end):
        Line(point(start, offset), point(end, offset));
      case Arc(center, radius, startAngle, sweep):
        Arc(point(center, offset), radius, startAngle, sweep);
      case Circular(center, radius, startAngle, sweep, plane, rise):
        Circular(point(center, offset), radius, startAngle, sweep, plane, rise);
      case Ruled(a, b):
        Ruled(translate(a, offset), translate(b, offset));
    };
  }

  static function point(value:Vec3, offset:Array<Float>):Vec3 return Vec3(value.x + offset[0],
    value.y + offset[1],
    value.z + offset[2]);
  /** Round corners that open toward the cutter and trim the other joins. */
  public static function profile(vertices:Array<Vec3>, radius:Float, depth:Float, outside:Bool):Array<PathGeometry> {
    if (vertices == null || vertices.length < 3 || !Math.isFinite(radius) || radius <= 0.0
      || !Math.isFinite(depth)) {
      throw "profile offset needs a contour, positive radius and finite depth";
    }
    final count = vertices.length;
    var signedArea = 0.0;
    for (i in 0...count) {
      final a = vertices[i];
      final b = vertices[(i + 1) % count];
      if (a == null || b == null || !Math.isFinite(a.x) || !Math.isFinite(a.y) || !Math.isFinite(a.z)
        || !Math.isFinite(b.x) || !Math.isFinite(b.y) || !Math.isFinite(b.z) || Math.abs(a.z - b.z) > 1e-8
        || a.distanceTo(b) < 1e-10) {
        throw "profile offset needs finite planar distinct vertices";
      }
      signedArea += a.x * b.y - b.x * a.y;
    }
    signedArea *= 0.5;
    if (Math.abs(signedArea) < 1e-14) throw "profile offset needs a nonzero contour area";
    final orientation = signedArea > 0.0 ? 1.0 : -1.0;
    final shiftedStarts:Array<Vec3> = [];
    final shiftedEnds:Array<Vec3> = [];
    final convex:Array<Bool> = [];
    for (i in 0...count) {
      final a = vertices[i];
      final b = vertices[(i + 1) % count];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final length = Math.sqrt(dx * dx + dy * dy);
      final direction = outside ? 1.0 : -1.0;
      final nx = direction * orientation * dy * radius / length;
      final ny = -direction * orientation * dx * radius / length;
      shiftedStarts.push(Vec3(a.x + nx, a.y + ny, depth));
      shiftedEnds.push(Vec3(b.x + nx, b.y + ny, depth));
    }
    for (i in 0...count) {
      final previous = (i + count - 1) % count;
      final a = vertices[previous];
      final b = vertices[i];
      final c = vertices[(i + 1) % count];
      final abx = b.x - a.x;
      final aby = b.y - a.y;
      final bcx = c.x - b.x;
      final bcy = c.y - b.y;
      final turn = orientation
        * (abx * bcy - aby * bcx) / (Math.sqrt(abx * abx + aby * aby) * Math.sqrt(bcx * bcx + bcy * bcy));
      final rounded = outside ? turn > 1e-9 : turn < -1e-9;
      convex.push(rounded);
      if (rounded) continue;
      if (Math.abs(turn) <= 1e-9) {
        final meeting = shiftedEnds[previous];
        shiftedStarts[i] = meeting;
        continue;
      }
      final p = shiftedStarts[previous];
      final q = shiftedStarts[i];
      final rx = shiftedEnds[previous].x - p.x;
      final ry = shiftedEnds[previous].y - p.y;
      final sx = shiftedEnds[i].x - q.x;
      final sy = shiftedEnds[i].y - q.y;
      final denominator = rx * sy - ry * sx;
      if (Math.abs(denominator) < 1e-14) throw "CAM profile offset has a degenerate corner";
      final t = ((q.x - p.x) * sy - (q.y - p.y) * sx) / denominator;
      final u = ((q.x - p.x) * ry - (q.y - p.y) * rx) / denominator;
      if (t < -1e-9
        || t > 1.0 + 1e-9 || u < -1e-9 || u > 1.0 + 1e-9) {
        throw "CAM profile offset exceeds a narrow feature";
      }
      final meeting = Vec3(p.x + t * rx, p.y + t * ry, depth);
      shiftedEnds[previous] = meeting;
      shiftedStarts[i] = meeting;
    }
    final result:Array<PathGeometry> = [];
    for (i in 0...count) {
      final a = vertices[i];
      final b = vertices[(i + 1) % count];
      final start = shiftedStarts[i];
      final end = shiftedEnds[i];
      final forward = (end.x - start.x) * (b.x - a.x) + (end.y - start.y) * (b.y - a.y);
      if (forward <= 1e-12) throw "CAM profile offset collapses a narrow feature";
      result.push(PathGeometry.Line(start, end));
      final nextIndex = (i + 1) % count;
      if (!convex[nextIndex]) continue;
      final vertex = vertices[(i + 1) % count];
      final next = shiftedStarts[nextIndex];
      final startAngle = Math.atan2(end.y - vertex.y, end.x - vertex.x);
      final endAngle = Math.atan2(next.y - vertex.y, next.x - vertex.x);
      var sweep = endAngle - startAngle;
      final arcDirection = outside ? orientation : -orientation;
      if (arcDirection > 0.0) {
        while (sweep <= 0.0) sweep += 2.0 * Math.PI;
      }
      else {
        while (sweep >= 0.0) sweep -= 2.0 * Math.PI;
      }
      result.push(PathGeometry.Arc(Vec3(vertex.x, vertex.y, depth), radius, startAngle, sweep));
    }
    validateProfile(vertices, result, radius, !outside);
    return result;
  }

  public static function validateProfile(vertices:Array<Vec3>,
      path:Array<PathGeometry>,
      radius:Float,
      expectedInside:Bool):Void {
    final points = vertices;
    final count = points.length;
    for (geometry in path) {
      final length = GeometryTools.length(geometry);
      switch geometry {
        case Line(start, end):
          for (i in 0...count) {
            if (segmentDistance(start, end,
              points[i], points[(i + 1) % count]) < radius - 1e-8) {
              throw "CAM profile offset gouges a nonadjacent edge";
            }
          }
        case Arc(_, _, _, sweep):
          final samples = Math.max(32, Math.ceil(Math.abs(sweep) * 128.0)).toInt();
          for (sample in 0...(samples + 1)) {
            // Preserve the exact endpoint; multiply/divide can round past it.
            final point = GeometryTools.pointAt(geometry, sample == samples ? length : length * sample / samples);
            for (i in 0...count) {
              if (pointSegmentDistance(point,
                points[i], points[(i + 1) % count]) < radius - 1e-8) {
                throw "CAM profile offset gouges a nonadjacent edge";
              }
            }
          }
        case _:
          throw "CAM profile offset needs planar lines and arcs";
      }
      final midpoint = GeometryTools.pointAt(geometry, length * 0.5);
      if (insidePolygon(midpoint, points) != expectedInside) throw "CAM profile offset crosses its source contour";
    }
  }

  static function insidePolygon(point:Vec3, polygon:Array<Vec3>):Bool {
    var inside = false;
    for (i in 0...polygon.length) {
      final a = polygon[i];
      final b = polygon[(i + 1) % polygon.length];
      if ((a.y > point.y) != (b.y > point.y)
        && point.x < a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)) {
        inside = !inside;
      }
    }
    return inside;
  }

  static function segmentDistance(a:Vec3, b:Vec3, c:Vec3, d:Vec3):Float {
    final ax = b.x - a.x;
    final ay = b.y - a.y;
    final cx = d.x - c.x;
    final cy = d.y - c.y;
    final denominator = ax * cy - ay * cx;
    if (Math.abs(denominator) > 1e-14) {
      final t = ((c.x - a.x) * cy - (c.y - a.y) * cx) / denominator;
      final u = ((c.x - a.x) * ay - (c.y - a.y) * ax) / denominator;
      if (t >= 0.0 && t <= 1.0 && u >= 0.0 && u <= 1.0) return 0.0;
    }
    return Math.min(Math.min(pointSegmentDistance(a, c, d), pointSegmentDistance(b, c, d)),
      Math.min(pointSegmentDistance(c, a, b), pointSegmentDistance(d, a, b)));
  }

  static function pointSegmentDistance(point:Vec3, a:Vec3, b:Vec3):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final t = Math.max(0.0, Math.min(1.0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy)));
    final x = point.x - a.x - t * dx;
    final y = point.y - a.y - t * dy;
    return Math.sqrt(x * x + y * y);
  }

}

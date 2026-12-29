package materia.toolpath.geometry;

import materia.spatial.Vec3;
/** Preview queries that do not require MotionKit. */
class GeometryTools {
  public static function length(geometry:PathGeometry):Float return switch geometry {
    case Line(start, end):
      start.distanceTo(end);
    case Arc(_, radius, _, sweep):
      Math.abs(sweep) * radius;
    case Circular(_, radius, _, sweep, _, rise):
      Math.sqrt(radius * radius * sweep * sweep + rise * rise);
    case Ruled(_, _):
      materia.toolpath.path.RuledGeometry.length(geometry);
  };

  public static function pointAt(geometry:PathGeometry, distance:Float):Vec3 {
    final total = length(geometry);
    if (!Math.isFinite(distance)
      || distance < 0.0 || distance > total) {
      throw "CNC geometry distance is outside its length";
    }
    final alpha = total == 0.0 ? 0.0 : distance / total;
    return switch geometry {
      case Ruled(_, _):
        throw "Wire geometry has two station points; use RuledGeometry.pointsAt";
      case Line(start, end):
        Vec3(start.x + (end.x - start.x) * alpha,
          start.y + (end.y - start.y) * alpha,
          start.z + (end.z - start.z) * alpha);
      case Arc(center, radius, startAngle, sweep):
        final angle = startAngle + sweep * alpha;
        Vec3(center.x + radius * Math.cos(angle), center.y + radius * Math.sin(angle), center.z);
      case Circular(center, radius, startAngle, sweep, plane, rise):
        final angle = startAngle + sweep * alpha;
        final u = radius * Math.cos(angle);
        final v = radius * Math.sin(angle);
        switch plane {
          case XY:
            Vec3(center.x + u, center.y + v, center.z + rise * alpha);
          case XZ:
            Vec3(center.x + u, center.y + rise * alpha, center.z + v);
          case YZ:
            Vec3(center.x + rise * alpha, center.y + u, center.z + v);
        }
    };
  }

  /** Distances along the path that include where each coordinate is lowest and highest: its ends, and an arc's quadrants. */
  public static function extremeDistances(geometry:PathGeometry):Array<Float> {
    final total = length(geometry);
    final distances = [0.0, total];
    switch geometry {
      case Arc(_, _, start, turn), Circular(_, _, start, turn, _, _):
        final first = Math.ceil(Math.min(start, start + turn) / (Math.PI * 0.5));
        final last = Math.floor(Math.max(start, start + turn) / (Math.PI * 0.5));
        for (quadrant in first...(last + 1)) {
          final fraction = ((quadrant * Math.PI * 0.5) - start) / turn;
          if (fraction > 0.0 && fraction < 1.0) distances.push(total * fraction);
        }
      case _:
    }
    return distances;
  }

  /** Unit tangent in the direction of travel at a distance along a path. */
  public static function tangentAt(geometry:PathGeometry, distance:Float):Vec3 {
    final total = length(geometry);
    if (!(total > 0.0) || !Math.isFinite(distance)
      || distance < 0.0 || distance > total) {
      throw "CNC geometry tangent needs a nonzero path and in-range distance";
    }
    final alpha = distance / total;
    return switch geometry {
      case Ruled(_, _):
        throw "Wire geometry has two station rates; use RuledGeometry.ratesAt";
      case Line(start, end):
        Vec3((end.x - start.x) / total, (end.y - start.y) / total, (end.z - start.z) / total);
      case Arc(_, _, startAngle, sweep):
        final angle = startAngle + sweep * alpha;
        final direction = sweep < 0.0 ? -1.0 : 1.0;
        Vec3(-Math.sin(angle) * direction, Math.cos(angle) * direction, 0.0);
      case Circular(_, radius, startAngle, sweep, plane, rise):
        final angle = startAngle + sweep * alpha;
        final du = -radius * Math.sin(angle) * sweep / total;
        final dv = radius * Math.cos(angle) * sweep / total;
        final axial = rise / total;
        switch plane {
          case XY:
            Vec3(du, dv, axial);
          case XZ:
            Vec3(du, axial, dv);
          case YZ:
            Vec3(axial, du, dv);
        }
    };
  }
}

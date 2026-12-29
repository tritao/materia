package materia.motion.path;

import materia.motion.program.MotionPath;

/** Immutable ordered geometric path made from reusable primitives. */
class GeometricPath implements MotionPath {
  /** A moving junction needs continuous tangent and curvature vector. */
  public static function joinsC2(before:PathPrimitive, after:PathPrimitive):Bool {
    final arriving = PoseDerivatives.ofGeometry(before, before.length());
    final leaving = PoseDerivatives.ofGeometry(after, 0.0);
    final eps = 64 * 2.220446049250313e-16;
    if (before.kind() != PathPrimitiveKind.Circular && after.kind() != PathPrimitiveKind.Circular) {
      final ka = before.curvatureAt(before.length());
      final kb = after.curvatureAt(0.0);
      if (Math.abs(ka - kb) > eps * Math.max(1.0, Math.max(Math.abs(ka), Math.abs(kb)))) return false;
    }
    // A trimmed line reconstructs its unit tangent by subtracting its
    // translated endpoints. Bound that conditioning, rather than mistaking
    // coordinate roundoff on a short remainder for an authored corner.
    var coordinateScale = 0.0;
    for (point in [
      before.pointAt(0.0),
      before.pointAt(before.length()),
      after.pointAt(0.0),
      after.pointAt(after.length())
    ]) {
      coordinateScale = Math.max(coordinateScale,
        Math.max(Math.abs(point.x), Math.max(Math.abs(point.y), Math.abs(point.z))));
    }
    final tangentUncertainty = eps * Math.max(1.0,
      coordinateScale / Math.max(1e-30, Math.min(before.length(), after.length())));
    for (axis in 0...3) {
      if (Math.abs(arriving.linear[axis] - leaving.linear[axis]) > tangentUncertainty) return false;
      final secondScale = Math.max(1.0,
        Math.max(Math.abs(arriving.linearSecond[axis]), Math.abs(leaving.linearSecond[axis])));
      if (Math.abs(arriving.linearSecond[axis] - leaving.linearSecond[axis])
        > (eps + tangentUncertainty) * secondScale) {
        return false;
      }
    }
    return true;
  }
  public final primitives:Array<PathPrimitive>;
  public final totalLength:Float;
  final cumulativeLengths:Array<Float>;
  /** Primitives by the grid cells their pieces touch, built on the first distance query. */
  var grid:Null<Map<Int, Array<Int>>> = null;
  static inline final CELL:Float = 0.001;

  public function new(primitives:Array<PathPrimitive>) {
    if (primitives == null || primitives.length == 0) throw "Geometric path needs at least one primitive";
    this.primitives = primitives.copy();
    cumulativeLengths = [];
    var total = 0.0;
    for (primitive in this.primitives) {
      if (primitive == null) throw "Geometric path cannot contain null primitives";
      final length = primitive.length();
      if (!Math.isFinite(length)
        || length < 0.0) {
        throw "Geometric path primitive length must be finite and non-negative";
      }
      total += length;
      cumulativeLengths.push(total);
    }
    totalLength = total;
  }

  public static function lines(points:Array<PathPoint>):GeometricPath {
    if (points == null || points.length < 2) throw "A line path needs at least two points";
    final segments:Array<PathPrimitive> = [];
    for (i in 0...(points.length - 1)) segments.push(LineSegment(points[i], points[i + 1]));
    return GeometricPath(segments);
  }

  public function length():Float return totalLength;

  public function pointAt(distance:Float):PathPoint {
    if (!Math.isFinite(distance)
      || distance < 0.0 || distance > totalLength) {
      throw "Geometric-path distance is outside its length";
    }
    var previous = 0.0;
    for (i in 0...primitives.length) {
      final end = cumulativeLengths[i];
      if (distance <= end || i == primitives.length - 1) return primitives[i].pointAt(distance - previous);
      previous = end;
    }
    return primitives[primitives.length - 1].pointAt(primitives[primitives.length - 1].length());
  }

  /**
    How far `point` is from the nearest point of the path. A grid of the cells along the primitives bounds the
    search to the cells near the point, so a query costs about the same however long the path is.
   **/
  public function distanceTo(point:PathPoint):Float {
    var cells = grid;
    if (cells == null) cells = buildGrid();
    final ix = Math.floor(point.x / CELL);
    final iy = Math.floor(point.y / CELL);
    final iz = Math.floor(point.z / CELL);
    // How far the point is from the faces of its own cell: after `ring` rings the visited block reaches that
    // much plus `ring` cells beyond the point in every direction.
    final fx = point.x / CELL - ix;
    final fy = point.y / CELL - iy;
    final fz = point.z / CELL - iz;
    final inner = Math.min(Math.min(Math.min(fx, 1.0 - fx), Math.min(fy, 1.0 - fy)), Math.min(fz, 1.0 - fz)) * CELL;
    var best = Math.POSITIVE_INFINITY;
    // A primitive reaching several cells is measured in each: the nearest distance is unchanged by it, and keeping a
    // list of the primitives measured made a query quadratic in the primitives around the point (a gear's teeth).
    // The path itself stays unchanged by a query, so threads may share it.
    for (ring in 0...9) {
      for (dx in -ring...(ring + 1)) {
        for (dy in -ring...(ring + 1)) {
          for (dz in -ring...(ring + 1)) {
            if (Math.max(Math.abs(dx), Math.max(Math.abs(dy), Math.abs(dz))) != ring) continue;
            final found = cells.get(cellKey(ix + dx, iy + dy, iz + dz));
            if (found == null) continue;
            for (index in found) best = Math.min(best, distanceToPrimitive(primitives[index], point));
          }
        }
      }
      // Everything the visited block reaches has been seen; nothing unvisited is nearer than that.
      if (best <= ring * CELL + inner) return best;
    }
    // Far from the path (or in a cell the grid hashed away): look at every primitive.
    best = Math.POSITIVE_INFINITY;
    for (primitive in primitives) best = Math.min(best, distanceToPrimitive(primitive, point));
    return best;
  }

  static function cellKey(x:Int, y:Int, z:Int):Int return x * 73856093 + y * 19349663 + z * 83492791;

  function buildGrid():Map<Int, Array<Int>> {
    final cells = Map<Int, Array<Int>>();
    for (index in 0...primitives.length) {
      final primitive = primitives[index];
      final length = primitive.length();
      // Cut the primitive into pieces of at most half a cell and file each piece by its own box, so a primitive
      // touches only the cells along it: the work and the entries grow with its length, not with the volume of its
      // bounding box (a long three-axis rapid would otherwise fill every cell of the box it spans).
      final pieces = Math.max(1, Math.ceil(length / (CELL * 0.5))).toInt();
      final step = length / pieces;
      // A piece of a line is its chord; a piece of an arc bulges past its chord's box by less than the step.
      final pad = (primitive is LineSegment) ? 1e-9 : Math.max(step, 1e-9);
      var previous = primitive.pointAt(0.0);
      for (piece in 1...(pieces + 1)) {
        final at = primitive.pointAt(piece == pieces ? length : length * piece / pieces);
        final x0 = Math.floor((Math.min(previous.x, at.x) - pad) / CELL);
        final x1 = Math.floor((Math.max(previous.x,
          at.x) + pad) / CELL);
        final y0 = Math.floor((Math.min(previous.y, at.y) - pad) / CELL);
        final y1 = Math.floor((Math.max(previous.y,
          at.y) + pad) / CELL);
        final z0 = Math.floor((Math.min(previous.z, at.z) - pad) / CELL);
        final z1 = Math.floor((Math.max(previous.z,
          at.z) + pad) / CELL);
        for (x in x0...(x1 + 1)) {
          for (y in y0...(y1 + 1)) {
            for (z in z0...(z1 + 1)) {
              final key = cellKey(x, y, z);
              var list = cells.get(key);
              if (list == null) {
                list = [];
                cells.set(key, list);
              }
              // Consecutive pieces share cells; a primitive is filed once per cell.
              if (list.length == 0 || list[list.length - 1] != index) list.push(index);
            }
          }
        }
        previous = at;
      }
    }
    grid = cells;
    return cells;
  }

  static function distanceToPrimitive(primitive:PathPrimitive, point:PathPoint):Float {
    switch primitive {
      case line is LineSegment:
        return segmentDistance(point, line.start, line.end);
      case arc is ArcSegment:
        final angle = Math.atan2(point.y - arc.center.y, point.x - arc.center.x);
        var delta = angle - arc.startAngle;
        if (arc.sweepAngle >= 0.0) {
          while (delta < 0.0) delta += 2.0 * Math.PI;
        } else {
          while (delta > 0.0) delta -= 2.0 * Math.PI;
        }
        // Beyond the swept angle the nearest point is whichever end is nearer.
        final inside = arc.sweepAngle >= 0.0 ? delta <= arc.sweepAngle : delta >= arc.sweepAngle;
        if (!inside) return Math.min(point.distanceTo(arc.start), point.distanceTo(arc.end));
        final at = arc.pointAt(arc.length() * (arc.sweepAngle == 0.0 ? 0.0 : delta / arc.sweepAngle));
        return Math.sqrt((point.x
          - at.x) * (point.x - at.x) + (point.y - at.y) * (point.y - at.y) + (point.z - at.z) * (point.z - at.z));
      case circular is CircularSegment:
        return circular.distanceTo(point);
      case _:
    }
    throw "Unsupported authored path primitive";
  }

  static function segmentDistance(point:PathPoint, start:PathPoint, end:PathPoint):Float {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final dz = end.z - start.z;
    final lengthSquared = dx * dx + dy * dy + dz * dz;
    final fraction = lengthSquared <= 0.0 ? 0.0 : Math.max(0.0,
      Math.min(1.0, ((point.x - start.x) * dx + (point.y - start.y) * dy + (point.z - start.z) * dz) / lengthSquared));
    final x = point.x - start.x - fraction * dx;
    final y = point.y - start.y - fraction * dy;
    final z = point.z - start.z - fraction * dz;
    return Math.sqrt(x * x + y * y + z * z);
  }
}

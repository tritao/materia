package materia.cad.sketch;

import CadKit;
import std.collections.ReadonlyArray;

/**
  The solved curves of one sketch, held natively. Upload once after a
  solve and ask many times: intersections, the nearest entity to a point, display polylines. The
  geometry never changes; a changed sketch is uploaded again. Construction entities are included and
  answer like any other.
 */
class SketchGeometry implements std.Disposable {
  private static final CONSTRUCTION = 1;
  private static final CLOCKWISE = 2;
  private static final BYTES_PER_HIT = 48;
  private static final BYTES_PER_CURVE = 64;
  private static final BYTES_PER_RANGE = 8;
  private static final BYTES_PER_POINT = 16;
  private static final BYTES_PER_REGION = 40;
  private static final BYTES_PER_PIECE = 88;

  /** The entity of each curve, in sketch order. */
  public final entityIds:Array<String>;
  private var hits:Null<Array<SketchIntersection>>;
  private var regionList:Null<Array<SketchRegion>>;

  private function new(private var native:CadKit.OwnedSketchHandle, entityIds:Array<String>) {
    this.entityIds = entityIds;
    hits = null;
    regionList = null;
  }

  /**
    `tolerance` is the length below which points count as coincident; zero (the default) means 1e-9
    times the sketch's extent.
   */
  public static function build(sketch:ConstrainedSketch, solved:SolvedSketch, tolerance:Float = 0):SketchGeometry
    return fromSpecs(specsOf(sketch, solved), tolerance);

  /** The entities of a solved sketch as curves, in sketch order, for `fromSpecs` (a tool can change some first). */
  public static function specsOf(sketch:ConstrainedSketch, solved:SolvedSketch):Array<SketchCurveSpec> {
    final result:Array<SketchCurveSpec> = [];
    for (entity in sketch.viewEntities()) {
      if (entity.kind == "line") {
        final a = solved.viewPoint(entity.first);
        final b = solved.viewPoint(entity.second ?? throw "line missing end point");
        result.push(SketchCurveSpec.line(entity.id, a[0], a[1], b[0], b[1], entity.construction));
      } else if (entity.kind == "circle") {
        final c = solved.viewPoint(entity.first);
        result.push(SketchCurveSpec.circle(entity.id, c[0], c[1], solved.radius(entity.id), entity.construction));
      } else if (entity.kind == "conic") {
        final s = solved.viewPoint(entity.first);
        final pp = solved.viewPoint(entity.second ?? throw "conic missing apex point");
        final e = solved.viewPoint(entity.third ?? throw "conic missing end point");
        result.push(SketchCurveSpec.conic(entity.id, {
          sx: s[0],
          sy: s[1],
          px: pp[0],
          py: pp[1],
          ex: e[0],
          ey: e[1]
        }, SketchConic.weight(solved.radius(entity.id)), entity.construction));
      } else if (entity.kind == "spline") {
        final poles:Array<Float> = [];
        for (id in entity.controls) {
          final at = solved.viewPoint(id);
          poles.push(at[0]);
          poles.push(at[1]);
        }
        result.push(SketchCurveSpec.spline(entity.id, poles, entity.degree, entity.construction));
      } else if (entity.kind == "ellipse" || entity.kind == "ellipseArc") {
        final c = solved.viewPoint(entity.first);
        final m = solved.viewPoint(entity.second ?? throw "ellipse missing major point");
        final along = Math.sqrt((m[0] - c[0]) * (m[0] - c[0]) + (m[1] - c[1]) * (m[1] - c[1]));
        final across = solved.radius(entity.id);
        final rotation = Math.atan2(m[1] - c[1], m[0] - c[0]);
        if (entity.kind == "ellipse") {
          result.push(SketchCurveSpec.ellipse(entity.id, c[0], c[1], along, across, rotation, entity.construction));
        } else {
          final s = solved.viewPoint(entity.third ?? throw "ellipse arc missing start point");
          final e = solved.viewPoint(entity.fourth ?? throw "ellipse arc missing end point");
          result.push(SketchCurveSpec.ellipseArc(entity.id, {
            cx: c[0],
            cy: c[1],
            along: along,
            across: across,
            rotation: rotation,
            from: eccentricAngle(c, along, across, rotation, s),
            to: eccentricAngle(c, along, across, rotation, e),
            clockwise: entity.clockwise,
            construction: entity.construction
          }));
        }
      } else {
        final center = solved.viewPoint(entity.first);
        final start = solved.viewPoint(entity.second ?? throw "arc missing start point");
        final end = solved.viewPoint(entity.third ?? throw "arc missing end point");
        result.push(SketchCurveSpec.arc(entity.id, center[0], center[1], solved.radius(entity.id),
          Math.atan2(start[1] - center[1], start[0] - center[0]),
          Math.atan2(end[1] - center[1], end[0] - center[0]), {
            clockwise: entity.clockwise,
            construction: entity.construction
          }));
      }
    }
    return result;
  }

  /** The eccentric angle of `p` on the ellipse about `c` with semi-axes `along` (direction `rotation`) and `across`. */
  public static function eccentricAngle(c:Array<Float>, along:Float, across:Float, rotation:Float,
      p:Array<Float>):Float {
    final cs = Math.cos(rotation);
    final sn = Math.sin(rotation);
    final qx = p[0] - c[0];
    final qy = p[1] - c[1];
    return Math.atan2((-qx * sn + qy * cs) / across, (qx * cs + qy * sn) / along);
  }

  /** Native geometry for curves given by coordinates; answers name curves by their `id`s. */
  public static function fromSpecs(specs:Array<SketchCurveSpec>, tolerance:Float = 0):SketchGeometry {
    final curves:Array<CadKit.SketchCurve> = [];
    final ids:Array<String> = [];
    final poles:Array<CadKit.Vec2> = [];
    for (spec in specs) {
      final curve = CadKit.SketchCurve();
      curve.set_kind(spec.kind);
      curve.set_flags((spec.construction ? CONSTRUCTION : 0) | (spec.clockwise ? CLOCKWISE : 0));
      curve.set_a(spec.a);
      curve.set_b(spec.b);
      curve.set_c(spec.c);
      curve.set_d(spec.d);
      curve.set_e(spec.e);
      curve.set_f(spec.f);
      curve.set_g(spec.g);
      if (spec.kind == 6) {
        // A spline's control points go in the shared list; the curve says where its own start and how many there are.
        curve.set_a(poles.length);
        curve.set_b((spec.poles.length / 2).toInt());
        curve.set_c(spec.degree);
        for (index in 0...(spec.poles.length / 2).toInt()) {
          final pole = CadKit.Vec2();
          pole.set_x(spec.poles[2 * index]);
          pole.set_y(spec.poles[2 * index + 1]);
          poles.push(pole);
        }
      }
      curves.push(curve);
      ids.push(spec.id);
    }
    return SketchGeometry(poles.length == 0 ? CadKit.sketchCreateChecked(curves,
      tolerance) : CadKit.sketchCreateWithSplinesChecked(curves, poles, tolerance), ids);
  }

  /** Every meeting of two entities, ordered by the entities' positions in the sketch. */
  public function intersections():ReadonlyArray<SketchIntersection> {
    if (hits != null)
      return hits;
    final bytes = CadKit.sketchCopyIntersectionsBytesChecked(native.borrow());
    final result:Array<SketchIntersection> = [];
    for (index in 0...(bytes.length / BYTES_PER_HIT).toInt()) {
      final at = index * BYTES_PER_HIT;
      result.push(SketchIntersection(entityIds[bytes.getInt32(at)], entityIds[bytes.getInt32(at + 4)],
        bytes.getDouble(at + 8),
        bytes.getDouble(at + 16), bytes.getDouble(at + 24), bytes.getDouble(at + 32), bytes.getInt32(at + 40) != 0));
    }
    hits = result;
    return result;
  }

  /**
    The bounded regions the non-construction entities enclose, each with its boundary in pieces and a name (see
    `SketchRegionNames`). Found once and kept. Curves that cross or overlap split each other, so overlapping shapes give
    several regions; curves that enclose nothing give none.
   */
  public function regions():ReadonlyArray<SketchRegion> {
    if (regionList != null)
      return regionList;
    final regionBytes = CadKit.sketchCopyRegionsBytesChecked(native.borrow());
    final pieceBytes = CadKit.sketchCopyRegionPiecesBytesChecked(native.borrow());
    final result:Array<SketchRegion> = [];
    for (index in 0...(regionBytes.length / BYTES_PER_REGION).toInt()) {
      final at = index * BYTES_PER_REGION;
      final first = regionBytes.getInt32(at);
      final count = regionBytes.getInt32(at + 4);
      final pieces:Array<SketchRegionPiece> = [];
      for (k in first...first + count) {
        final p = k * BYTES_PER_PIECE;
        pieces.push(SketchRegionPiece({
          entityId: entityIds[pieceBytes.getInt32(p)],
          kind: pieceBytes.getInt32(p + 4),
          loop: pieceBytes.getInt32(p + 8),
          startX: pieceBytes.getDouble(p + 16),
          startY: pieceBytes.getDouble(p + 24),
          midX: pieceBytes.getDouble(p + 32),
          midY: pieceBytes.getDouble(p + 40),
          endX: pieceBytes.getDouble(p + 48),
          endY: pieceBytes.getDouble(p + 56),
          t: pieceBytes.getDouble(p + 64),
          startT: pieceBytes.getDouble(p + 72),
          endT: pieceBytes.getDouble(p + 80)
        }));
      }
      result.push(SketchRegion("", regionBytes.getDouble(at + 16), regionBytes.getDouble(at + 24),
        regionBytes.getDouble(at + 32),
        regionBytes.getInt32(at + 8), pieces));
    }
    SketchRegionNames.assign(result);
    regionList = result;
    return result;
  }

  /**
    The chain of entities `ids` offset by `distance` towards the side of (sideX, sideY): lines, circles and arcs (ids `offset0`, …) joined with
    arcs at outer corners and trimmed where they cross, as the native wire offset makes them. Throws when the distance cannot be offset.
   */
  public function offset(ids:Array<String>, distance:Float, sideX:Float, sideY:Float):Array<SketchCurveSpec> {
    final indices:Array<Int> = [];
    for (id in ids) {
      final index = entityIds.indexOf(id);
      if (index < 0)
        throw "no such sketch entity: " + id;
      indices.push(index);
    }
    final count = CadKit.sketchOffsetChecked(native.borrow(), indices, distance, sideX, sideY);
    final bytes = CadKit.sketchCopyOffsetBytesChecked(native.borrow());
    final result:Array<SketchCurveSpec> = [];
    for (index in 0...count) {
      final at = index * BYTES_PER_CURVE;
      final kind = bytes.getInt32(at);
      final flags = bytes.getInt32(at + 4);
      final a = bytes.getDouble(at + 8);
      final b = bytes.getDouble(at + 16);
      final c = bytes.getDouble(at + 24);
      final d = bytes.getDouble(at + 32);
      final e = bytes.getDouble(at + 40);
      final id = "offset" + index;
      if (kind == 1)
        result.push(SketchCurveSpec.line(id, a, b, c, d));
      else if (kind == 2)
        result.push(SketchCurveSpec.circle(id, a, b, c));
      else if (kind == 3)
        result.push(SketchCurveSpec.arc(id, a, b, c, d, e, {clockwise: (flags & CLOCKWISE) != 0}));
    }
    return result;
  }

  /** The entity nearest (x, y) within `maxDistance`, or null when none is that close. */
  public function nearest(x:Float, y:Float, maxDistance:Float):Null<NearestSketchEntity> {
    final found = CadKit.sketchNearestCurveChecked(native.borrow(), x, y, maxDistance);
    if (found.get_found() == 0)
      return null;
    return NearestSketchEntity(entityIds[found.get_curve()], found.get_x(), found.get_y(), found.get_t(),
      found.get_distance());
  }

  /**
    Display polylines within `deflection` of the true curves, one per entity in sketch order, as flat
    x, y, x, y… arrays. A circle's polyline is closed.
   */
  public function polylines(deflection:Float):Array<Array<Float>> {
    final ranges = CadKit.sketchCopyPolylineRangesBytesChecked(native.borrow(), deflection);
    final points = CadKit.sketchCopyPolylinePointsBytesChecked(native.borrow(), deflection);
    final result:Array<Array<Float>> = [];
    for (index in 0...(ranges.length / BYTES_PER_RANGE).toInt()) {
      final first = ranges.getInt32(index * BYTES_PER_RANGE);
      final count = ranges.getInt32(index * BYTES_PER_RANGE + 4);
      final line:Array<Float> = [];
      for (point in first...first + count) {
        line.push(points.getDouble(point * BYTES_PER_POINT));
        line.push(points.getDouble(point * BYTES_PER_POINT + 8));
      }
      result.push(line);
    }
    return result;
  }

  public function close():Void {
    native.close();
  }

  public function dispose():Void {
    close();
  }
}

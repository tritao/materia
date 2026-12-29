package materia.cam;

import materia.cad.modeling.Curve;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.spatial.LengthUnit;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;

/** Exact compensation belongs to CamKit. Native geometry uses mm for its tolerance.
 * Offset edges stay exact lines/arcs in metres; chord samples only check area.
 */
class CamExactBoundary {
  static function wire(contour:CamContour):Curve {
    final source = contour.exactBoundary;
    if (source == null) throw "Exact CAM offset needs a boundary";
    final curves:Array<Curve> = [];
    defer {
      for (c in curves) c.close();
    }
    final boundary = source.copy();
    final reverse = contour.signedArea < 0;
    if (reverse) boundary.reverse();
    for (s in boundary) {
      final a = reverse ? s.end : s.start;
      final b = reverse ? s.start : s.end;
      final mid = s.point(0.5);
      final start = Vector(LengthUnit.metresToMm(a.x), LengthUnit.metresToMm(a.y), 0);
      final end = Vector(LengthUnit.metresToMm(b.x), LengthUnit.metresToMm(b.y), 0);
      curves.push(s.isLine() ? Curve.line(start, end) : Curve.arc(start,
        Vector(LengthUnit.metresToMm(mid.x), LengthUnit.metresToMm(mid.y), 0),
        end));
    }
    final result = Curve.wire(curves);
    return result;
  }

  /** Matched-radius relief centres may be isolated points discarded by regular offsets.
   * Supply separate vertical entries within the SAME operation/provenance, after
   * proving that the complete cutter disc fits the source's removable region.
   */
  public static function reliefCenters(contour:CamContour, radius:Float, outside:Bool):Array<Vec3> {
    final result:Array<Vec3> = [];
    final source = contour.exactBoundary;
    if (source == null) return result;
    final orientation = contour.signedArea > 0 ? 1 : -1;
    for (s in source) {
      if (s.center != null
        && Math.abs(s.radius - radius) < 1e-10 && (outside ? s.sweep * orientation < 0 : s.sweep * orientation > 0)) {
        final p = Vec3(s.center.x, s.center.y, 0);
        if (!result.any(q -> q.distanceTo(p) < 1e-10)) result.push(p);
      }
    }
    if (result.length == 0) return result;
    final boundary = wire(contour);
    var face:Null<Sketch> = null;
    try {
      face = Sketch.face(boundary);
      for (p in result) {
        final disc = Sketch.circle(LengthUnit.metresToMm(radius),
          Plane(Vector(LengthUnit.metresToMm(p.x), LengthUnit.metresToMm(p.y), 0), Vector.X(), Vector.Z()));
        var overlap:Null<materia.cad.Shape> = null;
        try {
          final hit = outside ? disc.shape.common(face.shape) : disc.shape.cut(face.shape);
          overlap = hit;
          final area = hit.area();
          hit.close();
          overlap = null;
          if (area > 1e-6) throw "CAM matched-radius relief would gouge the source boundary";
          disc.close();
        } catch (e:Exception) {
          overlap?.close();
          disc.close();
          throw e;
        }
      }
      face.close();
      boundary.close();
      return result;
    } catch (e:Exception) {
      face?.close();
      boundary.close();
      throw e;
    }
  }

  public static function offset(contour:CamContour, radius:Float, depth:Float, outside:Bool):Array<PathGeometry> {
    final source = contour.exactBoundary;
    if (source == null) throw "Exact CAM offset needs a boundary";
    // A cutter-sized circular hole has a point centreline, supplied by reliefCenters.
    if (!outside && source.length > 0 && source[0].center != null) {
      final center = source[0].center;
      if (!source.any(s -> s.center == null
        || s.center.distanceTo(center) > 1e-10 || Math.abs(s.radius - radius) > 1e-10)) {
        return [];
      }
    }
    final boundary = wire(contour);
    var shifted:Null<Curve> = null;
    var owned:Array<materia.cad.Edge> = [];
    try {
      shifted = boundary.offset((outside ? 1 : -1) * LengthUnit.metresToMm(radius));
      if (shifted.shape.subshapeCount(CadKit.ShapeKind.Wire)
        != 1) {
        throw "CAM exact offset splits or exhausts the profile";
      }
      final edges = shifted.shape.edges();
      for (i in 0...edges.count()) owned.push(edges.at(i));
      final sampled = CamContour.fromEdges(owned, "mm", contour.chordTolerance);
      if (outside ? Math.abs(sampled.signedArea) <= Math.abs(contour.signedArea) : Math.abs(sampled.signedArea)
        >= Math.abs(contour.signedArea)) {
        throw "CAM exact offset has incorrect material side";
      }
      var result:Array<PathGeometry> = [];
      for (edge in owned) {
        final shape = edge.cloneShape();
        defer shape.close();
        final kind = shape.curveKind();
        final a = shape.positionAt(0);
        final b = shape.positionAt(1);
        if (Math.abs(a.get_z()) > 1e-7
          || Math.abs(b.get_z()) > 1e-7) {
          throw "CAM exact offset is outside its work plane";
        }
        if (kind == CadKit.CurveKind.Line) {
          result.push(Line(Vec3(LengthUnit.mmToMetres(a.get_x()), LengthUnit.mmToMetres(a.get_y()), depth),
            Vec3(LengthUnit.mmToMetres(b.get_x()), LengthUnit.mmToMetres(b.get_y()), depth)));
        } else if (kind == CadKit.CurveKind.Circle) {
          final axis = shape.edgeAxis();
          final center = axis.get_origin();
          final circleRadius = axis.get_radius();
          if (Math.abs(axis.get_direction().get_z()) < 1 - 1e-9
            || circleRadius <= 0) {
            throw "CAM exact offset circle is outside its work plane";
          }
          // positionAt follows increasing curve parameters; edge topology
          // can reverse tangentAt, so the axis determines the arc sign.
          final sign = axis.get_direction().get_z() > 0 ? 1.0 : -1.0;
          result.push(Arc(Vec3(LengthUnit.mmToMetres(center.get_x()),
            LengthUnit.mmToMetres(center.get_y()),
            depth),
            LengthUnit.mmToMetres(circleRadius),
            Math.atan2(a.get_y() - center.get_y(), a.get_x() - center.get_x()),
            sign * shape.edgeLength() / circleRadius));
        } else {
          throw "CAM exact offset needs planar lines and arcs";
        }
      }
      result = connect(result);
      for (e in owned) e.close();
      owned = [];
      shifted.close();
      shifted = null;
      boundary.close();
      return result;
    } catch (e:Exception) {
      for (edge in owned) edge.close();
      shifted?.close();
      boundary.close();
      throw e;
    }
  }

  /** Native edge enumeration is unordered. Join exact endpoints, reversing
   * each line/arc as needed; never bridge a gap with an extra cutting move.
   */
  static function connect(edges:Array<PathGeometry>):Array<PathGeometry> {
    if (edges.length == 0) throw "CAM exact offset has no edges";
    final remaining = edges.copy();
    final first = remaining.shift();
    if (first == null) throw "CAM exact offset has no edges";
    final result:Array<PathGeometry> = [first];
    function point(edge:PathGeometry, end:Bool):Vec3 return materia.toolpath.geometry.GeometryTools.pointAt(edge,
      end ? materia.toolpath.geometry.GeometryTools.length(edge) : 0);
    while (remaining.length > 0) {
      final end = point(result[result.length - 1], true);
      var match = -1;
      var reverse = false;
      for (index in 0...remaining.length) {
        final forward = end.distanceTo(point(remaining[index], false)) < 1e-9;
        final backward = end.distanceTo(point(remaining[index], true)) < 1e-9;
        if (forward || backward) {
          if (match >= 0 || (forward && backward)) throw "CAM exact offset has an ambiguous junction";
          match = index;
          reverse = backward;
        }
      }
      if (match < 0) throw "CAM exact offset has an open boundary";
      var edge = remaining.splice(match, 1)[0];
      if (reverse) {
        edge = switch edge {
          case Line(a, b):
            Line(b, a);
          case Arc(center, radius, start, sweep):
            Arc(center, radius, start + sweep, -sweep);
          case _:
            throw "CAM exact offset needs planar lines and arcs";
        };
      }
      result.push(edge);
    }
    if (point(result[result.length - 1],
      true).distanceTo(point(result[0], false)) >= 1e-9) {
      throw "CAM exact offset has an open boundary";
    }
    return result;
  }

}

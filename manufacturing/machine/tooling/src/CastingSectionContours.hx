package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Model;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry as G;
import materia.casting.CastingProfiles as P;
import materia.casting.CastingSection.CastingSectionContour;

/** Exact BREP sections in the declared plane's XY coordinates, shared by
 * drawings and machining. Only straight/circular boundaries become line/arc
 * records; unsupported curves and ambiguous junctions never become polygons.
 */
class CastingSectionContours {
  static inline final EPS = 1e-7;

  /** Right-handed section frame with local Z along a declared unit normal. */
  public static function normalFrame(direction:{x:Float,
    y:Float, z:Float}, sourceId:String):AssemblyFrame return F.sectionFrame(direction,
    sourceId);

  public static function section(part:Part, plane:AssemblyFrame, sourceId:String):Array<CastingSectionContour> {
    final scope = Scope();
    try {
      final checked = materia.casting.CastingRecordCodec.frame(plane);
      if (part.isEmpty()) {
        scope.close();
        return [];
      }
      final local = scope.own(materia.machine.assembly.PosedParts.moved(part, F.inverse(checked)));
      final bounds = local.shape.bounds();
      final low = Vector.fromNative(bounds.get_min());
      final high = Vector.fromNative(bounds.get_max());
      final margin = Math.max(1, high.subtract(low).length());
      final face = scope.own(Sketch.rectangle(high.x - low.x + 2 * margin,
        high.y - low.y + 2 * margin,
        Plane(Vector((low.x + high.x) / 2, (low.y + high.y) / 2, 0), Vector.X(), Vector.Z())));
      // Filled planar intersection removes internal seams at blind-hole
      // floors. A boundary-edge section alone can mistake those for holes.
      final common = scope.own(Model(local.shape.common(face.shape)));
      final filled = scope.own(Model(common.shape.refined()));
      final segments:Array<CastingSegment> = [];
      for (faceIndex in 0...filled.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final region = scope.own(Model(filled.shape.subshape(CadKit.ShapeKind.Face, faceIndex)));
        for (index in 0...region.shape.subshapeCount(CadKit.ShapeKind.Edge)) {
          final edge = scope.own(Model(region.shape.subshape(CadKit.ShapeKind.Edge, index)));
          final kind = edge.shape.curveKind();
          if (kind != CadKit.CurveKind.Line
            && kind != CadKit.CurveKind.Circle) {
            throw "Unsupported section curve (kind " + kind + ")";
          }
          final a = Vector.fromNative(edge.shape.positionAt(0));
          final b = Vector.fromNative(edge.shape.positionAt(1));
          if (Math.abs(a.z) > EPS || Math.abs(b.z) > EPS) throw "Section edge is outside its plane";
          if (kind == CadKit.CurveKind.Line) {
            if (a.subtract(b).length() > EPS) segments.push(P.line({x: a.x, y: a.y}, {x: b.x, y: b.y}));
          } else {
            final axis = edge.shape.edgeAxis();
            final center = Vector.fromNative(axis.get_origin());
            final radius = axis.get_radius();
            if (Math.abs(Vector.fromNative(axis.get_direction()).z) < 1 - EPS
              || radius <= EPS) {
              throw "Section circle is outside its plane";
            }
            // Endpoints use increasing curve parameters. Topological edge
            // orientation reverses tangentAt(), but not positionAt().
            final sign = axis.get_direction().get_z() > 0 ? 1.0 : -1.0;
            final sweep = sign * edge.shape.edgeLength() / radius;
            if (Math.abs(Math.abs(sweep) - 2 * Math.PI) < EPS) {
              for (arc in P.circle(center.x, center.y, radius)) segments.push(arc);
            } else {
              segments.push({
                kind: Arc,
                start: {x: a.x, y: a.y},
                end: {x: b.x, y: b.y},
                center: {x: center.x, y: center.y},
                sweep: sweep
              });
            }
          }
        }
      }
      scope.close();
      final contours = loops(segments);
      final result:Array<CastingSectionContour> = [];
      for (contour in contours) {
        var depth = 0;
        final point = contour[0].start;
        for (other in contours) {
          if (other != contour && G.inside(other, point.x, point.y)) depth++;
        }
        result.push({contour: contour, depth: depth});
      }
      result.sort((a, b) -> a.depth != b.depth ? a.depth - b.depth : compare(a.contour[0], b.contour[0]));
      return result;
    } catch (error:Exception) {
      scope.close();
      throw "Casting section " + sourceId + ": " + '$error';
    }
  }

  static function compare(a:CastingSegment, b:CastingSegment):Int {
    for (pair in [[a.start.x, b.start.x], [a.start.y, b.start.y], [a.end.x, b.end.x], [a.end.y, b.end.y]]) {
      final order = std.Comparison.compare(pair[0], pair[1]);
      if (order != 0) return order;
    }
    return 0;
  }

  static function reverse(segment:CastingSegment):CastingSegment return {
    kind: segment.kind,
    start: segment.end,
    end: segment.start,
    center: segment.center,
    sweep: -segment.sweep
  };

  static function loops(edges:Array<CastingSegment>):Array<Array<CastingSegment>> {
    for (edge in edges) {
      for (point in [edge.start, edge.end]) {
        var degree = 0;
        for (other in edges) {
          if (P.distance(point, other.start) <= EPS) degree++;
          if (P.distance(point, other.end) <= EPS) degree++;
        }
        if (degree != 2) throw degree < 2 ? "Open section contour" : "Ambiguous section junction";
      }
    }
    edges.sort(compare);
    final result:Array<Array<CastingSegment>> = [];
    while (edges.length > 0) {
      final first = edges.shift();
      if (first == null) throw "Missing section segment";
      var loop = [first];
      var end = first.end;
      while (P.distance(end, first.start) > EPS) {
        var next = -1;
        var backward = false;
        for (index in 0...edges.length) {
          final forward = P.distance(end, edges[index].start) <= EPS;
          final back = P.distance(end, edges[index].end) <= EPS;
          if (forward || back) {
            if (next >= 0 || (forward && back)) throw "Ambiguous section junction";
            next = index;
            backward = back;
          }
        }
        if (next < 0) throw "Open section contour";
        var edge = edges.splice(next, 1)[0];
        if (backward) edge = reverse(edge);
        loop.push(edge);
        end = edge.end;
      }
      if (G.area(loop) < 0) loop = [for (index in 0...loop.length) reverse(loop[loop.length - 1 - index])];
      var start = 0;
      for (index in 1...loop.length) {
        if (compare(loop[index], loop[start]) < 0) start = index;
      }
      loop = loop.slice(start).concat(loop.slice(0, start));
      G.validate(loop);
      result.push(loop);
    }
    return result;
  }
}

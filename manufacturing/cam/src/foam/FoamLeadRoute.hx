package materia.cam.foam;

import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.RuledGeometry.StationPoints;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.setup.WireSweptClearance;

/** A cyclic seam and a certified waste-side lead, with cold approach points.
    Candidate normals follow each face separately. The continuous-station
    verifier decides whether their interpolation clears the ruled contour. */
class FoamLeadRoute {
  public final spans:Array<PathGeometry>;
  public final seam:StationPoints;
  public final outside:StationPoints;
  public final above:StationPoints;

  public function new(curves:RuledCurves, winding:Float, setup:Setup, settings:FoamCutSettings,
      ?protectedParts:Array<Array<Fixture>>) {
    final stock = setup.stock;
    final frame = setup.wireFrame;
    if (stock == null || frame == null || Math.abs(frame.direction.z) > 1e-10) {
      throw "Foam leads need stock and a horizontal wire frame";
    }
    final block = Fixture("stock", stock.minX, stock.maxX, stock.minY, stock.maxY, stock.bottom, stock.top);
    final offsets = setup.wireSet?.offsets ?? [p(0, 0, 0)];
    var safeBase = stock.safeZ;
    for (offset in offsets) safeBase = Math.max(safeBase, stock.safeZ - frame.vector(offset).z);
    final h = p(frame.direction.y, -frame.direction.x, 0);
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (x in [stock.minX, stock.maxX]) {
      for (y in [stock.minY, stock.maxY]) {
        final value = x * h.x + y * h.y;
        low = Math.min(low, value);
        high = Math.max(high, value);
      }
    }
    final envelope:ExitEnvelope = {
      frame: frame,
      axis: h,
      low: low,
      high: high,
      top: stock.top,
      clearance: settings.clearance
    };
    var found:Null<LeadChoice> = null;
    for (index in 0...curves.spans.length) {
      for (fraction in [0.0, 0.5]) {
        final routed = rotate(curves.spans, index, fraction);
        final start = RuledGeometry.pointsAt(routed[0], 0);
        final first = RuledGeometry.sides(routed[0]);
        final last = RuledGeometry.sides(routed[routed.length - 1]);
        final na = normal(last.a, first.a, winding);
        final nb = normal(last.b, first.b, winding);
        if (na == null || nb == null || frame.vector(na).z < -1e-10 || frame.vector(nb).z < -1e-10) continue;
        final a = exit(start.a, na, envelope);
        final b = exit(start.b, nb, envelope);
        final height = Math.max(safeBase, Math.max(frame.point(a).z, frame.point(b).z)) + settings.clearance;
        final aa = raised(a, height, frame);
        final ab = raised(b, height, frame);
        final descent = Ruled(Line(aa, a), Line(ab, b));
        final lead = Ruled(Line(a, start.a), Line(b, start.b));
        var clear = true;
        for (i in 0...offsets.length) {
          final offset = offsets[i];
          final vector = [offset.x, offset.y, 0.0];
          final moving = GeometryOffset.translate(descent, vector);
          final cutting = GeometryOffset.translate(lead, vector);
          if (!WireSweptClearance.clear(moving, frame, block, settings.radius(), settings.tolerance,
            settings.maxSegments)) {
            clear = false;
            break;
          }
          final fixtures = protectedParts == null ? stock.fixtures : stock.fixtures.concat(protectedParts[i]);
          for (fixture in fixtures) {
            if (!WireSweptClearance.clear(moving, frame, fixture, settings.radius(), settings.tolerance,
              settings.maxSegments) || !WireSweptClearance.clear(cutting, frame, fixture, settings.radius(),
              settings.tolerance, settings.maxSegments)) {
              clear = false;
              break;
            }
          }
          if (!clear) break;
        }
        if (!clear || !RuledLeadClearance.clear(routed, a, b, winding, settings.tolerance, settings.maxSegments)) {
          continue;
        }
        found = LeadChoice(spans: routed, seam: start, outside: {a: a, b: b}, above: {a: aa, b: ab});
        break;
      }
      if (found != null) break;
    }
    if (found == null) throw "No clear foam lead could be certified within the profile and clearance budgets";
    spans = found.spans;
    seam = found.seam;
    outside = found.outside;
    above = found.above;
  }

  public static function raised(point:Vec3, height:Float, frame:WireFrame):Vec3 {
    final distance = height - frame.point(point).z;
    return p(point.x + distance * frame.u.z, point.y + distance * frame.v.z, point.z);
  }

  static function exit(point:Vec3, n:Vec3, envelope:ExitEnvelope):Vec3 {
    final world = envelope.frame.point(point);
    final normal = envelope.frame.vector(n);
    final along = normal.x * envelope.axis.x + normal.y * envelope.axis.y;
    final at = world.x * envelope.axis.x + world.y * envelope.axis.y;
    var distance = Math.POSITIVE_INFINITY;
    if (Math.abs(along) > 1e-10) {
      distance = Math.max(envelope.clearance,
        ((along > 0 ? envelope.high + envelope.clearance : envelope.low - envelope.clearance) - at) / along);
    }
    if (normal.z > 1e-10) {
      distance = Math.min(distance,
        Math.max(envelope.clearance, (envelope.top + envelope.clearance - world.z) / normal.z));
    }
    if (!Math.isFinite(distance)) throw "A foam lead needs a direction out of the block";
    return p(point.x + n.x * distance, point.y + n.y * distance, point.z);
  }

  static function normal(incoming:PathGeometry, outgoing:PathGeometry, winding:Float):Null<Vec3> {
    final a = GeometryTools.tangentAt(incoming, GeometryTools.length(incoming));
    final b = GeometryTools.tangentAt(outgoing, 0);
    final x = a.y + b.y;
    final y = -a.x - b.x;
    final length = Math.sqrt(x * x + y * y);
    final sign = winding > 0 ? 1.0 : -1.0;
    return length < 1e-10 ? null : p(sign * x / length, sign * y / length, 0);
  }

  static function rotate(spans:Array<PathGeometry>, index:Int, fraction:Float):Array<PathGeometry> {
    if (fraction == 0) return spans.slice(index).concat(spans.slice(0, index));
    final result = [trim(spans[index], fraction, 1)];
    for (i in index + 1...spans.length) result.push(spans[i]);
    for (i in 0...index) result.push(spans[i]);
    result.push(trim(spans[index], 0, fraction));
    return result;
  }

  static function trim(geometry:PathGeometry, from:Float, to:Float):PathGeometry {
    final sides = RuledGeometry.sides(geometry);
    return Ruled(side(sides.a, from, to), side(sides.b, from, to));
  }

  static function side(geometry:PathGeometry, from:Float, to:Float):PathGeometry return switch geometry {
    case Line(_, _):
      final length = GeometryTools.length(geometry);
      Line(GeometryTools.pointAt(geometry, length * from), GeometryTools.pointAt(geometry, length * to));
    case Arc(c, r, start, sweep): Arc(c, r, start + sweep * from, sweep * (to - from));
    case _: throw "Foam routing needs planar lines and arcs";
  };

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);
}

private typedef ExitEnvelope = {
  frame:WireFrame,
  axis:Vec3,
  low:Float,
  high:Float,
  top:Float,
  clearance:Float
}

private struct LeadChoice {
  public final spans:Array<PathGeometry>;
  public final seam:StationPoints;
  public final outside:StationPoints;
  public final above:StationPoints;
}

package camkit.foam;

import spatialkit.Vec3;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;
import toolpathkit.path.RuledGeometry.StationPoints;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.Setup;
import toolpathkit.setup.WireFrame;
import toolpathkit.setup.WireSweptClearance;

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
    var stock = setup.stock;
    var frame = setup.wireFrame;
    if (stock == null || frame == null || Math.abs(frame.direction.z) > 1e-10) {
      throw "Foam leads need stock and a horizontal wire frame";
    }
    var block = new Fixture("stock", stock.minX, stock.maxX, stock.minY, stock.maxY, stock.bottom, stock.top);
    var offsets = setup.wireSet == null ? [p(0, 0, 0)] : setup.wireSet.offsets;
    var safeBase = stock.safeZ;
    for (offset in offsets) safeBase = Math.max(safeBase, stock.safeZ - frame.vector(offset).z);
    var h = p(frame.direction.y, -frame.direction.x, 0);
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (x in [stock.minX, stock.maxX]) {
      for (y in [stock.minY, stock.maxY]) {
        var value = x * h.x + y * h.y;
        low = Math.min(low, value);
        high = Math.max(high, value);
      }
    }
    var found:Null<LeadChoice> = null;
    for (index in 0...curves.spans.length) {
      for (fraction in [0.0, 0.5]) {
        var routed = rotate(curves.spans, index, fraction);
        var start = RuledGeometry.pointsAt(routed[0], 0);
        var first = RuledGeometry.sides(routed[0]);
        var last = RuledGeometry.sides(routed[routed.length - 1]);
        var na = normal(last.a, first.a, winding);
        var nb = normal(last.b, first.b, winding);
        if (na == null || nb == null || frame.vector(na).z < -1e-10 || frame.vector(nb).z < -1e-10) continue;
        var a = exit(start.a, na, frame, h, low, high, stock.top, settings.clearance);
        var b = exit(start.b, nb, frame, h, low, high, stock.top, settings.clearance);
        var height = Math.max(safeBase, Math.max(frame.point(a).z, frame.point(b).z)) + settings.clearance;
        var aa = raised(a, height, frame);
        var ab = raised(b, height, frame);
        var descent = Ruled(Line(aa, a), Line(ab, b));
        var lead = Ruled(Line(a, start.a), Line(b, start.b));
        var clear = true;
        for (i in 0...offsets.length) {
          var offset = offsets[i];
          var vector = [offset.x, offset.y, 0.0];
          var moving = GeometryOffset.translate(descent, vector);
          var cutting = GeometryOffset.translate(lead, vector);
          if (!WireSweptClearance.clear(moving, frame, block, settings.radius(), settings.tolerance,
            settings.maxSegments)) {
            clear = false;
            break;
          }
          var fixtures = protectedParts == null ? stock.fixtures : stock.fixtures.concat(protectedParts[i]);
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
        found = new LeadChoice(spans: routed, seam: start, outside: {a: a, b: b}, above: {a: aa, b: ab});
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
    var distance = height - frame.point(point).z;
    return p(point.x + distance * frame.u.z, point.y + distance * frame.v.z, point.z);
  }

  static function exit(point:Vec3, n:Vec3, frame:WireFrame, h:Vec3, low:Float, high:Float, top:Float,
      clearance:Float):Vec3 {
    var world = frame.point(point);
    var normal = frame.vector(n);
    var along = normal.x * h.x + normal.y * h.y;
    var at = world.x * h.x + world.y * h.y;
    var distance = Math.POSITIVE_INFINITY;
    if (Math.abs(along) > 1e-10) {
      distance = Math.max(clearance, ((along > 0 ? high + clearance : low - clearance) - at) / along);
    }
    if (normal.z > 1e-10) distance = Math.min(distance, Math.max(clearance, (top + clearance - world.z) / normal.z));
    if (!Math.isFinite(distance)) throw "A foam lead needs a direction out of the block";
    return p(point.x + n.x * distance, point.y + n.y * distance, point.z);
  }

  static function normal(incoming:PathGeometry, outgoing:PathGeometry, winding:Float):Null<Vec3> {
    var a = GeometryTools.tangentAt(incoming, GeometryTools.length(incoming));
    var b = GeometryTools.tangentAt(outgoing, 0);
    var x = a.y + b.y;
    var y = -a.x - b.x;
    var length = Math.sqrt(x * x + y * y);
    var sign = winding > 0 ? 1.0 : -1.0;
    return length < 1e-10 ? null : p(sign * x / length, sign * y / length, 0);
  }

  static function rotate(spans:Array<PathGeometry>, index:Int, fraction:Float):Array<PathGeometry> {
    if (fraction == 0) return spans.slice(index).concat(spans.slice(0, index));
    var result = [trim(spans[index], fraction, 1)];
    for (i in index + 1...spans.length) result.push(spans[i]);
    for (i in 0...index) result.push(spans[i]);
    result.push(trim(spans[index], 0, fraction));
    return result;
  }

  static function trim(geometry:PathGeometry, from:Float, to:Float):PathGeometry {
    var sides = RuledGeometry.sides(geometry);
    return Ruled(side(sides.a, from, to), side(sides.b, from, to));
  }

  static function side(geometry:PathGeometry, from:Float, to:Float):PathGeometry return switch geometry {
    case Line(_, _):
      var length = GeometryTools.length(geometry);
      Line(GeometryTools.pointAt(geometry, length * from), GeometryTools.pointAt(geometry, length * to));
    case Arc(c, r, start, sweep): Arc(c, r, start + sweep * from, sweep * (to - from));
    case _: throw "Foam routing needs planar lines and arcs";
  };

  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);
}

private struct LeadChoice {
  public final spans:Array<PathGeometry>;
  public final seam:StationPoints;
  public final outside:StationPoints;
  public final above:StationPoints;
}

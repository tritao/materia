package materia.cnc;

import materia.cnc.CncDiagnostic.CncSeverity;
import materia.cnc.interp.CncInterpOp;
import materia.spatial.Vec3;
import materia.toolpath.geometry.ArcPlane;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import std.collections.ReadonlyArray;

/** Bounded line/arc cutter-radius offsets with explicit entry and exit moves. */
class CncCompensator {
  public static function resolve(ops:ReadonlyArray<CncInterpOp>):CncCompensationResult {
    final output:Array<ToolpathOp> = [];
    final diagnostics:Array<CncDiagnostic> = [];
    var index = 0;
    while (index < ops.length) {
      switch ops[index] {
        case CutterCompStart(side, radius, plane, span):
          var end = index + 1;
          while (end < ops.length && !switch ops[end] {
            case CutterCompEnd(_):
              true;
            case _:
              false;
          }) {
            end++;
          }
          var after = end + 1;
          while (after < ops.length && geometry(pathOrNull(ops[after])) == null && !switch ops[after] {
            case Path(End(_)), CutterCompStart(_, _, _, _), CutterCompEnd(_):
              true;
            case _:
              false;
          }) {
            after++;
          }
          try {
            if (end >= ops.length) throw error(span, "G41/G42 requires G40 and lead-out");
            if (after >= ops.length) throw error(span, "G40 requires a lead-out line");
            final section = compensate([for (op in ops.slice(index + 1, end)) path(op)],
              path(ops[after]),
              side,
              radius,
              plane,
              span);
            var insertAt = section.length - 1;
            for (cursor in (end + 1)...after) section.insert(insertAt++, path(ops[cursor]));
            for (op in section) output.push(op);
          } catch (error:CncDiagnostic) {
            diagnostics.push(error);
            for (cursor in (index + 1)...Math.min(end, ops.length).toInt()) output.push(path(ops[cursor]));
            for (cursor in (end + 1)...Math.min(after, ops.length).toInt()) output.push(path(ops[cursor]));
            if (after < ops.length) output.push(path(ops[after]));
          }
          index = Math.min(ops.length, after + 1).toInt();
        case CutterCompEnd(span):
          diagnostics.push(CncDiagnostic(Error, "CNC_COMP", span, "G40 has no active cutter compensation"));
          index++;
        case Path(other):
          output.push(other);
          index++;
      }
    }
    return CncCompensationResult(output, diagnostics);
  }

  static function pathOrNull(op:CncInterpOp):Null<ToolpathOp> return switch op {
    case Path(value):
      value;
    case _:
      null;
  };

  static function path(op:CncInterpOp):ToolpathOp {
    final value = pathOrNull(op);
    if (value == null) throw "cutter compensation marker inside path section";
    return value;
  }

  static function compensate(section:Array<ToolpathOp>,
      exit:ToolpathOp,
      side:Int,
      radius:Float,
      plane:ArcPlane,
      span:Provenance):Array<ToolpathOp> {
    final positions:Array<Int> = [];
    for (cursor in 0...section.length) {
      if (geometry(section[cursor]) != null) positions.push(cursor);
    }
    if (positions.length < 2) throw error(span, "cutter compensation needs a lead-in and contour");
    final entry = section[positions[0]];
    final lead = geometry(entry);
    if (lead == null || !isLine(lead)) throw error(span, "G41/G42 lead-in must be a line");
    if (GeometryTools.length(lead) < radius - 1e-10) {
      throw error(opSpan(entry),
        "cutter compensation lead-in is shorter than tool radius");
    }
    final exitGeometry = geometry(exit);
    if (exitGeometry == null || !isLine(exitGeometry)) throw error(opSpan(exit), "G40 requires a linear lead-out");
    if (GeometryTools.length(exitGeometry) < 2.0 * radius - 1e-10) {
      throw error(opSpan(exit),
        "G40 lead-out is shorter than tool diameter");
    }
    final contours:Array<ToolpathOp> = [for (cursor in 1...positions.length) section[positions[cursor]]];
    final contourGeometries:Array<PathGeometry> = [];
    final shifted:Array<PathGeometry> = [];
    for (op in contours) {
      final g = geometry(op);
      if (g == null) throw error(opSpan(op), "cutter compensation contour cannot contain a barrier");
      contourGeometries.push(g);
      shifted.push(offset(g, side, radius, plane, opSpan(op)));
    }
    final output:Array<ToolpathOp> = section.slice(0, positions[0]);
    final leadStart = GeometryTools.pointAt(lead, 0.0);
    final first = GeometryTools.pointAt(shifted[0], 0.0);
    output.push(replaceGeometry(entry, PathGeometry.Line(leadStart, first)));
    for (cursor in (positions[0] + 1)...positions[1]) output.push(section[cursor]);
    final handed = side * (plane == XZ ? -1 : 1);
    for (cursor in 0...shifted.length) {
      if (cursor + 1 < shifted.length) {
        final corner = GeometryTools.pointAt(contourGeometries[cursor],
          GeometryTools.length(contourGeometries[cursor]));
        final current = shifted[cursor];
        final next = shifted[cursor + 1];
        final endPoint = GeometryTools.pointAt(current, GeometryTools.length(current));
        final nextStart = GeometryTools.pointAt(next, 0.0);
        if (endPoint.distanceTo(nextStart) > 1e-9) {
          final turn = cross(tangent(contourGeometries[cursor], true, plane),
            tangent(contourGeometries[cursor + 1], false, plane));
          if (Math.abs(turn) < 1e-9) {
            throw error(opSpan(contours[cursor + 1]),
              "cutter compensation has an ambiguous tangent junction");
          }
          if (handed * turn > 0.0) {
            final meeting = intersection(current, next, corner, plane);
            if (meeting == null) {
              throw error(opSpan(contours[cursor + 1]), "cutter compensation gouge at inside corner");
            }
            shifted[cursor] = clip(current, false, meeting, plane, opSpan(contours[cursor]));
            shifted[cursor + 1] = clip(next, true, meeting, plane, opSpan(contours[cursor + 1]));
          } else {
            final join = roundJoin(corner, endPoint, nextStart, plane, turn < 0.0 ? -1 : 1, radius);
            output.push(replaceGeometry(contours[cursor], shifted[cursor]));
            output.push(replaceGeometry(contours[cursor], join));
            appendGap(output, section, positions, cursor + 1);
            continue;
          }
        }
      }
      output.push(replaceGeometry(contours[cursor], shifted[cursor]));
      appendGap(output, section, positions, cursor + 1);
    }
    final finalGeometry = shifted[shifted.length - 1];
    final finalPoint = GeometryTools.pointAt(finalGeometry, GeometryTools.length(finalGeometry));
    final exitEnd = GeometryTools.pointAt(exitGeometry, GeometryTools.length(exitGeometry));
    output.push(replaceGeometry(exit, PathGeometry.Line(finalPoint, exitEnd)));
    return output;
  }

  static function appendGap(output:Array<ToolpathOp>,
      section:Array<ToolpathOp>, positions:Array<Int>, motionIndex:Int):Void {
    final from = positions[motionIndex] + 1;
    final to = motionIndex + 1 < positions.length ? positions[motionIndex + 1] : section.length;
    for (cursor in from...to) output.push(section[cursor]);
  }

  static function offset(g:PathGeometry, side:Int, radius:Float, plane:ArcPlane, span:Provenance):PathGeometry {
    final handed = side * (plane == XZ ? -1 : 1);
    return switch g {
      case Ruled(_, _):
        throw error(span, "wire kerf compensation belongs to its station profiles");
      case Line(start, end):
        final a = coords(start, plane);
        final b = coords(end, plane);
        if (Math.abs(a[2] - b[2]) > 1e-9) throw error(span, "cutter compensation requires motion in its active plane");
        final dx = b[0] - a[0];
        final dy = b[1] - a[1];
        final length = Math.sqrt(dx * dx + dy * dy);
        if (length <= 1e-12) throw error(span, "cutter compensation needs nonzero planar motion");
        final du = -handed * dy * radius / length;
        final dv = handed * dx * radius / length;
        PathGeometry.Line(point(a[0] + du, a[1] + dv, a[2], plane), point(b[0] + du, b[1] + dv, b[2], plane));
      case Arc(center, r, angle, sweep):
        if (plane != XY) throw error(span, "cutter plane does not match arc plane");
        final shifted = r - handed * (sweep > 0.0 ? 1 : -1) * radius;
        if (shifted <= 1e-12) throw error(span, "cutter compensation gouges arc radius");
        PathGeometry.Arc(center, shifted, angle, sweep);
      case Circular(center, r, angle, sweep, arcPlane, rise):
        if (arcPlane != plane || Math.abs(rise) > 1e-9) {
          throw error(span,
            "cutter compensation requires arcs in its active plane");
        }
        final shifted = r - handed * (sweep > 0.0 ? 1 : -1) * radius;
        if (shifted <= 1e-12) throw error(span, "cutter compensation gouges arc radius");
        PathGeometry.Circular(center, shifted, angle, sweep, plane, 0.0);
    };
  }

  static function intersection(a:PathGeometry, b:PathGeometry, corner:Vec3, plane:ArcPlane):Null<Vec3> {
    final candidates:Array<Vec3> = [];
    final aLine = isLine(a);
    final bLine = isLine(b);
    if (aLine && bLine) {
      final p = coords(GeometryTools.pointAt(a, 0.0), plane);
      final q = coords(GeometryTools.pointAt(b, 0.0), plane);
      final da = tangent(a, false, plane);
      final db = tangent(b, false, plane);
      final den = cross(da, db);
      if (Math.abs(den) > 1e-12) {
        final t = cross([q[0] - p[0], q[1] - p[1]], db) / den;
        candidates.push(point(p[0] + da[0] * t, p[1] + da[1] * t, p[2], plane));
      }
    } else if (aLine != bLine) {
      final line = aLine ? a : b;
      final arc = aLine ? b : a;
      final p = coords(GeometryTools.pointAt(line, 0.0), plane);
      final d = tangent(line, false, plane);
      final c = arcCenter(arc, plane);
      final radius = arcRadius(arc);
      final fx = p[0] - c[0];
      final fy = p[1] - c[1];
      final dot = fx * d[0] + fy * d[1];
      final discriminant = dot * dot - (fx * fx + fy * fy - radius * radius);
      if (discriminant >= -1e-12) {
        final root = Math.sqrt(Math.max(0.0, discriminant));
        for (t in [-dot - root, -dot + root]) candidates.push(point(p[0] + d[0] * t, p[1] + d[1] * t, p[2], plane));
      }
    } else {
      final ca = arcCenter(a, plane);
      final cb = arcCenter(b, plane);
      final dx = cb[0] - ca[0];
      final dy = cb[1] - ca[1];
      final d = Math.sqrt(dx * dx + dy * dy);
      final ra = arcRadius(a);
      final rb = arcRadius(b);
      if (d > 1e-12 && d <= ra + rb + 1e-10 && d >= Math.abs(ra - rb) - 1e-10) {
        final along = (ra * ra - rb * rb + d * d) / (2.0 * d);
        final height = Math.sqrt(Math.max(0.0, ra * ra - along * along));
        final mx = ca[0] + along * dx / d;
        final my = ca[1] + along * dy / d;
        candidates.push(point(mx - height * dy / d, my + height * dx / d, ca[2], plane));
        candidates.push(point(mx + height * dy / d, my - height * dx / d, ca[2], plane));
      }
    }
    var best:Null<Vec3> = null;
    var score = Math.POSITIVE_INFINITY;
    for (candidate in candidates) {
      if (!contains(a, candidate, plane) || !contains(b, candidate, plane)) continue;
      final distance = candidate.distanceTo(corner);
      if (distance < score) {
        best = candidate;
        score = distance;
      }
    }
    return best;
  }

  static function contains(g:PathGeometry, p:Vec3, plane:ArcPlane):Bool {
    if (isLine(g)) {
      final start = coords(GeometryTools.pointAt(g, 0.0), plane);
      final end = coords(GeometryTools.pointAt(g, GeometryTools.length(g)), plane);
      final value = coords(p, plane);
      final dx = end[0] - start[0];
      final dy = end[1] - start[1];
      final length2 = dx * dx + dy * dy;
      final t = ((value[0] - start[0]) * dx + (value[1] - start[1]) * dy) / length2;
      return t >= -1e-8 && t <= 1.0 + 1e-8;
    }
    final c = arcCenter(g, plane);
    final value = coords(p, plane);
    final angle = Math.atan2(value[1] - c[1], value[0] - c[0]);
    final start = arcStart(g);
    final sweep = arcSweep(g);
    for (shift in -2...3) {
      final fraction = (angle + 2.0 * Math.PI * shift - start) / sweep;
      if (fraction >= -1e-8 && fraction <= 1.0 + 1e-8) return true;
    }
    return false;
  }

  static function clip(g:PathGeometry, atStart:Bool, p:Vec3, plane:ArcPlane, span:Provenance):PathGeometry {
    if (isLine(g)) {
      final start = GeometryTools.pointAt(g, 0.0);
      final end = GeometryTools.pointAt(g, GeometryTools.length(g));
      final result = atStart ? PathGeometry.Line(p, end) : PathGeometry.Line(start, p);
      if (GeometryTools.length(result) <= 1e-10) throw error(span, "cutter compensation gouges a line segment");
      return result;
    }
    final c = arcCenter(g, plane);
    final value = coords(p, plane);
    final angle = Math.atan2(value[1] - c[1], value[0] - c[0]);
    final start = arcStart(g);
    final sweep = arcSweep(g);
    var fraction = Math.NaN;
    for (shift in -2...3) {
      final candidate = (angle + 2.0 * Math.PI * shift - start) / sweep;
      if (candidate >= -1e-8 && candidate <= 1.0 + 1e-8 && (!Math.isFinite(fraction) || Math.abs(candidate - (atStart
        ? 0.0 : 1.0)) < Math.abs(fraction - (atStart ? 0.0 : 1.0)))) {
        fraction = candidate;
      }
    }
    if (!Math.isFinite(fraction) || (fraction <= 1e-8 && !atStart) || (fraction >= 1.0 - 1e-8 && atStart)) {
      throw error(span,
        "cutter compensation gouges an arc segment");
    }
    final newStart = atStart ? start + sweep * fraction : start;
    final newSweep = atStart ? sweep * (1.0 - fraction) : sweep * fraction;
    return switch g {
      case Arc(center, radius, _, _):
        PathGeometry.Arc(center, radius, newStart, newSweep);
      case Circular(center, radius, _, _, arcPlane, _):
        PathGeometry.Circular(center, radius, newStart, newSweep, arcPlane, 0.0);
      case _:
        throw "line already handled";
    };
  }

  static function roundJoin(corner:Vec3,
      from:Vec3, to:Vec3, plane:ArcPlane, direction:Int, radius:Float):PathGeometry {
    final c = coords(corner, plane);
    final a = coords(from, plane);
    final b = coords(to, plane);
    final start = Math.atan2(a[1] - c[1], a[0] - c[0]);
    final end = Math.atan2(b[1] - c[1], b[0] - c[0]);
    var sweep = end - start;
    if (direction > 0) {
      while (sweep <= 0.0) sweep += 2.0 * Math.PI;
    }
    else {
      while (sweep >= 0.0) sweep -= 2.0 * Math.PI;
    }
    return plane == XY ? PathGeometry.Arc(corner, radius, start, sweep) : PathGeometry.Circular(corner,
      radius,
      start,
      sweep,
      plane,
      0.0);
  }

  static function tangent(g:PathGeometry, atEnd:Bool, plane:ArcPlane):Array<Float> {
    if (isLine(g)) {
      final a = coords(GeometryTools.pointAt(g, 0.0), plane);
      final b = coords(GeometryTools.pointAt(g, GeometryTools.length(g)), plane);
      final dx = b[0] - a[0];
      final dy = b[1] - a[1];
      final length = Math.sqrt(dx * dx + dy * dy);
      return [dx / length, dy / length];
    }
    final angle = arcStart(g) + (atEnd ? arcSweep(g) : 0.0);
    final sign = arcSweep(g) > 0.0 ? 1.0 : -1.0;
    return [-Math.sin(angle) * sign, Math.cos(angle) * sign];
  }

  static function arcCenter(g:PathGeometry, plane:ArcPlane):Array<Float> return switch g {
    case Arc(center, _, _, _), Circular(center, _, _, _, _, _):
      coords(center, plane);
    case _:
      throw "not an arc";
  };
  static function arcRadius(g:PathGeometry):Float return switch g {
    case Arc(_, radius, _, _), Circular(_, radius, _, _, _, _):
      radius;
    case _:
      throw "not an arc";
  };
  static function arcStart(g:PathGeometry):Float return switch g {
    case Arc(_, _, start, _), Circular(_, _, start, _, _, _):
      start;
    case _:
      throw "not an arc";
  };
  static function arcSweep(g:PathGeometry):Float return switch g {
    case Arc(_, _, _, sweep), Circular(_, _, _, sweep, _, _):
      sweep;
    case _:
      throw "not an arc";
  };
  static function isLine(g:PathGeometry):Bool return switch g {
    case Line(_, _):
      true;
    case _:
      false;
  };
  static function geometry(op:Null<ToolpathOp>):Null<PathGeometry> return op == null ? null : switch op {
    case Move(_, g, _, _, _):
      g;
    case _:
      null;
  };
  static function opSpan(op:ToolpathOp):Provenance return switch op {
    case Move(_, _, _, _, span), MachineMove(_, _, _, _, span), SetSetup(_, span):
      span;
    case PositionJoint(_, _, span), WaitSignal(_, _, _, span), FeedPerRevolution(_, _, _, span):
      span;
    case ElectronicGear(_, _, span), ReleaseGear(_, span):
      span;
    case Dwell(_, span), Spindle(_, _, span), Coolant(_,
      _, span), ToolChange(_, span), ToolLengthOffset(_, _, span), OptionalStop(span), ProgramStop(span), End(span):
      span;
    case Deposit(_,
      _, _, span), DepositOff(span), FilamentMove(_, _, span), Heat(_, _, _, span), Fan(_, _, span), Layer(_,
      _,
      span), Feature(_,
      span), PrintObject(_,
      _,
      span):
      span;
  };
  static function replaceGeometry(op:ToolpathOp, geometry:PathGeometry):ToolpathOp return switch op {
    case Move(kind, _, speed, blend, span):
      ToolpathOp.Move(kind, geometry, speed, blend, span);
    case _:
      throw "cutter compensation needs motion";
  };
  static function coords(p:Vec3, plane:ArcPlane):Array<Float> return switch plane {
    case XY:
      [p.x, p.y, p.z];
    case XZ:
      [p.x, p.z, p.y];
    case YZ:
      [p.y, p.z, p.x];
  };
  static function point(u:Float, v:Float, axial:Float, plane:ArcPlane):Vec3 return switch plane {
    case XY:
      Vec3(u, v, axial);
    case XZ:
      Vec3(u, axial, v);
    case YZ:
      Vec3(axial, u, v);
  };
  static function cross(a:Array<Float>, b:Array<Float>):Float return a[0] * b[1] - a[1] * b[0];
  static function error(span:Provenance, message:String):CncDiagnostic return CncDiagnostic(Error, "CNC_COMP", span,
    message);
}

class CncCompensationResult {
  public function new(public final ops:Array<ToolpathOp>, public final diagnostics:Array<CncDiagnostic>) {}
}

package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.cad.sheetmetal.OutlineBoolean.OutlineMode;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.sheetmetal.BoundaryOrigin;
import materia.spatial.Vec2;

/** Analytic line/arc region booleans; callers choose whether disconnected components are valid. */
class OutlineBoolean {
  static inline final EPS:Float = 1e-8;
  public static function subtract(source:WallOutline,
      tool:WallOutline, owner:String, ?origin:BoundaryOrigin):WallOutline {
    final result = regions(source, tool, owner, origin);
    if (result.length == 0) throw SheetDiagnosis("sheet.cut-empty", "Cut removes the entire wall");
    if (result.length != 1) {
      throw SheetDiagnosis("sheet.cut-disconnected",
        "Cut splits the wall into separate regions");
    }
    return result[0];
  }
  /** Bend strips may have separate patches joined through their neighbouring walls. */
  public static function regions(source:WallOutline,
      tool:WallOutline, owner:String, ?origin:BoundaryOrigin):Array<WallOutline> {
    return combine(source, tool, owner, Difference, origin ?? BoundaryOrigin.Cut(owner));
  }
  public static function intersection(source:WallOutline, tool:WallOutline, owner:String):Array<WallOutline> {
    return combine(source, tool, owner, Intersection, BoundaryOrigin.Cut(owner));
  }
  /** Preserve authored identities; contributing contours must use distinct identity namespaces. */
  public static function union(source:WallOutline, tool:WallOutline):Array<WallOutline> {
    return combine(source, tool, "", Union, BoundaryOrigin.Authored);
  }
  static function combine(source:WallOutline,
      tool:WallOutline, owner:String, mode:OutlineMode, origin:BoundaryOrigin):Array<WallOutline> {
    final pieces:Array<OutlinePiece> = [];
    collect(source, [tool], false, owner, pieces, mode, origin);
    collect(tool, [source], true, owner, pieces, mode, origin);
    return assemble(pieces);
  }
  /** Evaluate final union membership together, avoiding temporary point-contact contours. */
  public static function unionMany(outlines:Array<WallOutline>):Array<WallOutline> {
    final pieces:Array<OutlinePiece> = [];
    for (i in 0...outlines.length) {
      final others:Array<WallOutline> = [];
      for (j in 0...outlines.length) {
        if (i != j) others.push(outlines[j]);
      }
      collect(outlines[i], others, false, "", pieces, Union, BoundaryOrigin.Authored);
    }
    return assemble(pieces);
  }
  static function assemble(pieces:Array<OutlinePiece>):Array<WallOutline> {
    final loops:Array<Array<Segment>> = [];
    final ids:Array<Array<String>> = [];
    final roles:Array<Array<BoundaryOrigin>> = [];
    while (pieces.length > 0) {
      final first = pieces.shift();
      if (first == null) throw SheetDiagnosis("sheet.cut-boundary", "Cut boundary has no initial segment");
      final loop = [first.segment];
      final names = [first.identity];
      final origins = [first.origin];
      var end = first.segment.end;
      while (end.distanceTo(first.segment.start) > EPS) {
        var candidate = -1;
        for (i in 0...pieces.length) {
          if (pieces[i].segment.start.distanceTo(end) <= EPS) {
            if (candidate >= 0) {
              throw SheetDiagnosis("sheet.cut-boundary",
                "Cut boundary branches at a tangent contact");
            }
            candidate = i;
          }
        }
        if (candidate < 0) throw SheetDiagnosis("sheet.cut-boundary", "Cut boundary does not close");
        final next = pieces[candidate];
        pieces.splice(candidate, 1);
        loop.push(next.segment);
        names.push(next.identity);
        origins.push(next.origin);
        end = next.segment.end;
      }
      loops.push(loop);
      ids.push(names);
      roles.push(origins);
    }
    final outers:Array<Int> = [];
    final holes:Array<Int> = [];
    for (i in 0...loops.length) {
      var area = 0.0;
      for (segment in loops[i]) area += segment.area();
      if (area > 1e-12) outers.push(i);
      else if (area < -1e-12) holes.push(i);
      else throw SheetDiagnosis("sheet.cut-boundary", "Cut boundary encloses zero area");
    }
    final owners:Map<Int, Int> = [];
    for (hole in holes) {
      var selected = -1;
      var selectedArea = Math.POSITIVE_INFINITY;
      for (outer in outers) {
        if (OutlineGeometry.contains(loops[outer], loops[hole][0].start)) {
          var area = 0.0;
          for (segment in loops[outer]) area += segment.area();
          if (area < selectedArea) {
            selected = outer;
            selectedArea = area;
          }
        }
      }
      if (selected < 0) throw SheetDiagnosis("sheet.cut-boundary", "Boolean hole has no containing outer region");
      owners.set(hole, selected);
    }
    final result:Array<WallOutline> = [];
    for (outer in outers) {
      final nested:Array<Array<Segment>> = [];
      final names = [ids[outer]];
      final origins = [roles[outer]];
      for (hole in holes) {
        if (owners.get(hole) == outer) {
          nested.push(loops[hole]);
          names.push(ids[hole]);
          origins.push(roles[hole]);
        }
      }
      result.push(WallOutline(loops[outer], nested, names, origins));
    }
    return result;
  }

  static function collect(outline:WallOutline,
      others:Array<WallOutline>,
      reverse:Bool,
      owner:String,
      result:Array<OutlinePiece>,
      mode:OutlineMode,
      origin:BoundaryOrigin):Void {
    final boundaries = outline.loops();
    for (i in 0...boundaries.length) {
      for (j in 0...boundaries[i].length) {
        final segment = boundaries[i][j];
        final parameters = [0.0, 1.0];
        for (other in others) {
          for (loop in other.loops()) {
            for (edge in loop) {
              for (point in OutlineGeometry.intersections(segment,
                edge)) {
                final value = segment.fractionAt(point);
                if (value > 1e-10 && value < 1 - 1e-10) parameters.push(value);
              }
            }
          }
        }
        parameters.sort(function(a:Float, b:Float):Int {
          return if (a < b) -1 else if (a > b) 1 else 0;
        });
        final unique:Array<Float> = [];
        for (value in parameters) {
          if (unique.length == 0 || value - unique[unique.length - 1] > 1e-10) unique.push(value);
        }
        final retained:Array<Segment> = [];
        for (k in 0...(unique.length - 1)) {
          final piece = slice(segment, unique[k], unique[k + 1]);
          final midpoint = piece.point(0.5);
          // Check both sides to handle coincident boundaries without keeping duplicate edges.
          final tangent = direction(piece);
          final distance = Math.min(1e-6, piece.length() * 1e-4);
          final left = Vec2(midpoint.x - tangent.y * distance, midpoint.y + tangent.x * distance);
          final right = Vec2(midpoint.x + tangent.y * distance, midpoint.y - tangent.x * distance);
          final leftMaterial = if (mode == Union) outline.contains(left) || containsAny(others,
            left) else if (mode == Intersection) outline.contains(left) && containsAny(others,
            left) else if (reverse) containsAny(others,
            left) && !outline.contains(left) else outline.contains(left) && !containsAny(others,
            left);
          final rightMaterial = if (mode == Union) outline.contains(right) || containsAny(others,
            right) else if (mode == Intersection) outline.contains(right) && containsAny(others,
            right) else if (reverse) containsAny(others,
            right) && !outline.contains(right) else outline.contains(right) && !containsAny(others,
            right);
          if (leftMaterial == rightMaterial) continue;
          append(retained, leftMaterial ? piece : reversed(piece));
        }
        var identity = outline.identity(i, j);
        if (reverse && mode != Union) identity = "cut:" + owner.byteLength() + ":" + owner + ":" + identity;
        for (retainedPiece in retained) {
          for (piece in uncovered(retainedPiece, result)) {
            final name = (retained.length == 1 && same(piece,
              retainedPiece))
              ? identity : "fragment:" + identity.byteLength() + ":" + identity + ":cut:" + endpointKey(segment,
              others,
              piece.start) + ":" + endpointKey(segment,
              others,
              piece.end);
            result.push(OutlinePiece(piece, name, reverse && mode != Union ? origin : outline.origin(i, j)));
          }
        }
      }
    }
  }
  /** Joined fragments can partly cover an already retained coincident boundary. Keep each interval once. */
  static function uncovered(source:Segment, existing:Array<OutlinePiece>):Array<Segment> {
    var remaining = [source];
    for (record in existing) {
      final boundary = record.segment;
      if (!coincident(source, boundary)) continue;
      final next:Array<Segment> = [];
      for (piece in remaining) {
        final parameters = [0.0, 1.0];
        for (point in OutlineGeometry.intersections(piece, boundary)) {
          final fraction = piece.fractionAt(point);
          if (fraction > 1e-10 && fraction < 1 - 1e-10) parameters.push(fraction);
        }
        parameters.sort(function(a:Float, b:Float):Int return if (a < b) -1 else if (a > b) 1 else 0);
        final unique:Array<Float> = [];
        for (fraction in parameters) {
          if (unique.length == 0
            || fraction - unique[unique.length - 1] > 1e-10) {
            unique.push(fraction);
          }
        }
        for (i in 0...(unique.length - 1)) {
          final part = slice(piece, unique[i], unique[i + 1]);
          final midpoint = part.point(0.5);
          var covered = false;
          for (point in OutlineGeometry.intersections(part,
            boundary)) {
            if (point.distanceTo(midpoint) <= EPS) covered = true;
          }
          if (!covered) append(next, part);
        }
      }
      remaining = next;
    }
    return remaining;
  }
  static function coincident(a:Segment, b:Segment):Bool {
    if (a.isLine() != b.isLine()) return false;
    if (!a.isLine()) return a.arcCenter().distanceTo(b.arcCenter()) <= EPS && Math.abs(a.radius - b.radius) <= EPS;
    final dx = (a.end.x - a.start.x) / a.length();
    final dy = (a.end.y - a.start.y) / a.length();
    return Math.abs(dx * (b.start.y - a.start.y) - dy * (b.start.x - a.start.x)) <= EPS
      && Math.abs(dx * (b.end.y - a.start.y) - dy * (b.end.x - a.start.x)) <= EPS;
  }
  static function containsAny(outlines:Array<WallOutline>, point:Vec2):Bool {
    for (outline in outlines) {
      if (outline.contains(point)) return true;
    }
    return false;
  }
  static function endpointKey(segment:Segment, others:Array<WallOutline>, point:Vec2):String {
    if (point.distanceTo(segment.start) <= EPS) return "start";
    if (point.distanceTo(segment.end) <= EPS) return "end";
    final keys:Array<String> = [];
    for (other in others) {
      final loops = other.loops();
      for (i in 0...loops.length) {
        for (j in 0...loops[i].length) {
          final edge = loops[i][j];
          var touches = false;
          for (intersection in OutlineGeometry.intersections(segment,
            edge)) {
            if (intersection.distanceTo(point) <= EPS) touches = true;
          }
          if (touches) {
            final identity = other.identity(i, j);
            keys.push(identity.byteLength() + ":" + identity + ":" + branch(segment, edge, point));
          }
        }
      }
    }
    if (keys.length == 0) {
      throw SheetDiagnosis("sheet.cut-boundary",
        "Cut fragment endpoint has no authored intersection");
    }
    keys.sort(function(a:String, b:String):Int {
      return std.Comparison.compare(a, b);
    });
    return keys.join("|");
  }
  /** Infinite-curve branches do not renumber when another intersection leaves the finite segment. */
  static function branch(a:Segment, b:Segment, point:Vec2):String {
    if (a.isLine() && b.isLine()) return "line";
    var sign:Float;
    if (a.isLine() || b.isLine()) {
      final line = a.isLine() ? a : b;
      final circle = a.isLine() ? b : a;
      final center = circle.arcCenter();
      sign = (point.x - center.x) * (line.end.x - line.start.x) + (point.y - center.y) * (line.end.y - line.start.y);
    } else {
      final ca = a.arcCenter();
      final cb = b.arcCenter();
      sign = (cb.x - ca.x) * (point.y - ca.y) - (cb.y - ca.y) * (point.x - ca.x);
    }
    return if (Math.abs(sign) <= EPS) "tangent" else if (sign < 0) "negative" else "positive";
  }
  static function append(pieces:Array<Segment>, piece:Segment):Void {
    if (pieces.length == 0) {
      pieces.push(piece);
      return;
    }
    final previous = pieces[pieces.length - 1];
    if (previous.end.distanceTo(piece.start) <= EPS) pieces[pieces.length - 1] = joined(previous, piece);
    else if (piece.end.distanceTo(previous.start) <= EPS) pieces[pieces.length - 1] = joined(piece, previous);
    else pieces.push(piece);
  }
  static function joined(a:Segment, b:Segment):Segment {
    return a.isLine() ? Segment.line(a.start, b.end) : Segment.arc(a.arcCenter(),
      a.radius,
      a.startAngle,
      Math.max(-2 * Math.PI, Math.min(2 * Math.PI, a.sweep + b.sweep)));
  }
  static function same(a:Segment, b:Segment):Bool {
    return a.start.distanceTo(b.start) <= EPS
      && a.end.distanceTo(b.end) <= EPS && a.point(0.5).distanceTo(b.point(0.5)) <= EPS;
  }
  static function direction(segment:Segment):Vec2 {
    if (segment.isLine()) {
      return Vec2((segment.end.x - segment.start.x) / segment.length(),
        (segment.end.y - segment.start.y) / segment.length());
    }
    final angle = segment.startAngle + segment.sweep / 2;
    final sign = segment.sweep > 0 ? 1 : -1;
    return Vec2(-Math.sin(angle) * sign, Math.cos(angle) * sign);
  }
  static function slice(segment:Segment, start:Float, end:Float):Segment {
    return segment.isLine() ? Segment.line(segment.point(start), segment.point(end)) : Segment.arc(segment.arcCenter(),
      segment.radius,
      segment.startAngle + segment.sweep * start,
      segment.sweep * (end - start));
  }
  static function reversed(segment:Segment):Segment {
    return segment.isLine() ? Segment.line(segment.end, segment.start) : Segment.arc(segment.arcCenter(),
      segment.radius,
      segment.startAngle + segment.sweep,
      -segment.sweep);
  }
}

private class OutlinePiece {
  public function new(public final segment:Segment, public final identity:String, public final origin:BoundaryOrigin) {}
}

/** Operation choice is transient geometry policy, never saved feature state. */
private enum OutlineMode {
  Difference;
  Intersection;
  Union;
}

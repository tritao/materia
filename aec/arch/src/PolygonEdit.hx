package materia.arch;

import materia.bim.core.PolygonRoom;
import materia.bim.core.PolygonRoom.Corner;

private class Vertex {
  public final ids:Array<String> = [];
  public var x:Float;
  public var y:Float;
  public function new(public final p:Corner) {
    x = p.x;
    y = p.y;
  }
}

private typedef Point2 = {
  final x:Float;
  final y:Float;
}

private typedef Edge = {a:Vertex, b:Vertex}
private class Link {
  public function new(public final edge:Edge, public final v:Vertex, public var t:Float) {}
}
private typedef WallLock = {id:String, prev:Vertex, pivot:Vertex, end:Vertex, radians:Float, length:Float}

/** Infer attachments from the original centrelines, including spans whose
    physical wall belongs to a different room. Commit all coordinates together. */
internal class PolygonEdit {
  static function fraction(e:Edge, p:Vertex):Float return projection(e, p.p.x, p.p.y);

  static function projection(e:Edge, px:Float, py:Float):Float {
    final x = e.b.p.x - e.a.p.x;
    final y = e.b.p.y - e.a.p.y;
    final u = px - e.a.p.x;
    final v = py - e.a.p.y;
    if (Math.abs(x * v - y * u) > 0.0001 * Math.sqrt(x * x + y * y)) return Math.NaN;
    return (u * x + v * y) / (x * x + y * y);
  }

  static function inside(e:Edge, p:Vertex):Bool {
    final t = fraction(e, p);
    return t > 0 && t < 1;
  }

  // Partially overlapping runs can each contain an endpoint of the other.
  // Merge only positive overlaps, leaving end-to-end joints free to rotate.
  static function addRun(runs:Array<Edge>, e:Edge):Void {
    var i = 0;
    while (i < runs.length) {
      final r = runs[i];
      final u = fraction(e, r.a);
      final v = fraction(e, r.b);
      if (!u.isFinite() || !v.isFinite() || Math.max(u, v) <= 0 || Math.min(u, v) >= 1) {
        i++;
        continue;
      }
      final first = u < v ? r.a : r.b;
      final last = u < v ? r.b : r.a;
      e = {a: Math.min(u, v) < 0 ? first : e.a, b: Math.max(u, v) > 1 ? last : e.b};
      runs.splice(i, 1);
      i = 0;
    }
    runs.push(e);
  }

  public static function move(plan:Plan, rooms:Array<PolygonRoom>, id:String, axis:String, mm:Float,
      y:Float = 0):Result<Plan, String> {
    for (v in [mm, y]) {
      if (!v.isFinite() || v < -2147483648.0 || v > 2147483647.0
        || Math.abs(v - Math.round(v)) > 0.000001) {
        return Err('Corner #$id must stay on the whole-millimetre grid');
      }
    }
    return solve(plan, rooms, id, axis, mm, null, y);
  }

  public static function rotate(plan:Plan, rooms:Array<PolygonRoom>, angle:PolygonAngle,
      degrees:Float):Result<Plan, String>
    return solve(plan, rooms, angle.wall.end.id, "angle", degrees, angle);

  public static function resize(plan:Plan, rooms:Array<PolygonRoom>, angle:PolygonAngle, mm:Float):Result<Plan, String>
    return solve(plan, rooms, angle.wall.end.id, "length", mm, angle);

  static function solve(plan:Plan, rooms:Array<PolygonRoom>, id:String, axis:String, mm:Float, angle:Null<PolygonAngle>,
      dragY:Float = 0):Result<Plan, String> {
    final vertices:Map<String, Vertex> = [];
    final runs:Array<Edge> = [];
    final locks:Array<WallLock> = [];
    var selected:Null<Vertex> = null;
    for (room in rooms) {
      final ring:Array<Vertex> = [];
      for (p in room.corners) {
        final key = p.x + "," + p.y;
        var v = vertices.get(key);
        if (v == null) {
          v = Vertex(p);
          vertices.set(key, v);
        }
        v.ids.push(p.id);
        ring.push(v);
        if (p.id == id) selected = v;
      }
      final sign = PolygonRoom.area(room.corners) > 0 ? -1 : 1;
      for (i in 0...ring.length) {
        final next = ring[(i + 1) % ring.length];
        addRun(runs, {a: ring[i], b: next});
        final key = room.corners[i].id;
        final degrees = plan.angleLock(key);
        final length = plan.lengthLock(key);
        if (degrees != 0 || length != 0) {
          locks.push({
            id: key,
            length: length,
            prev: ring[(i + ring.length - 1) % ring.length],
            pivot: ring[i],
            end: next,
            radians: sign * degrees * Math.PI / 180
          });
        }
      }
    }
    if (selected == null) return Err('Unknown corner #$id');
    final target = selected;
    // For an angle or length, propagate a unit displacement to obtain each junction's
    // share of the final movement before choosing a whole-mm endpoint.
    var host:Null<Edge> = null;
    if (angle != null) {
      for (v in vertices) {
        v.x = v == target ? 1 : 0;
        v.y = 0;
      }
    } else if (axis == "drag") {
      target.x = mm;
      target.y = dragY;
    } else if (axis == "x") target.x = mm;
    else target.y = mm;
    final links:Array<Link> = [];
    for (e in runs) {
      for (v in vertices) {
        if (inside(e, v)) {
          var t = fraction(e, v);
          if (v == target && angle != null) {
            host = e;
            continue;
          }
          if (v == target && axis == "drag") {
            final dx = e.b.x - e.a.x;
            final dy = e.b.y - e.a.y;
            final link = Link(e, v, t);
            try slide(link, ((mm - e.a.x) * dx + (dragY - e.a.y) * dy) / (dx * dx + dy * dy),
              'Keep junction #$id between the wall endpoints');
            links.push(link);
            continue;
          }
          if (v == target) {
            final a = axis == "x" ? e.a.x : e.a.y;
            final b = axis == "x" ? e.b.x : e.b.y;
            if (a == b && mm != a) return Err('Keep junction #$id on its wall or edit the wall endpoints');
            if (a != b) t = (mm - a) / (b - a);
            if (t <= 0 || t >= 1) return Err('Keep junction #$id between the wall endpoints');
          }
          links.push(Link(e, v, t));
        }
      }
    }
    // A branch can itself carry another junction. Revisit downstream
    // positions until stable, with a bound for cyclic or competing hosts.
    for (pass in 0...links.length + 1) {
      var changed = false;
      for (link in links) {
        final a = link.edge.a;
        final b = link.edge.b;
        final v = link.v;
        final x = a.x + (b.x - a.x) * link.t;
        final y = a.y + (b.y - a.y) * link.t;
        if (Math.abs(x - v.x) < 0.000001 && Math.abs(y - v.y) < 0.000001) continue;
        v.x = x;
        v.y = y;
        changed = true;
      }
      if (!changed) break;
      if (pass == links.length) return Err('Conflicting wall attachments at #$id');
    }
    if (angle != null) try position(angle, mm, axis == "length", plan.lengthLock(angle.wall.start.id), host, vertices);
    if (locks.length > 0) try follow(locks, links, target, axis);
    final edits:Array<{field:std.document.Field, value:std.expression.Value}> = [];
    for (v in vertices) {
      for (name in ["x", "y"]) {
        final value = name == "x" ? v.x : v.y;
        if (Math.abs(value - (name == "x" ? v.p.x : v.p.y)) < 0.000001) continue;
        if (Math.abs(value - Math.round(value)) > 0.000001)
          return Err('Junction #${v.p.id} must stay on the whole-millimetre grid');
        for (key in v.ids) {
          final field = plan.binding.document.byId(key)?.field(name);
          if (field == null) return Err('Missing corner #$key.$name');
          edits.push({field: field, value: Number(Math.round(value), "length")});
        }
      }
    }
    return plan.edited(try plan.binding.edit(edits));
  }

  // The host's integer points lie at multiples of 1/gcd(dx,dy).
  static function slide(link:Link, t:Float, conflict:String):Result<Void, String> {
    final a = link.edge.a;
    final b = link.edge.b;
    final x = b.x - a.x;
    final y = b.y - a.y;
    var n = Math.abs(Math.round(x));
    var m = Math.abs(Math.round(y));
    while (m > 0) {
      final rest = n % m;
      n = m;
      m = rest;
    }
    if (n < 2 || t <= 0 || t >= 1) return Err(conflict);
    link.t = Math.fround(t * n) / n;
    if (link.t <= 0 || link.t >= 1) return Err(conflict);
    link.v.x = a.x + x * link.t;
    link.v.y = a.y + y * link.t;
    return Ok();
  }

  static function intersection(center:Point2, origin:Point2, delta:Point2, length:Float,
      old:Float):Result<Float, String> {
    final squared = delta.x * delta.x + delta.y * delta.y;
    if (squared == 0) return Err("The host wall has collapsed");
    final foot = ((center.x - origin.x) * delta.x + (center.y - origin.y) * delta.y) / squared;
    final x = origin.x + foot * delta.x - center.x;
    final y = origin.y + foot * delta.y - center.y;
    final gap = length * length - x * x - y * y;
    if (gap < -0.000001) return Err("The requested length cannot reach the adjoining wall");
    final offset = Math.sqrt(Math.max(0, gap) / squared);
    var chosen = -1.0;
    for (t in [foot - offset, foot + offset]) {
      if (t > 0 && t < 1
        && (chosen < 0 || Math.abs(t - old) < Math.abs(chosen - old))) {
        chosen = t;
      }
    }
    if (chosen < 0) return Err("The requested length puts the junction beyond its host");
    return Ok(chosen);
  }

  static function keepLength(lock:WallLock, target:Vertex, axis:String, host:Null<Link>, ux:Float,
      uy:Float):Result<Void, String> {
    final a = lock.pivot;
    final b = lock.end;
    final length = lock.length;
    final conflict = 'Edit conflicts with the locked length at #${lock.id}';
    if (b == target) {
      if (axis == "drag" && host == null && lock.radians == 0) {
        final dx = b.x - a.x;
        final dy = b.y - a.y;
        final radius = Math.sqrt(dx * dx + dy * dy);
        if (radius == 0) return Err(conflict);
        final x = dx * length / radius;
        final y = dy * length / radius;
        // The closest rounded pair can fall outside the locked length's rounding band.
        var best = 9.0;
        for (i in -2...3) {
          for (j in -2...3) {
            final u = Math.round(x) + 1.0 * i;
            final v = Math.round(y) + 1.0 * j;
            final d = (u - x) * (u - x) + (v - y) * (v - y);
            if (d >= best || Math.round(Math.sqrt(u * u + v * v)) != length) continue;
            best = d;
            b.x = a.x + u;
            b.y = a.y + v;
          }
        }
        if (best == 9) return Err(conflict);
        return Ok();
      }
      if (host != null || lock.radians != 0 || (axis != "x" && axis != "y")) return Err(conflict);
      // Fix the edited coordinate and take the nearer point on the circle.
      final offset = axis == "x" ? b.x - a.x : b.y - a.y;
      final gap = length * length - offset * offset;
      if (gap < 0) return Err(conflict);
      final distance = Math.sqrt(gap);
      if (axis == "x") b.y = Math.round(a.y + (b.y < a.y ? -distance : distance));
      else b.x = Math.round(a.x + (b.x < a.x ? -distance : distance));
    } else if (host != null) {
      final p = host.edge.a;
      final q = host.edge.b;
      final t = try intersection({x: a.x, y: a.y}, {x: p.x, y: p.y}, {x: q.x - p.x, y: q.y - p.y}, length, host.t);
      try slide(host, t, conflict);
    } else if (lock.radians != 0) {
      b.x = Math.round(a.x + length * ux);
      b.y = Math.round(a.y + length * uy);
    } else {
      // Translate the original vector exactly, including diagonal grid offsets.
      b.x = a.x + (b.p.x - a.p.x);
      b.y = a.y + (b.p.y - a.p.y);
    }
    return Ok();
  }

  // Locks drive the outgoing endpoint. Keep a directly edited coordinate,
  // otherwise retain the original length or intersect the endpoint's host.
  static function follow(locks:Array<WallLock>, links:Array<Link>, target:Vertex, axis:String):Result<Void, String> {
    final limit = locks.length + links.length + 1;
    for (_ in 0...limit) {
      var changed = false;
      for (lock in locks) {
        final p = lock.prev;
        final a = lock.pivot;
        final b = lock.end;
        final direction = Math.atan2(p.y - a.y, p.x - a.x) + lock.radians;
        final ux = Math.cos(direction);
        final uy = Math.sin(direction);
        final dx = b.x - a.x;
        final dy = b.y - a.y;
        final angleOK = lock.radians == 0
          || Math.abs(Math.atan2(ux * dy - uy * dx, ux * dx + uy * dy)) <= Math.PI / 3600;
        final lengthOK = lock.length == 0 || Math.round(Math.sqrt(dx * dx + dy * dy)) == lock.length;
        if (angleOK && lengthOK) continue;
        final conflict = 'Edit conflicts with the locked dimension at #${lock.id}';
        final host = links.find(link -> link.v == b);
        if (lock.length > 0) {
          try keepLength(lock, target, axis, host, ux, uy);
          changed = true;
          continue;
        }
        var length = 0.0;
        if (b == target && axis == "drag" && host == null) {
          length = dx * ux + dy * uy;
        } else if (b == target) {
          if (axis == "angle" || axis == "length" || host != null) return Err(conflict);
          final component = axis == "x" ? ux : uy;
          if (Math.abs(component) < 0.000001) return Err(conflict);
          length = (axis == "x" ? dx : dy) / component;
        } else if (host != null) {
          final start = host.edge.a;
          final end = host.edge.b;
          final x = end.x - start.x;
          final y = end.y - start.y;
          final det = ux * y - uy * x;
          if (Math.abs(det) < 0.000001) return Err(conflict);
          length = ((start.x - a.x) * y - (start.y - a.y) * x) / det;
          final t = ((a.x - start.x) * uy - (a.y - start.y) * ux) / (-det);
          if (length <= 0) return Err(conflict);
          try slide(host, t, conflict);
          changed = true;
          continue;
        } else {
          final x = b.p.x - a.p.x;
          final y = b.p.y - a.p.y;
          length = Math.sqrt(x * x + y * y);
        }
        final x = a.x + length * ux;
        final y = a.y + length * uy;
        if (length <= 0 || Math.abs(x) > 2147483647 || Math.abs(y) > 2147483647) return Err(conflict);
        b.x = Math.round(x);
        b.y = Math.round(y);
        changed = true;
      }
      for (link in links) {
        final a = link.edge.a;
        final b = link.edge.b;
        final v = link.v;
        final x = a.x + (b.x - a.x) * link.t;
        final y = a.y + (b.y - a.y) * link.t;
        if (Math.abs(v.x - x) < 0.000001 && Math.abs(v.y - y) < 0.000001) continue;
        v.x = x;
        v.y = y;
        changed = true;
      }
      if (!changed) return Ok();
    }
    return Err("The dimension locks and junctions conflict");
  }

  static function position(angle:PolygonAngle, value:Float, resize:Bool, locked:Float, host:Null<Edge>,
      vertices:Map<String, Vertex>):Result<Void, String> {
    final w = angle.wall;
    final a = w.start;
    final b = w.end;
    final direction = angle.direction(resize ? angle.degrees : value);
    var ux = Math.cos(direction);
    var uy = Math.sin(direction);
    var length = if (resize) value else if (locked > 0) locked else w.length();
    if (host != null && resize) {
      // Intersect the length circle with the host segment. Prefer the
      // intersection closest to the old junction when there are two.
      final p = host.a.p;
      final q = host.b.p;
      final dx = q.x - p.x;
      final dy = q.y - p.y;
      final chosen = try intersection({x: a.x, y: a.y}, {x: p.x, y: p.y}, {x: dx, y: dy}, length,
        projection(host, b.x, b.y));
      ux = (p.x + chosen * dx - a.x) / length;
      uy = (p.y + chosen * dy - a.y) / length;
    } else if (host != null) {
      // A branch must terminate on its host. The intersection sets its length.
      final p = host.a.p;
      final q = host.b.p;
      final dx = q.x - p.x;
      final dy = q.y - p.y;
      final det = ux * dy - uy * dx;
      if (Math.abs(det) < 0.000001) return Err("The wall would be parallel to its host");
      length = ((p.x - a.x) * dy - (p.y - a.y) * dx) / det;
      if (length <= 0) return Err("The wall would point away from its host");
    }
    final x = a.x + length * ux;
    final y = a.y + length * uy;
    if (Math.abs(x) > 2147483647 || Math.abs(y) > 2147483647) return Err("Wall endpoint is out of range");
    // Search a 5 mm neighbourhood for the nearest endpoint that also puts
    // every attached corner on the grid. Never move a branch off its host.
    var best = 25.000001;
    var mx = 0.0;
    var my = 0.0;
    for (i in -5...6) {
      for (j in -5...6) {
        final u = Math.round(x) + 1.0 * i;
        final v = Math.round(y) + 1.0 * j;
        final d = (u - x) * (u - x) + (v - y) * (v - y);
        if (d >= best || Math.abs(u) > 2147483647 || Math.abs(v) > 2147483647) continue;
        final dx = u - a.x;
        final dy = v - a.y;
        if ((resize || locked > 0)
          && Math.round(Math.sqrt(dx * dx + dy * dy)) != Math.round(resize ? value : locked)) {
          continue;
        }
        if (Math.abs(Math.atan2(ux * dy - uy * dx, ux * dx + uy * dy)) >= Math.PI / 3600) continue;
        if (host != null) {
          final t = projection(host, u, v);
          if (!(t > 0 && t < 1)) continue;
        }
        var valid = true;
        for (point in vertices) {
          final weight = point.x;
          final ox = weight * (u - b.x);
          final oy = weight * (v - b.y);
          if (Math.abs(ox - Math.round(ox)) > 0.000001 || Math.abs(oy - Math.round(oy)) > 0.000001) {
            valid = false;
            break;
          }
        }
        if (valid) {
          best = d;
          mx = u - b.x;
          my = v - b.y;
        }
      }
    }
    if (best > 25) {
      return Err(resize ? "No whole-millimetre endpoint keeps this length and its junctions"
        : "No whole-millimetre endpoint keeps this angle and its junctions");
    }
    for (point in vertices) {
      final weight = point.x;
      point.x = point.p.x + weight * mx;
      point.y = point.p.y + weight * my;
    }
    return Ok();
  }
}

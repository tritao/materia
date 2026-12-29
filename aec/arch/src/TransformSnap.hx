package materia.arch;

import materia.arch.PlanTransform.PlanPoint;
import materia.bim.core.Storey;

private typedef Anchor = {x:Float, y:Float, middle:Bool, ?junction:Bool}
private typedef Slope = {a:PlanPoint, dx:Float, dy:Float, steps:Float}

struct TransformOffset {
  public final dx:Int;
  public final dy:Int;
  public final guideX:Null<PlanPoint> = null;
  public final guideY:Null<PlanPoint> = null;
  public final label:String = "";
}

/** Cache the mirrored picking geometry at press time. Resolve the whole
    selection to one translation, never round the parts separately. */
class TransformSnap {
  final moving:Array<Anchor> = [];
  final fixed:Array<Anchor> = [];
  final slopes:Array<Slope> = [];
  public private(set) var openingAxis = "";

  public function new(level:Storey, ids:Array<String>, copy:Bool, mirror:String, turns:Int = 0, alignment:String = "",
      ?arrayPlan:Plan) {
    final group = PlanTransform(level, ids, 0, 0, copy, mirror, {
      turns: turns,
      alignment: alignment,
      total: arrayPlan == null ? 0 : 2,
      plan: arrayPlan
    });
    if (arrayPlan != null && ids.length == 1) {
      for (wall in level.walls) {
        if (wall.openings.exists(o -> o.id == ids[0])) openingAxis = wall.vertical ? "Y" : "X";
      }
    }
    function collect(path:Array<PlanPoint>, targets:Array<Anchor>, stationary:Bool):Void {
      for (p in path) targets.push({x: p.x, y: p.y, middle: false});
      for (i in 0...(path.length == 2 ? 1 : path.length)) {
        final a = path[i];
        final b = path[(i + 1) % path.length];
        final dx = b.x - a.x;
        final dy = b.y - a.y;
        if (dx % 2 == 0 && dy % 2 == 0) targets.push({x: a.x + dx / 2, y: a.y + dy / 2, middle: true});
        if (!stationary || dx == 0 || dy == 0) continue;
        var n = Math.abs(dx);
        var m = Math.abs(dy);
        while (m > 0) {
          final rest = n % m;
          n = m;
          m = rest;
        }
        if (n > 1) slopes.push({a: a, dx: dx, dy: dy, steps: n});
      }
    }
    for (i in 0...group.paths.length) collect([for (p in group.paths[i]) group.pathPoint(i, p)], moving, false);
    // When copying, the originals remain valid alignment references.
    final walls = level.walls.filter(w -> w.independent() && (copy || !ids.contains(w.id)));
    for (h in walls) {
      if (!h.vertical) {
        for (v in walls) {
          if (v.vertical) {
            final cross = ObjectSnap.junction(h, v);
            if (cross != null) fixed.push({x: cross.x * 1.0, y: cross.y * 1.0, middle: false, junction: true});
          }
        }
      }
    }
    PlanTransform.outlines(level, id -> copy || !ids.contains(id), (_, path) -> collect(path, fixed, true));
  }

  public function pick(dx:Float, dy:Float, scale:Float, snap:Bool, axis:String = "",
      ?guides:Array<PlanGuide>):TransformOffset {
    if (axis != "") {
      final horizontal = axis == "X";
      final raw = horizontal ? dx : dy;
      var delta = snap ? Math.round(raw / 100) * 100 : Math.round(raw);
      var best = 8 / scale;
      var guide:Null<PlanPoint> = null;
      if (snap) {
        for (p in moving) {
          for (q in fixed) {
            final offset = horizontal ? q.x - p.x : q.y - p.y;
            final distance = Math.abs(offset - raw);
            if (distance > best) continue;
            best = distance;
            delta = Math.round(offset);
            guide = q;
          }
        }
      }
      if (snap && guides != null) {
        for (p in moving) {
          final line = PlanGuide.nearest(guides, p.x + dx, p.y + dy, best, horizontal);
          if (line == null) continue;
          final amount = line.at - (horizontal ? p.x : p.y);
          best = Math.abs(amount - raw);
          delta = Math.round(amount);
          guide = {x: p.x + (horizontal ? delta : 0), y: p.y + (horizontal ? 0 : delta)};
        }
      }
      return TransformOffset(horizontal ? delta : 0, horizontal ? 0 : delta,
        horizontal ? guide : null, horizontal ? null : guide, axis + " locked");
    }
    if (!snap) return TransformOffset(Math.round(dx), Math.round(dy));
    final radius = 8 / scale;
    var u = Math.round(dx / 100) * 100;
    var v = Math.round(dy / 100) * 100;
    var gx:Null<Anchor> = null;
    var gy:Null<Anchor> = null;
    var bestX = radius;
    var bestY = radius;
    var acrossX = Math.POSITIVE_INFINITY;
    var acrossY = Math.POSITIVE_INFINITY;
    var point:Null<TransformOffset> = null;
    var distance = radius * radius;
    for (p in moving) {
      final x = p.x + dx;
      final y = p.y + dy;
      for (q in fixed) {
        final a = Math.abs(q.x - x);
        final b = Math.abs(q.y - y);
        if (a > radius && b > radius) continue;
        if (a < bestX || (a == bestX && b < acrossX)) {
          bestX = a;
          acrossX = b;
          gx = q;
          u = Math.round(q.x - p.x);
        }
        if (b < bestY || (b == bestY && a < acrossY)) {
          bestY = b;
          acrossY = a;
          gy = q;
          v = Math.round(q.y - p.y);
        }
        final d = a * a + b * b;
        if (d <= distance && (point == null || d < distance)) {
          distance = d;
          point = TransformOffset(Math.round(q.x - p.x), Math.round(q.y - p.y), q, q,
            if (q.junction == true) "Intersection" else if (p.middle || q.middle) "Midpoint" else "Endpoint");
        }
      }
    }
    if (point != null) return point;
    if (guides != null) {
      for (p in moving) {
        final x = p.x + dx;
        final y = p.y + dy;
        final a = PlanGuide.nearest(guides, x, y, bestX, true);
        final b = PlanGuide.nearest(guides, x, y, bestY, false);
        if (a != null) {
          bestX = Math.abs(x - a.at);
          u = Math.round(a.at - p.x);
          gx = {x: a.at * 1.0, y: y, middle: false};
        }
        if (b != null) {
          bestY = Math.abs(y - b.at);
          v = Math.round(b.at - p.y);
          gy = {x: x, y: b.at * 1.0, middle: false};
        }
      }
    }
    // A diagonal must capture both axes at once to remain exactly on its line.
    for (p in moving) {
      for (edge in slopes) {
        final x = p.x + dx;
        final y = p.y + dy;
        final t = ((x - edge.a.x) * edge.dx + (y - edge.a.y) * edge.dy) / (edge.dx * edge.dx + edge.dy * edge.dy);
        final k = Math.fround(t * edge.steps);
        if (k <= 0 || k >= edge.steps) continue;
        final a = edge.a.x + k * (edge.dx / edge.steps);
        final b = edge.a.y + k * (edge.dy / edge.steps);
        final d = (a - x) * (a - x) + (b - y) * (b - y);
        if (d > distance) continue;
        distance = d;
        final q = {x: a, y: b};
        point = TransformOffset(Math.round(a - p.x), Math.round(b - p.y), q, q, "Wall");
      }
    }
    return point ?? TransformOffset(u, v, gx, gy, gx == null && gy == null ? "Grid" : "Align");
  }
}

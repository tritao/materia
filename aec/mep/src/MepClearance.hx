package materia.mep;

import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.arch.ServiceReview.ServiceClash;
import materia.bim.core.OrientedBox as Box;
import materia.mep.MepRouter.GirderClearance;
import materia.mep.MepRouter.Pt3;
import materia.mep.MepRouter.RoutingObstacle;
import materia.mep.MepRouter.SlopeViolation;

/** Clash, slope and clearance screening of routed runs. */
internal class MepClearance {
  internal static function auditClashes(router:MepRouter):Array<ServiceClash> {
    final result:Array<ServiceClash> = [];
    final allSegments:Array<ServiceSegment> = [];
    for (r in router.runs) {
      for (s in r.toServiceSegments()) allSegments.push(s);
    }

    for (i in 0...allSegments.length) {
      final s = allSegments[i];
      final radius = s.diameter / 2.0;
      for (obs in router.obstacles) {
        if (!nearSegment({x: s.a.x, y: s.a.y, z: s.a.z}, {x: s.b.x, y: s.b.y, z: s.b.z}, radius, obs)) continue;
        if (obs.role == "service-box" && ownsServiceBox(router, obs.id, s)) continue;
        final gap = segmentBoxDistance(s.a.x, s.a.y, s.a.z, s.b.x, s.b.y, s.b.z, obs.box) - radius;
        final overlap = (-gap).roundTo(3);
        if (overlap > 0.001) result.push(ServiceClash(s.id, s.index, obs.id, overlap));
      }
      for (j in i + 1...allSegments.length) {
        final o = allSegments[j];
        if (segmentsJoined(s, o)) continue;
        final gap = segmentToSegmentDistance(s, o) - radius - o.diameter / 2.0;
        final overlap = (-gap).roundTo(3);
        if (overlap > 0.001) result.push(ServiceClash(s.id, s.index, o.id, overlap));
      }
    }
    return result;
  }

  internal static function auditSlopes(router:MepRouter):Array<SlopeViolation> {
    final violations:Array<SlopeViolation> = [];
    for (r in router.runs) {
      final isGravity = r.system == "waste" || r.system == "condensate" || r.system == "rain";
      final minSlope = router.requiredSlopeByRun.get(r.id) ?? (if (isGravity) 1.0 else 0.0);
      if (!isGravity && minSlope <= 0) continue;
      for (i in 1...r.points.length) {
        final a = r.points[i - 1];
        final b = r.points[i];
        final dz = a.z - b.z;
        final horiz = Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
        if (dz <= 0) {
          violations.push(SlopeViolation(r.id, i, horiz > 1e-3 ? (dz / horiz) * 100.0 : -100.0, minSlope,
            'Segment $i on #${r.id} does not descend (${a.z}mm -> ${b.z}mm)'));
        } else if (horiz > 1e-3) {
          final slope = (dz / horiz) * 100.0;
          if (slope < minSlope - 1e-4) {
            violations.push(SlopeViolation(r.id, i, slope.roundTo(2), minSlope,
              'Segment $i on #${r.id} slope ${slope.roundTo(2)}% is below minimum ${minSlope}%'));
          }
        }
      }
    }
    return violations;
  }

  internal static function auditGirderClearances(router:MepRouter):Array<GirderClearance> {
    final result:Array<GirderClearance> = [];
    if (router.girderObstacles.length == 0) return result;
    for (r in router.runs) {
      final req = router.requiredClearanceByRun.get(r.id) ?? MepRouter.DEFAULT_GIRDER_CLEARANCE;
      final radius = r.diameterMm / 2.0;
      for (g in router.girderObstacles) {
        var minGap = Math.POSITIVE_INFINITY;
        var nearGirder = false;
        for (i in 1...r.points.length) {
          final a = r.points[i - 1];
          final b = r.points[i];
          if (Math.max(a.x, b.x) < g.minX - 250.0 || Math.min(a.x, b.x) > g.maxX + 250.0) continue;
          if (Math.max(a.y, b.y) < g.minY - 250.0 || Math.min(a.y, b.y) > g.maxY + 250.0) continue;
          if (Math.max(a.z, b.z) < g.minZ - 400.0 || Math.min(a.z, b.z) > g.maxZ + 400.0) continue;
          nearGirder = true;
          final gap = segmentBoxDistance(a.x, a.y, a.z, b.x, b.y, b.z, g.box) - radius;
          minGap = Math.min(minGap, gap);
        }
        if (nearGirder) {
          final rounded = minGap.roundTo(1);
          result.push(GirderClearance(r.id, g.id, rounded, req, minGap >= req - 0.5));
        }
      }
    }
    return result;
  }

  internal static function segmentHasNoClash(router:MepRouter, a:Pt3, b:Pt3, radius:Float):Bool {
    if (MepRoutingGeometry.dist3(a, b) < 0.05) return true;
    for (obs in router.obstacles) {
      if (obs.role == "service-box") continue;
      if (!nearSegment({x: a.x, y: a.y, z: a.z}, {x: b.x, y: b.y, z: b.z}, radius, obs)) continue;
      if (segmentBoxDistance(a.x, a.y, a.z, b.x, b.y, b.z, obs.box) < radius - 0.05) return false;
    }
    return true;
  }

  internal static function segmentClearOfRuns(router:MepRouter, a:Pt3, b:Pt3, radius:Float):Bool {
    if (MepRoutingGeometry.dist3(a, b) < 0.05) return true;
    final s = ServiceSegment("probe", "probe", "electrical", Math.round(radius * 2), 1,
      ServicePoint("", "", "", a.id != "" ? a.id : "__pa", "", "", a.x, a.y, a.z, ""),
      ServicePoint("", "", "", b.id != "" ? b.id : "__pb", "", "", b.x, b.y, b.z, ""));
    for (r in router.runs) {
      for (o in r.toServiceSegments()) {
        if (segmentsJoined(s, o)) continue;
        if (segmentToSegmentDistance(s, o) < radius + o.diameter / 2.0 - 0.1) return false;
      }
    }
    return true;
  }

  internal static function countPolylineClashes(router:MepRouter, pts:Array<Pt3>, radius:Float):Int {
    var hits = 0;
    for (i in 1...pts.length) {
      final a = pts[i - 1];
      final b = pts[i];
      if (MepRoutingGeometry.dist3(a, b) < 0.05) continue;
      for (obs in router.obstacles) {
        if (obs.role == "service-box") continue;
        if (!nearSegment({x: a.x, y: a.y, z: a.z}, {x: b.x, y: b.y, z: b.z}, radius, obs)) continue;
        if (segmentBoxDistance(a.x, a.y, a.z, b.x, b.y, b.z, obs.box) < radius - 0.05) hits++;
      }
    }
    return hits;
  }

  internal static function countSelfOrRunOverlaps(router:MepRouter, existing:Array<Pt3>, trial:Array<Pt3>,
      radius:Float):Int {
    var hits = 0;
    // Detect immediate 180-degree reversal onto the incoming segment of `existing`.
    if (existing.length >= 2 && trial.length >= 2) {
      final p0 = existing[existing.length - 2];
      final p1 = existing[existing.length - 1];
      final p2 = trial[1];
      final ux = p1.x - p0.x;
      final uy = p1.y - p0.y;
      final uz = p1.z - p0.z;
      final vx = p2.x - p1.x;
      final vy = p2.y - p1.y;
      final vz = p2.z - p1.z;
      final lu = Math.sqrt(ux * ux + uy * uy + uz * uz);
      final lv = Math.sqrt(vx * vx + vy * vy + vz * vz);
      if (lu > 1e-4 && lv > 1e-4 && (ux * vx + uy * vy + uz * vz) / (lu * lv) < -0.999) hits += 4;
    }
    // Check trial segments against prior segments of `existing` and previously routed runs.
    for (i in 1...trial.length) {
      final a = trial[i - 1];
      final b = trial[i];
      if (MepRoutingGeometry.dist3(a, b) < 0.05) continue;
      final s = ServiceSegment("trial", "trial", "electrical", Math.round(radius * 2), i,
        ServicePoint("", "", "", i == 1 && existing.length > 0 ? existing[existing.length - 1].id : 't${i - 1}', "",
        "", a.x, a.y, a.z, ""),
        ServicePoint("", "", "", 't$i', "", "", b.x, b.y, b.z, ""));
      for (j in 1...existing.length) {
        final ea = existing[j - 1];
        final eb = existing[j];
        if (MepRoutingGeometry.dist3(ea, eb) < 0.05) continue;
        if (i == 1 && j == existing.length - 1) continue;
        final o = ServiceSegment("prev", "prev", "electrical", Math.round(radius * 2), j,
          ServicePoint("", "", "", ea.id != "" ? ea.id : 'e${j - 1}', "", "", ea.x, ea.y, ea.z, ""),
          ServicePoint("", "", "", eb.id != "" ? eb.id : 'e$j', "", "", eb.x, eb.y, eb.z, ""));
        if (segmentToSegmentDistance(s, o) < radius * 2.0 - 0.1) hits++;
      }
      for (r in router.runs) {
        for (o in r.toServiceSegments()) {
          if (segmentsJoined(s, o)) continue;
          if (segmentToSegmentDistance(s, o) < radius + o.diameter / 2.0 - 0.1) hits++;
        }
      }
    }
    return hits;
  }

  internal static function countXYClashes(router:MepRouter, xy:Array<{x:Float, y:Float}>, z:Float, radius:Float):Int {
    final pts = [for (p in xy) Pt3(p.x, p.y, z)];
    return countPolylineClashes(router, pts, radius);
  }

  static function ownsServiceBox(router:MepRouter, boxId:String, s:ServiceSegment):Bool {
    final box = router.plan.building.serviceBoxes.find(b -> b.id == boxId);
    return box != null && (s.system == (box.spaces > 0 ? "electrical" : "telecom")
      || (s.b.device == "socket" && box.holds(s.b.x, s.b.y, s.b.z)));
  }

  static function nearSegment(a:{x:Float, y:Float, z:Float}, b:{x:Float, y:Float, z:Float}, radius:Float,
      obs:RoutingObstacle):Bool
    return Math.min(a.x, b.x) - radius < obs.maxX && Math.max(a.x, b.x) + radius > obs.minX
      && Math.min(a.y, b.y) - radius < obs.maxY && Math.max(a.y, b.y) + radius > obs.minY
      && Math.min(a.z, b.z) - radius < obs.maxZ && Math.max(a.z, b.z) + radius > obs.minZ;

  /** Exact minimum distance from segment (a, b) to convex OrientedBox via ternary search, matching `ServiceReview`. */
  internal static function segmentBoxDistance(ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float,
      box:Box):Float {
    final dx = bx - ax;
    final dy = by - ay;
    final dz = bz - az;
    final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (len < 1e-6) return Math.sqrt(box.square(ax, ay, az));
    var low = 0.0;
    var high = 1.0;
    while ((high - low) * len > 0.0001) {
      final t1 = low + (high - low) / 3.0;
      final t2 = high - (high - low) / 3.0;
      final d1 = box.square(ax + dx * t1, ay + dy * t1, az + dz * t1);
      final d2 = box.square(ax + dx * t2, ay + dy * t2, az + dz * t2);
      if (d1 <= d2) high = t2;
      else low = t1;
    }
    final mid = (low + high) / 2.0;
    return Math.sqrt(box.square(ax + dx * mid, ay + dy * mid, az + dz * mid));
  }

  static function segmentsJoined(s:ServiceSegment, o:ServiceSegment):Bool {
    final start = s.a.id == o.a.id || s.a.id == o.b.id;
    if (!start && s.b.id != o.a.id && s.b.id != o.b.id) return false;
    final p = start ? s.a : s.b;
    final q = start ? s.b : s.a;
    final r = o.a.id == p.id ? o.b : o.a;
    final ux = q.x - p.x;
    final uy = q.y - p.y;
    final uz = q.z - p.z;
    final vx = r.x - p.x;
    final vy = r.y - p.y;
    final vz = r.z - p.z;
    return ux * vx + uy * vy + uz * vz < (1 - 1e-9) * s.length() * o.length();
  }

  static function segmentToSegmentDistance(s:ServiceSegment, o:ServiceSegment):Float {
    final len = s.length();
    if (len < 1e-6) return Math.sqrt(pointToSegmentSquare(o, s.a.x, s.a.y, s.a.z));
    var low = 0.0;
    var high = 1.0;
    while ((high - low) * len > 0.0001) {
      final t1 = low + (high - low) / 3.0;
      final t2 = high - (high - low) / 3.0;
      final d1 = pointToSegmentSquare(o, s.a.x + (s.b.x - s.a.x) * t1, s.a.y + (s.b.y - s.a.y) * t1,
        s.a.z + (s.b.z - s.a.z) * t1);
      final d2 = pointToSegmentSquare(o, s.a.x + (s.b.x - s.a.x) * t2, s.a.y + (s.b.y - s.a.y) * t2,
        s.a.z + (s.b.z - s.a.z) * t2);
      if (d1 <= d2) high = t2;
      else low = t1;
    }
    final mid = (low + high) / 2.0;
    return Math.sqrt(pointToSegmentSquare(o, s.a.x + (s.b.x - s.a.x) * mid, s.a.y + (s.b.y - s.a.y) * mid,
      s.a.z + (s.b.z - s.a.z) * mid));
  }

  static function pointToSegmentSquare(s:ServiceSegment, x:Float, y:Float, z:Float):Float {
    final ux = s.b.x - s.a.x;
    final uy = s.b.y - s.a.y;
    final uz = s.b.z - s.a.z;
    final denom = ux * ux + uy * uy + uz * uz;
    final u = denom < 1e-9 ? 0.0 : Math.max(0.0, Math.min(1.0, ((x - s.a.x) * ux + (y - s.a.y) * uy + (z - s.a.z) * uz)
      / denom));
    final dx = x - s.a.x - ux * u;
    final dy = y - s.a.y - uy * u;
    final dz = z - s.a.z - uz * u;
    return dx * dx + dy * dy + dz * dz;
  }
}

package materia.mep;

import materia.mep.MepIntent.MepWaypoint;
import materia.mep.MepIntent.RoutingCorridor;
import materia.mep.MepRouter.Pt3;
import materia.mep.MepRouter.ResolvedEndpoint;

/** Polyline primitives shared by the planners and geometry modules. */
internal class MepRoutingGeometry {
  internal static function simplifyPolyline(raw:Array<Pt3>):Array<Pt3> {
    final dedup:Array<Pt3> = [];
    for (p in raw) {
      if (dedup.length == 0 || dist3(dedup[dedup.length - 1], p) > 0.05) dedup.push(p);
      else if (p.pinned || p.id != "") dedup[dedup.length - 1] = p;
    }
    if (dedup.length <= 2) return dedup;
    final out:Array<Pt3> = [dedup[0]];
    for (i in 1...dedup.length - 1) {
      final prev = out[out.length - 1];
      final cur = dedup[i];
      final next = dedup[i + 1];
      if (cur.pinned || cur.id != "" || cur.device != "") {
        out.push(cur);
        continue;
      }
      final u1x = cur.x - prev.x;
      final u1y = cur.y - prev.y;
      final u1z = cur.z - prev.z;
      final u2x = next.x - cur.x;
      final u2y = next.y - cur.y;
      final u2z = next.z - cur.z;
      final l1 = Math.sqrt(u1x * u1x + u1y * u1y + u1z * u1z);
      final l2 = Math.sqrt(u2x * u2x + u2y * u2y + u2z * u2z);
      if (l1 > 1e-4 && l2 > 1e-4 && (u1x * u2x + u1y * u2y + u1z * u2z) / (l1 * l2) > 0.9999) continue;
      out.push(cur);
    }
    out.push(dedup[dedup.length - 1]);
    return out;
  }

  internal static function endpointPt(ep:ResolvedEndpoint):Pt3
    return Pt3(ep.point.x, ep.point.y, ep.point.z, ep.point.id, true, ep.point.device, ep.point.circuit,
      ep.point.joint, ep.point.fixture, ep.point.label);

  internal static function waypointPt(w:MepWaypoint):Pt3 return Pt3(w.x, w.y, w.z, w.id, true);

  internal static function appendPt(cur:Pt3, next:Pt3, path:Array<Pt3>):Pt3 {
    if (dist3(cur, next) < 0.05) {
      if (next.pinned || next.id != "") path[path.length - 1] = next;
      return next;
    }
    path.push(next);
    return next;
  }

  internal static function appendOrthogonalXY(cur:Pt3, tx:Float, ty:Float, z:Float, path:Array<Pt3>):Pt3 {
    var at = cur;
    if (Math.abs(at.x - tx) > 0.5 && Math.abs(at.y - ty) > 0.5) at = appendPt(at, Pt3(tx, at.y, z), path);
    return appendPt(at, Pt3(tx, ty, z), path);
  }

  internal static function dedupXY(pts:Array<{x:Float, y:Float}>):Array<{x:Float, y:Float}> {
    final out:Array<{x:Float, y:Float}> = [];
    for (p in pts) {
      if (out.length == 0) {
        out.push(p);
      }
      else {
        final prev = out[out.length - 1];
        if (Math.abs(prev.x - p.x) > 0.05 || Math.abs(prev.y - p.y) > 0.05) out.push(p);
      }
    }
    return out;
  }

  internal static function corridorTag(corridor:RoutingCorridor):String return switch corridor {
    case HollowSkirting(_, _): "hollow-skirting";
    case LoftTrunk(_, _): "loft-trunk";
    case ServiceChase(wallId): 'service-chase:$wallId';
    case WallCavity: "wall-cavity";
    case UnderSlab(_): "under-slab";
  }

  internal static function dist3(a:Pt3, b:Pt3):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final dz = b.z - a.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  internal static function polylineLengthMm(pts:Array<Pt3>):Float {
    var sum = 0.0;
    for (i in 1...pts.length) sum += dist3(pts[i - 1], pts[i]);
    return sum;
  }

  internal static function roundCoord(v:Float):Float return v.roundTo(2);
}

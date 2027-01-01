package materia.mep;

import materia.bim.core.PolygonRoom;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.mep.MepRouter.Pt3;
import materia.mep.MepRouter.ResolvedEndpoint;
import materia.mep.MepRouter.SkirtingEntry;

/** Wall faces, rooms and hollow skirting walks. */
internal class MepWallGeometry {
  internal static function partitionSkirtingChains(storey:Storey, space:Space, group:Array<ResolvedEndpoint>,
      skirtingZ:Float, insetMm:Float, radius:Float):Array<Array<SkirtingEntry>> {
    final entries:Array<SkirtingEntry> = [];
    for (ep in group) entries.push(makeSpaceSkirtingEntry(storey, space, ep, insetMm));
    entries.sort((a, b) -> std.Comparison.compare(a.perimeterPos, b.perimeterPos));
    if (entries.length <= 1) return [entries];

    final perim = 2.0 * (space.width + space.depth);
    final blockedGaps:Array<Int> = [];
    for (i in 0...entries.length) {
      final a = entries[i];
      final b = entries[(i + 1) % entries.length];
      final s0 = a.perimeterPos;
      final s1 = i + 1 < entries.length ? b.perimeterPos : b.perimeterPos + perim;
      if (perimeterBlockedByDoor(storey, space, s0, s1, skirtingZ, radius)) blockedGaps.push(i);
    }
    if (blockedGaps.length == 0) return [entries];

    // Rotate starting right after the first blocked doorway so uninterrupted chains stay intact.
    final chains:Array<Array<SkirtingEntry>> = [];
    var current:Array<SkirtingEntry> = [];
    final startIdx = (blockedGaps[0] + 1) % entries.length;
    for (step in 0...entries.length) {
      final idx = (startIdx + step) % entries.length;
      current.push(entries[idx]);
      if (blockedGaps.contains(idx)) {
        chains.push(current);
        current = [];
      }
    }
    if (current.length > 0) chains.push(current);
    return chains;
  }

  static function makeSpaceSkirtingEntry(storey:Storey, space:Space, ep:ResolvedEndpoint,
      insetMm:Float):SkirtingEntry {
    final wall = ep.wall ?? nearestWallForSpace(storey, space, ep.point.x, ep.point.y);
    final side = ep.wall != null ? ep.wallSide : wallSideTowardSpace(storey, wall, space.id);
    final along = ep.wall != null ? ep.wallAlong : projectAlongWall(wall, ep.point.x, ep.point.y);
    final foot = wallAt(wall, along, side, insetMm);
    final pos = perimeterCoord(space, foot.x, foot.y);
    return SkirtingEntry(ep, pos, wall, along, foot.x, foot.y, ep.point.x, ep.point.y);
  }

  internal static function makeDirectSkirtingEntry(storey:Storey, ep:ResolvedEndpoint, insetMm:Float):SkirtingEntry {
    final wall = ep.wall ?? storey.walls[0];
    final side = ep.wall != null ? ep.wallSide : wallDefaultSide(wall);
    final along = ep.wall != null ? ep.wallAlong : projectAlongWall(wall, ep.point.x, ep.point.y);
    final foot = ep.wall != null ? wallAt(wall, along, side, insetMm) : {x: ep.point.x, y: ep.point.y};
    return SkirtingEntry(ep, along, wall, along, foot.x, foot.y, ep.point.x, ep.point.y);
  }

  internal static function appendSkirtingWalk(router:MepRouter, cur:Pt3, space:Space,
      target:{x:Float, y:Float, z:Float}, insetMm:Float, path:Array<Pt3>):Pt3 {
    final targetX = target.x;
    final targetY = target.y;
    final z = target.z;
    final s0 = perimeterCoord(space, cur.x, cur.y);
    final s1 = perimeterCoord(space, targetX, targetY);
    final w = space.width * 1.0;
    final d = space.depth * 1.0;
    final perim = 2.0 * (w + d);
    final forward = (s1 - s0 + perim) % perim;
    final backward = (s0 - s1 + perim) % perim;
    final goForward = forward <= backward;
    final inset = innerRoomInset(router, space, insetMm);
    final corners = [
      {s: 0.0, x: space.x + inset.west, y: space.y + inset.south},
      {s: w, x: space.east() - inset.east, y: space.y + inset.south},
      {s: w + d, x: space.east() - inset.east, y: space.north() - inset.north},
      {s: 2 * w + d, x: space.x + inset.west, y: space.north() - inset.north}
    ];
    var at = cur;
    if (goForward && forward > 1.0) {
      for (step in 0...4) {
        final c = corners[step];
        final dist = (c.s - s0 + perim) % perim;
        if (dist > 1.0 && dist < forward - 1.0) at = MepRoutingGeometry.appendPt(at, Pt3(c.x, c.y, z), path);
      }
    } else if (!goForward && backward > 1.0) {
      for (rev in 0...4) {
        final c = corners[3 - rev];
        final dist = (s0 - c.s + perim) % perim;
        if (dist > 1.0 && dist < backward - 1.0) at = MepRoutingGeometry.appendPt(at, Pt3(c.x, c.y, z), path);
      }
    }
    return MepRoutingGeometry.appendOrthogonalXY(at, targetX, targetY, z, path);
  }

  static function innerRoomInset(router:MepRouter, space:Space,
      insetMm:Float):{
        west:Float,
        east:Float,
        south:Float,
        north:Float
      } {
    var west = 60.0 + insetMm, east = 60.0 + insetMm, south = 60.0 + insetMm, north = 60.0 + insetMm;
    for (storey in router.plan.levels) {
      for (w in storey.walls) {
        if (w.owner != space.id && w.neighbor != space.id) continue;
        final side = wallSideTowardSpace(storey, w, space.id);
        final faceDepth = side > 0 ? w.faceDepth(true) : w.faceDepth(false);
        if (w.vertical) {
          if (Math.abs(w.x - space.x) < 5) west = faceDepth + insetMm;
          else if (Math.abs(w.x - space.east()) < 5) east = faceDepth + insetMm;
        } else {
          if (Math.abs(w.y - space.y) < 5) south = faceDepth + insetMm;
          else if (Math.abs(w.y - space.north()) < 5) north = faceDepth + insetMm;
        }
      }
    }
    return {west: west, east: east, south: south, north: north};
  }

  internal static function appendSkirtingRiser(foot:Pt3, entry:SkirtingEntry, skirtingZ:Float, path:Array<Pt3>):Void {
    final endPt = MepRoutingGeometry.endpointPt(entry.endpoint);
    final dx = entry.cavityX - foot.x;
    final dy = entry.cavityY - foot.y;
    final stepDist = Math.sqrt(dx * dx + dy * dy);
    var cur = foot;
    if (stepDist > 0.5 && stepDist < entry.endpoint.spec.diameterMm + 2.0) {
      // Flush wall-face device: rise straight from the skirting foot before stepping back onto the wall face.
      cur = MepRoutingGeometry.appendPt(cur, Pt3(foot.x, foot.y, endPt.z), path);
      MepRoutingGeometry.appendPt(cur, endPt, path);
      return;
    }
    if (stepDist > 0.5) cur = MepRoutingGeometry.appendPt(cur, Pt3(entry.cavityX, entry.cavityY, skirtingZ), path);
    MepRoutingGeometry.appendPt(cur, endPt, path);
  }

  static function perimeterBlockedByDoor(storey:Storey, space:Space, s0:Float, s1:Float, skirtingZ:Float,
      radius:Float):Bool {
    final perim = 2.0 * (space.width + space.depth);
    for (w in storey.walls) {
      if (w.owner != space.id && w.neighbor != space.id) continue;
      for (o in w.openings) {
        final cutZ = storey.elevation + o.cutBase();
        if (cutZ > skirtingZ + radius + 5.0) continue; // Window above skirting does not interrupt skirting.
        final mid = wallAt(w, o.along + o.width / 2.0, wallSideTowardSpace(storey, w, space.id), 5.0);
        final pos = perimeterCoord(space, mid.x, mid.y);
        for (wrap in [pos, pos + perim]) {
          if (wrap > s0 + 5.0 && wrap < s1 - 5.0) return true;
        }
      }
    }
    return false;
  }

  internal static function skirtingDropHint(space:Null<Space>, chain:Array<SkirtingEntry>, radius:Float):{
    preferred:Float,
    avoid:Array<Float>
  } {
    final first = chain[0];
    final avoid = [for (e in chain) if (e.wall.id == first.wall.id) e.along];
    final step = Math.max(80.0, radius * 2.0 + 50.0);
    if (space == null || chain.length < 2) return {preferred: first.along, avoid: avoid};
    // Place the feeder drop slightly upstream of `chain[0]` along the perimeter so skirting runs monotonically
    // `drop -> foot_0 -> foot_1` without reversing back across the drop foot.
    final w = first.wall;
    final probePlus = wallAt(w, Math.min(w.length * 1.0, first.along + 10.0), first.endpoint.wallSide, 5.0);
    final posPlus = perimeterCoord(space, probePlus.x, probePlus.y);
    final perim = 2.0 * (space.width + space.depth);
    final fwdStep = (posPlus - first.perimeterPos + perim) % perim;
    // Increasing `along` moves forward along the perimeter when `fwdStep < perim / 2`; upstream is the opposite sign.
    final upstreamDir = fwdStep < perim / 2.0 ? -1.0 : 1.0;
    final preferred = Math.max(80.0, Math.min(w.length - 80.0, first.along + upstreamDir * step));
    // Also block the downstream side of `first.along` on this wall so the chosen stud bay stays upstream.
    if (upstreamDir > 0) avoid.push(first.along - step);
    else avoid.push(first.along + step);
    return {preferred: preferred, avoid: avoid};
  }

  internal static function resolveSkirtingZ(router:MepRouter, storey:Storey, heightMm:Float, radius:Float):Float {
    for (parts in router.plan.building.skirtings) {
      for (p in parts) {
        if (p.depth < radius * 2) continue;
        final absZ = storey.elevation + heightMm;
        if (absZ > p.bottom + 1.0 && absZ < p.bottom + p.height - 1.0) return absZ;
        if (heightMm > 1.0 && heightMm < p.height - 1.0) return p.bottom + heightMm;
      }
    }
    return storey.elevation + heightMm;
  }

  internal static function orderTargetsNearest(source:ResolvedEndpoint,
      targets:Array<ResolvedEndpoint>):Array<ResolvedEndpoint> {
    final remaining = targets.copy();
    final ordered:Array<ResolvedEndpoint> = [];
    var cx = source.point.x;
    var cy = source.point.y;
    while (remaining.length > 0) {
      var bestIdx = 0;
      var bestD = Math.POSITIVE_INFINITY;
      for (i in 0...remaining.length) {
        final dx = remaining[i].point.x - cx;
        final dy = remaining[i].point.y - cy;
        final d = dx * dx + dy * dy;
        if (d < bestD) {
          bestD = d;
          bestIdx = i;
        }
      }
      final chosen = remaining.splice(bestIdx, 1)[0];
      ordered.push(chosen);
      cx = chosen.point.x;
      cy = chosen.point.y;
    }
    return ordered;
  }

  internal static function wallDefaultSide(w:Wall):Int {
    final positive = w.owner == "" ? !w.exteriorPositive : (w.face == "east" || w.face == "south");
    return positive ? 1 : -1;
  }

  internal static function wallAt(w:Wall, along:Float, side:Int, offset:Float):{x:Float, y:Float} {
    final ux = w.vertical ? 0.0 : 1.0, uy = w.vertical ? 1.0 : 0.0;
    final v = side > 0 ? w.faceDepth(true) + offset : -w.faceDepth(false) - offset;
    return {x: w.x + ux * along - uy * v, y: w.y + uy * along + ux * v};
  }

  static function projectAlongWall(w:Wall, x:Float, y:Float):Float {
    final raw = w.vertical ? (y - w.y) : (x - w.x);
    return Math.max(0.0, Math.min(w.length * 1.0, raw));
  }

  static function wallSideTowardSpace(storey:Storey, w:Wall, spaceId:String):Int {
    for (s in [1, -1]) {
      final probe = wallAt(w, w.length / 2.0, s, 5.0);
      if (roomAt(storey, probe.x, probe.y) == spaceId) return s;
    }
    return wallDefaultSide(w);
  }

  static function nearestWallForSpace(storey:Storey, space:Space, x:Float, y:Float):Wall {
    var best = storey.walls[0];
    var bestDist = Math.POSITIVE_INFINITY;
    for (w in storey.walls) {
      if (w.owner != space.id && w.neighbor != space.id) continue;
      final d = w.vertical ? Math.abs(x - w.x) : Math.abs(y - w.y);
      if (d < bestDist) {
        bestDist = d;
        best = w;
      }
    }
    return best;
  }

  internal static function roomAt(storey:Storey, x:Float, y:Float):Null<String> {
    for (s in storey.spaces) {
      for (p in s.parts) {
        if (x >= p.x && x <= p.east() && y >= p.y && y <= p.north()) return s.id;
      }
    }
    for (r in storey.polygons) {
      if (PolygonRoom.contains(r.corners, x, y)) return r.id;
    }
    return null;
  }

  static function perimeterCoord(space:Space, x:Float, y:Float):Float {
    final ds = Math.abs(y - space.y);
    final de = Math.abs(x - space.east());
    final dn = Math.abs(y - space.north());
    final dw = Math.abs(x - space.x);
    final w = space.width * 1.0;
    final d = space.depth * 1.0;
    final m = Math.min(Math.min(ds, de), Math.min(dn, dw));
    if (m == ds) return Math.max(0.0, Math.min(w, x - space.x));
    if (m == de) return w + Math.max(0.0, Math.min(d, y - space.y));
    if (m == dn) return w + d + Math.max(0.0, Math.min(w, space.east() - x));
    return 2.0 * w + d + Math.max(0.0, Math.min(d, space.north() - y));
  }
}

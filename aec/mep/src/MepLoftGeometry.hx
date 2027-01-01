package materia.mep;

import materia.bim.core.PolygonRoom;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.mep.MepIntent.RoutingCorridor;
import materia.mep.MepRouter.GirderHop;
import materia.mep.MepRouter.Pt3;
import materia.mep.MepRouter.ResolvedEndpoint;
import materia.mep.MepRouter.SpanHit;

internal typedef LoftRouteContext = {
  router:MepRouter,
  storey:Storey,
  radius:Float,
  clearanceMm:Float,
  hops:Array<GirderHop>,
  path:Array<Pt3>
} internal typedef WallDropTarget = {
  wall:Wall,
  side:Int,
  safeAlong:Float,
  plenumZ:Float,
  trunkZ:Float,
  laneShift:Float
} internal typedef WallDropQuery = {
  wall:Wall,
  side:Int,
  preferredAlong:Float,
  skirtingZ:Float,
  insetMm:Float,
  trunkZ:Float,
  radius:Float,
  ?avoidAlongs:Array<Float>
} internal typedef VerticalAlongQuery = {
  wall:Wall,
  preferredAlong:Float,
  lowZ:Float,
  highZ:Float,
  radius:Float,
  ?avoidAlongs:Array<Float>
}

/** Loft corridor spans, obstacle hops and the drops from the loft down walls. */
internal class MepLoftGeometry {
  internal static function routeLoftSpan(ctx:LoftRouteContext, start:Pt3, end:Pt3, laneShift:Float):Pt3 {
    final router = ctx.router;
    final storey = ctx.storey;
    final radius = ctx.radius;
    final clearanceMm = ctx.clearanceMm;
    final hops = ctx.hops;
    final path = ctx.path;
    if (MepRoutingGeometry.dist3(start, end) < 0.1) return start;
    final z = end.z;
    var cur = start;
    if (Math.abs(cur.z - z) > 0.5) {
      // Avoid reversing vertically onto an immediately preceding vertical segment (e.g. a pinned via at another Z).
      final prevVertical = path.length >= 2 && Math.abs(path[path.length - 2].x - cur.x) < 0.5
        && Math.abs(path[path.length - 2].y - cur.y) < 0.5
        && (path[path.length - 2].z - cur.z) * (z - cur.z) > 0;
      if (prevVertical && (Math.abs(end.x - cur.x) > 0.5 || Math.abs(end.y - cur.y) > 0.5)) {
        final step = Math.abs(end.x - cur.x) >= Math.abs(end.y - cur.y)
          ? Pt3(cur.x + (end.x > cur.x ? 1.0 : -1.0) * Math.min(Math.abs(end.x - cur.x),
          Math.max(radius * 2 + 20, 60.0)),
          cur.y, cur.z)
          : Pt3(cur.x,
          cur.y + (end.y > cur.y ? 1.0 : -1.0) * Math.min(Math.abs(end.y - cur.y), Math.max(radius * 2 + 20, 60.0)),
          cur.z);
        cur = MepRoutingGeometry.appendPt(cur, step, path);
      }
      cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, z), path);
    }

    // Build candidate orthogonal paths (X-then-Y vs Y-then-X, optionally shifted into a parallel lane).
    final candidates:Array<Array<Pt3>> = [];
    if (Math.abs(cur.x - end.x) < 0.5 || Math.abs(cur.y - end.y) < 0.5) {
      candidates.push([cur, end]);
    } else {
      if (Math.abs(laneShift) > 1.0) {
        candidates.push([cur, Pt3(cur.x, cur.y + laneShift, z), Pt3(end.x, cur.y + laneShift, z), end]);
        candidates.push([cur, Pt3(cur.x + laneShift, cur.y, z), Pt3(cur.x + laneShift, end.y, z), end]);
      }
      candidates.push([cur, Pt3(end.x, cur.y, z), end]);
      candidates.push([cur, Pt3(cur.x, end.y, z), end]);
    }

    var bestPts:Null<Array<Pt3>> = null;
    var bestHops:Array<GirderHop> = [];
    var bestScore = Math.POSITIVE_INFINITY;

    function evaluateCandidates(list:Array<Array<Pt3>>):Void {
      for (cand in list) {
        final trialPts:Array<Pt3> = [cand[0]];
        final trialHops:Array<GirderHop> = [];
        for (i in 1...cand.length) {
          final seg = resolveLoftLeg(router, cand[i - 1], cand[i], radius, clearanceMm, storey, trialHops);
          for (j in 1...seg.length) trialPts.push(seg[j]);
        }
        final clashCount = MepClearance.countPolylineClashes(router, trialPts, radius)
          + MepClearance.countSelfOrRunOverlaps(router, path, trialPts, radius);
        final len = MepRoutingGeometry.polylineLengthMm(trialPts);
        final score = clashCount * 1000000.0 + trialHops.length * 5000.0 + trialPts.length * 100.0 + len;
        if (score < bestScore) {
          bestScore = score;
          bestPts = trialPts;
          bestHops = trialHops;
        }
      }
    }

    evaluateCandidates(candidates);

    // If direct L-routes clash with sloped roof trusses or prior segments, also try ridge-corridor & sidestep lanes.
    if (bestScore >= 1000000.0) {
      var minX = Math.POSITIVE_INFINITY;
      var maxX = Math.NEGATIVE_INFINITY;
      var minY = Math.POSITIVE_INFINITY;
      var maxY = Math.NEGATIVE_INFINITY;
      for (s in storey.spaces) {
        minX = Math.min(minX, s.x);
        maxX = Math.max(maxX, s.east());
        minY = Math.min(minY, s.y);
        maxY = Math.max(maxY, s.north());
      }
      final fallbacks:Array<Array<Pt3>> = [];
      if (minY.isFinite() && maxY.isFinite()) {
        final midY = Math.round((minY + maxY) / 2.0) * 1.0;
        for (dy in [0.0, -400.0, 400.0, -900.0, 900.0]) {
          final cy = midY + dy;
          fallbacks.push([cur, Pt3(cur.x, cy, z), Pt3(end.x, cy, z), end]);
        }
      }
      if (minX.isFinite() && maxX.isFinite()) {
        final midX = Math.round((minX + maxX) / 2.0) * 1.0;
        for (dx in [0.0, -400.0, 400.0]) {
          final cx = midX + dx;
          fallbacks.push([cur, Pt3(cx, cur.y, z), Pt3(cx, end.y, z), end]);
        }
      }
      final step = Math.max(60.0, radius * 2.0 + 30.0);
      for (off in [step, -step, step * 2.0, -step * 2.0]) {
        if (Math.abs(cur.y - end.y) < 0.5)
          fallbacks.push([cur, Pt3(cur.x, cur.y + off, z), Pt3(end.x, end.y + off, z), end]);
        else if (Math.abs(cur.x - end.x) < 0.5)
          fallbacks.push([cur, Pt3(cur.x + off, cur.y, z), Pt3(end.x + off, end.y, z), end]);
      }
      evaluateCandidates(fallbacks);
    }

    // Final 3D escape: hop briefly to a clear Z layer below (or above if needed) crossing runs.
    if (bestScore >= 1000000.0) {
      final zFallbacks:Array<Array<Pt3>> = [];
      for (dz in [-32.0, -64.0, 32.0, 64.0]) {
        final hz = z + dz;
        if (hz < storey.elevation + storey.clearHeight + radius + 5.0) continue;
        zFallbacks.push([cur, Pt3(cur.x, cur.y, hz), Pt3(end.x, cur.y, hz), Pt3(end.x, end.y, hz), end]);
        zFallbacks.push([cur, Pt3(cur.x, cur.y, hz), Pt3(cur.x, end.y, hz), Pt3(end.x, end.y, hz), end]);
      }
      evaluateCandidates(zFallbacks);
    }

    final chosenPts = bestPts;
    if (chosenPts != null) {
      for (i in 1...chosenPts.length) cur = MepRoutingGeometry.appendPt(cur, chosenPts[i], path);
      for (h in bestHops) hops.push(h);
    }
    return cur;
  }

  internal static function appendOrthogonalWithHops(ctx:LoftRouteContext, start:Pt3, target:Pt3):Pt3 {
    final storey = ctx.storey;
    final path = ctx.path;
    var cur = start;
    if (MepRoutingGeometry.dist3(cur, target) < 0.1) {
      if (target.pinned) path[path.length - 1] = target;
      return target;
    }
    // Route horizontally at current Z (or target Z if starting below wall head) with girder hops, then step vertically.
    final wallHead = storey.elevation + storey.clearHeight;
    final horizZ = Math.max(cur.z, target.z) >= wallHead - 200.0 ? Math.max(cur.z, target.z) : cur.z;
    if (Math.abs(cur.z - horizZ) > 0.5) cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, horizZ), path);
    if (Math.abs(cur.x - target.x) > 0.5 || Math.abs(cur.y - target.y) > 0.5) {
      cur = routeLoftSpan(ctx, cur, Pt3(target.x, target.y, horizZ), 0.0);
    }
    if (Math.abs(cur.z - target.z) > 0.5) cur = MepRoutingGeometry.appendPt(cur, target, path);
    else if (target.pinned) {
      path[path.length - 1] = target;
      cur = target;
    }
    return cur;
  }

  /** Resolve every girder, beam, carrier, post or hatch crossing an axis-aligned loft segment. */
  static function resolveLoftLeg(router:MepRouter, a:Pt3, b:Pt3, radius:Float, clearanceMm:Float, storey:Storey,
      hops:Array<GirderHop>):Array<Pt3> {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 0.5) return [a, b];
    final alongX = Math.abs(dx) >= Math.abs(dy);
    final uStart = alongX ? a.x : a.y;
    final uEnd = alongX ? b.x : b.y;
    final vConst = alongX ? a.y : a.x;
    final dir = uEnd >= uStart ? 1.0 : -1.0;
    final z = a.z;

    function makePt(u:Float, v:Float, pz:Float):Pt3 return alongX ? Pt3(u, v, pz) : Pt3(v, u, pz);

    // Collect every overhead obstacle crossed by this horizontal leg.
    final rawHits:Array<SpanHit> = [];
    for (obs in router.loftObstacles) {
      if (obs.role == "roof") continue;
      final isGirder = obs.role == "girder" || obs.role == "beam";
      final reqClear = isGirder ? clearanceMm : Math.min(clearanceMm, 20.0);
      final margin = radius + reqClear;
      final obsMinU = alongX ? obs.minX : obs.minY;
      final obsMaxU = alongX ? obs.maxX : obs.maxY;
      final obsMinV = alongX ? obs.minY : obs.minX;
      final obsMaxV = alongX ? obs.maxY : obs.maxX;
      if (vConst < obsMinV - margin || vConst > obsMaxV + margin) continue;
      if (z < obs.minZ - margin || z > obs.maxZ + margin) continue;
      final loU = Math.min(uStart, uEnd);
      final hiU = Math.max(uStart, uEnd);
      if (obsMaxU + margin <= loU || obsMinU - margin >= hiU) continue;
      final d = MepClearance.segmentBoxDistance(a.x, a.y, z, b.x, b.y, z, obs.box);
      if (d >= radius + reqClear - 0.5) continue;
      // Convert to directed travel coordinates t >= 0 from uStart toward uEnd.
      final t0 = Math.max(1.0, ((dir > 0 ? obsMinU - margin : uStart - (obsMaxU + margin)) - (dir > 0 ? uStart : 0.0)));
      final t1 = Math.min(len - 1.0,
        ((dir > 0 ? obsMaxU + margin : uStart - (obsMinU - margin)) - (dir > 0 ? uStart : 0.0)));
      if (t1 <= t0) continue;
      rawHits.push(SpanHit(t0, t1, [obs]));
    }
    if (rawHits.length == 0) return [a, b];

    // Sort and merge overlapping or tightly spaced obstacle spans along the leg.
    rawHits.sort((p, q) -> std.Comparison.compare(p.start, q.start));
    final merged:Array<SpanHit> = [];
    for (hit in rawHits) {
      if (merged.length == 0 || hit.start > merged[merged.length - 1].end + 2 * (radius + 15.0)) {
        merged.push(hit);
      } else {
        final prev = merged[merged.length - 1];
        merged[merged.length - 1] = SpanHit(prev.start, Math.max(prev.end, hit.end),
          prev.obstacles.concat(hit.obstacles));
      }
    }

    final result:Array<Pt3> = [a];
    for (span in merged) {
      var minZ = Math.POSITIVE_INFINITY;
      var maxZ = Math.NEGATIVE_INFINITY;
      var minV = Math.POSITIVE_INFINITY;
      var maxV = Math.NEGATIVE_INFINITY;
      var hasGirder = false;
      var primary = span.obstacles[0];
      for (obs in span.obstacles) {
        minZ = Math.min(minZ, obs.minZ);
        maxZ = Math.max(maxZ, obs.maxZ);
        final oMinV = alongX ? obs.minY : obs.minX;
        final oMaxV = alongX ? obs.maxY : obs.maxX;
        minV = Math.min(minV, oMinV);
        maxV = Math.max(maxV, oMaxV);
        if (obs.role == "girder" || obs.role == "beam") {
          if (!hasGirder) primary = obs;
          hasGirder = true;
        }
      }
      final reqClear = hasGirder ? clearanceMm : Math.min(clearanceMm, 20.0);
      final midU = uStart + dir * ((span.start + span.end) / 2.0);
      final midPt = makePt(midU, vConst, z);
      final ceilingZ = ceilingAt(router, storey, midPt.x, midPt.y);

      // Build candidate vertical hop elevations (prefer over girder, then under girder if clear of ceiling).
      final overBase = Math.ceil(maxZ + radius + reqClear);
      final underBase = Math.floor(minZ - radius - reqClear);
      final zCandidates:Array<Float> = [];
      for (pad in [0.0, 20.0, 40.0]) zCandidates.push(overBase + pad);
      if (underBase > ceilingZ + radius + 5.0) {
        for (pad in [0.0, 20.0, 40.0]) {
          final uz = underBase - pad;
          if (uz > ceilingZ + radius + 5.0) zCandidates.push(uz);
        }
      }
      // Also allow tight clearance over/under if full requested clearance hits roof/ceiling.
      final tightOver = Math.ceil(maxZ + radius + 10.0);
      if (!zCandidates.contains(tightOver)) zCandidates.push(tightOver);
      final tightUnder = Math.floor(minZ - radius - 10.0);
      if (tightUnder > ceilingZ + radius + 5.0 && !zCandidates.contains(tightUnder)) zCandidates.push(tightUnder);

      var placed = false;
      for (expand in [0.0, 40.0, 80.0]) {
        if (placed) break;
        final t0 = Math.max(1.0, span.start - expand);
        final t1 = Math.min(len - 1.0, span.end + expand);
        final u0 = uStart + dir * t0;
        final u1 = uStart + dir * t1;
        for (hopZ in zCandidates) {
          if (Math.abs(hopZ - z) < 2 * radius + 1.0) continue;
          final p0 = makePt(u0, vConst, z);
          final p1 = makePt(u0, vConst, hopZ);
          final p2 = makePt(u1, vConst, hopZ);
          final p3 = makePt(u1, vConst, z);
          if (MepClearance.segmentHasNoClash(router, p0, p1, radius) && MepClearance.segmentHasNoClash(router, p1, p2,
            radius)
            && MepClearance.segmentHasNoClash(router, p2, p3, radius)) {
            result.push(p0);
            result.push(p1);
            result.push(p2);
            result.push(p3);
            final measuredClear = Math.min(MepClearance.segmentBoxDistance(p1.x, p1.y, p1.z, p2.x, p2.y, p2.z,
              primary.box),
              Math.min(MepClearance.segmentBoxDistance(p0.x, p0.y, p0.z, p1.x, p1.y, p1.z, primary.box),
              MepClearance.segmentBoxDistance(p2.x, p2.y, p2.z, p3.x, p3.y, p3.z, primary.box))) - radius;
            hops.push(GirderHop(primary.id, hopZ > z ? "over" : "under", measuredClear.roundTo(1),
              hopZ, p0.x, p0.y, p3.x, p3.y));
            placed = true;
            break;
          }
        }
      }

      // Fallback: horizontal lateral bypass around full-height vertical posts or ceiling hatches.
      if (!placed) {
        final u0 = uStart + dir * span.start;
        final u1 = uStart + dir * span.end;
        final vPlus = Math.ceil(maxV + radius + reqClear);
        final vMinus = Math.floor(minV - radius - reqClear);
        final vCandidates = Math.abs(vPlus - vConst) <= Math.abs(vMinus - vConst)
          ? [vPlus, vMinus, vPlus + 40.0, vMinus - 40.0] : [vMinus, vPlus, vMinus - 40.0, vPlus + 40.0];
        for (bv in vCandidates) {
          final p0 = makePt(u0, vConst, z);
          final p1 = makePt(u0, bv, z);
          final p2 = makePt(u1, bv, z);
          final p3 = makePt(u1, vConst, z);
          if (MepClearance.segmentHasNoClash(router, p0, p1, radius) && MepClearance.segmentHasNoClash(router, p1, p2,
            radius)
            && MepClearance.segmentHasNoClash(router, p2, p3, radius)) {
            result.push(p0);
            result.push(p1);
            result.push(p2);
            result.push(p3);
            final measuredClear = MepClearance.segmentBoxDistance(p1.x, p1.y, p1.z, p2.x, p2.y, p2.z,
              primary.box) - radius;
            hops.push(GirderHop(primary.id, "around", measuredClear.roundTo(1), z, p0.x, p0.y, p3.x,
              p3.y));
            placed = true;
            break;
          }
        }
      }
    }
    result.push(b);
    return result;
  }

  internal static function approachWallDrop(ctx:LoftRouteContext, cur:Pt3, drop:WallDropTarget):Pt3 {
    final router = ctx.router;
    final radius = ctx.radius;
    final path = ctx.path;
    final dropRoom = MepWallGeometry.wallAt(drop.wall, drop.safeAlong, drop.side, MepRouter.ROOM_EXIT_OFFSET);
    final directTop = Pt3(dropRoom.x, dropRoom.y, drop.trunkZ);
    final directBot = Pt3(dropRoom.x, dropRoom.y, drop.plenumZ);
    final directClean = MepClearance.segmentHasNoClash(router, directTop, directBot, radius)
      && loftPointClearOfTrusses(router, dropRoom.x, dropRoom.y, drop.trunkZ, radius)
      && MepClearance.segmentClearOfRuns(router, directTop, directBot, radius);
    if (directClean) {
      final at = routeLoftSpan(ctx, cur, directTop, drop.laneShift);
      return MepRoutingGeometry.appendPt(at, directBot, path);
    }
    // Step down into the clear ceiling plenum inward from the sloped eave before approaching the wall face.
    var chosenInward = MepRouter.ROOM_EXIT_OFFSET + 600.0;
    for (step in 1...30) {
      final dist = MepRouter.ROOM_EXIT_OFFSET + step * 150.0;
      final q = MepWallGeometry.wallAt(drop.wall, drop.safeAlong, drop.side, dist);
      final qTop = Pt3(q.x, q.y, drop.trunkZ);
      final qBot = Pt3(q.x, q.y, drop.plenumZ);
      if (MepClearance.segmentHasNoClash(router, qTop, qBot, radius) && MepClearance.segmentHasNoClash(router, qBot,
        directBot, radius)
        && loftPointClearOfTrusses(router, q.x, q.y, drop.trunkZ, radius)
        && MepClearance.segmentClearOfRuns(router, qTop, qBot, radius) && MepClearance.segmentClearOfRuns(router, qBot,
        directBot, radius)) {
        chosenInward = dist;
        break;
      }
    }
    final inward = MepWallGeometry.wallAt(drop.wall, drop.safeAlong, drop.side, chosenInward);
    var at = routeLoftSpan(ctx, cur, Pt3(inward.x, inward.y, drop.trunkZ), drop.laneShift);
    at = MepRoutingGeometry.appendPt(at, Pt3(inward.x, inward.y, drop.plenumZ), path);
    return MepRoutingGeometry.appendPt(at, directBot, path);
  }

  /** Ensure a loft vertex sits strictly below sloped roof trusses/cassettes rather than wedged between two trusses. */
  internal static function loftPointClearOfTrusses(router:MepRouter, x:Float, y:Float, z:Float, radius:Float):Bool {
    final probe = 500.0;
    return MepClearance.segmentHasNoClash(router, Pt3(x - probe, y, z), Pt3(x + probe, y, z), radius)
      && MepClearance.segmentHasNoClash(router, Pt3(x, y - probe, z), Pt3(x, y + probe, z), radius);
  }

  internal static function recordWallDrop(router:MepRouter, wallId:String, along:Float):Void {
    final list = router.usedWallDrops.get(wallId);
    if (list == null) router.usedWallDrops.set(wallId, [along]);
    else list.push(along);
  }

  internal static function targetLoftEntry(target:ResolvedEndpoint, _trunkZ:Float, _radius:Float):{x:Float, y:Float} {
    final wall = target.wall;
    if (wall == null) return {x: target.point.x, y: target.point.y};
    final room = MepWallGeometry.wallAt(wall, target.wallAlong, target.wallSide, MepRouter.ROOM_EXIT_OFFSET);
    return {x: room.x, y: room.y};
  }

  internal static function appendDropToEndpoint(router:MepRouter, cur:Pt3, target:ResolvedEndpoint,
      corridor:RoutingCorridor, radius:Float, path:Array<Pt3>):Void {
    final wall = target.wall;
    final endPt = MepRoutingGeometry.endpointPt(target);
    if (wall == null) {
      if (Math.abs(cur.x - endPt.x) > 0.5 || Math.abs(cur.y - endPt.y) > 0.5)
        cur = MepRoutingGeometry.appendPt(cur, Pt3(endPt.x, endPt.y, cur.z), path);
      MepRoutingGeometry.appendPt(cur, endPt, path);
      return;
    }
    final storey = target.storey;
    final plenumZ = safePlenumZ(router, storey, wall, target.point.x, target.point.y, radius);
    final dropRoom = MepWallGeometry.wallAt(wall, target.wallAlong, target.wallSide, MepRouter.ROOM_EXIT_OFFSET);
    if (Math.abs(cur.x - dropRoom.x) > 0.5 || Math.abs(cur.y - dropRoom.y) > 0.5)
      cur = MepRoutingGeometry.appendPt(cur, Pt3(dropRoom.x, dropRoom.y, cur.z), path);

    switch corridor {
      case HollowSkirting(heightMm, insetMm):
        final skZ = MepWallGeometry.resolveSkirtingZ(router, storey, heightMm, radius);
        final dropSpec = chooseSafeWallDrop(router, storey, {
          wall: wall,
          side: target.wallSide,
          preferredAlong: target.wallAlong,
          skirtingZ: skZ,
          insetMm: insetMm,
          trunkZ: cur.z,
          radius: radius
        });
        cur = MepRoutingGeometry.appendPt(cur, Pt3(dropSpec.roomX, dropSpec.roomY, cur.z), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(dropSpec.roomX, dropSpec.roomY, dropSpec.plenumZ), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(dropSpec.shaftX, dropSpec.shaftY, dropSpec.plenumZ), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(dropSpec.shaftX, dropSpec.shaftY, skZ), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(dropSpec.skirtX, dropSpec.skirtY, skZ), path);
        final foot = MepWallGeometry.wallAt(wall, target.wallAlong, target.wallSide, insetMm);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(foot.x, foot.y, skZ), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(endPt.x, endPt.y, skZ), path);
        MepRoutingGeometry.appendPt(cur, endPt, path);
      default:
        // Drop outside wall top track -> step into wall stud bay -> drop vertically to device.
        final safeAlong = chooseSafeVerticalAlong(router, storey, {
          wall: wall,
          preferredAlong: target.wallAlong,
          lowZ: Math.min(endPt.z, plenumZ),
          highZ: plenumZ,
          radius: radius
        });
        final safeRoom = MepWallGeometry.wallAt(wall, safeAlong, target.wallSide, MepRouter.ROOM_EXIT_OFFSET);
        if (Math.abs(safeAlong - target.wallAlong) > 0.5) {
          cur = MepRoutingGeometry.appendPt(cur, Pt3(safeRoom.x, safeRoom.y, cur.z), path);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(safeRoom.x, safeRoom.y, plenumZ), path);
          final safeShaft = MepWallGeometry.wallAt(wall, safeAlong, target.wallSide, target.wallOffset);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(safeShaft.x, safeShaft.y, plenumZ), path);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(safeShaft.x, safeShaft.y, endPt.z), path);
          MepRoutingGeometry.appendPt(cur, endPt, path);
        } else {
          cur = MepRoutingGeometry.appendPt(cur, Pt3(dropRoom.x, dropRoom.y, plenumZ), path);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(endPt.x, endPt.y, plenumZ), path);
          MepRoutingGeometry.appendPt(cur, endPt, path);
        }
    }
  }

  internal static function chooseSafeWallDrop(router:MepRouter, storey:Storey, query:WallDropQuery):{
    along:Float,
    plenumZ:Float,
    roomX:Float,
    roomY:Float,
    shaftX:Float,
    shaftY:Float,
    skirtX:Float,
    skirtY:Float
  } {
    final wall = query.wall;
    final side = query.side;
    final skirtingZ = query.skirtingZ;
    final insetMm = query.insetMm;
    final radius = query.radius;
    final plenumZ = safePlenumZ(router, storey, wall, wall.x, wall.y, radius);
    final safeAlong = chooseSafeVerticalAlong(router, storey, {
      wall: wall,
      preferredAlong: query.preferredAlong,
      lowZ: skirtingZ,
      highZ: plenumZ,
      radius: radius,
      avoidAlongs: query.avoidAlongs
    });
    final room = MepWallGeometry.wallAt(wall, safeAlong, side, MepRouter.ROOM_EXIT_OFFSET);
    final skirt = MepWallGeometry.wallAt(wall, safeAlong, side, insetMm);
    // Prefer dropping inside the wall cavity between studs when the cavity is wide enough and clash-free.
    final faceDepth = side > 0 ? wall.faceDepth(true) : wall.faceDepth(false);
    final cavityDepth = wall.assembly.coreThickness > 2 * radius + 20.0
      ? Math.round(-(faceDepth - wall.assembly.coreThickness / 4)) * 1.0 : insetMm;
    final cavity = MepWallGeometry.wallAt(wall, safeAlong, side, cavityDepth);
    final cavityClean = MepClearance.segmentHasNoClash(router, Pt3(room.x, room.y, plenumZ),
      Pt3(cavity.x, cavity.y, plenumZ), radius)
      && MepClearance.segmentHasNoClash(router, Pt3(cavity.x, cavity.y, plenumZ), Pt3(cavity.x, cavity.y, skirtingZ),
      radius)
      && MepClearance.segmentHasNoClash(router, Pt3(cavity.x, cavity.y, skirtingZ), Pt3(skirt.x, skirt.y, skirtingZ),
      radius);
    final shaft = cavityClean ? cavity : skirt;
    return {
      along: safeAlong,
      plenumZ: plenumZ,
      roomX: room.x,
      roomY: room.y,
      shaftX: shaft.x,
      shaftY: shaft.y,
      skirtX: skirt.x,
      skirtY: skirt.y
    };
  }

  internal static function chooseSafeVerticalAlong(router:MepRouter, storey:Storey,
      query:VerticalAlongQuery):Float {
    final wall = query.wall;
    final preferredAlong = query.preferredAlong;
    final lowZ = query.lowZ;
    final highZ = query.highZ;
    final radius = query.radius;
    final avoidAlongs = query.avoidAlongs;
    final blocked:Array<{lo:Float, hi:Float}> = [];
    final edgePad = Math.max(80.0, radius + 30.0);
    blocked.push({lo: 0.0, hi: wall.startTrim + edgePad});
    blocked.push({lo: wall.length - wall.endTrim - edgePad, hi: wall.length * 1.0});

    // Keep skirting feeder drops separated from socket risers and previously placed wall drops.
    final keepClear = radius * 2.0 + 30.0;
    if (avoidAlongs != null) {
      for (a in avoidAlongs) blocked.push({lo: a - keepClear, hi: a + keepClear});
    }
    final existingDrops = router.usedWallDrops.get(wall.id);
    if (existingDrops != null) {
      final dropClear = radius * 2.0 + 24.0;
      for (a in existingDrops) blocked.push({lo: a - dropClear, hi: a + dropClear});
    }

    // Block all door and window openings with generous jamb margin.
    final openMargin = radius + 60.0;
    for (o in wall.openings) blocked.push({lo: o.along - openMargin, hi: o.along + o.width + openMargin});

    // Block every vertical stud, jamb and diagonal brace in this wall's resolved steel schedule.
    final wallFrame = router.framing.walls.find(rw -> rw.wall.id == wall.id && rw.storey.id == storey.id);
    if (wallFrame != null) {
      final relLow = lowZ - storey.elevation;
      final relHigh = highZ - storey.elevation;
      final studMargin = radius + 15.0;
      for (entry in wallFrame.schedule) {
        final c = entry.member.component;
        // Skip top and bottom horizontal tracks (which we clear via plenumZ and skirtingZ).
        if (c.height <= 80.0 && c.width > 120.0 && entry.member.braceRise == 0) continue;
        if (c.base + c.height < relLow - radius || c.base > relHigh + radius) continue;
        blocked.push({lo: c.along - studMargin, hi: c.along + c.width + studMargin});
      }
    }

    // Block any service boxes mounted on this wall.
    for (sb in router.plan.building.serviceBoxes) {
      if (sb.level != storey.id) continue;
      final sLo = wall.vertical ? (sb.y - wall.y - radius - 20.0) : (sb.x - wall.x - radius - 20.0);
      final sHi = wall.vertical ? (sb.y + sb.depth - wall.y + radius + 20.0) : (sb.x + sb.width - wall.x + radius
        + 20.0);
      final distAcross = wall.vertical ? Math.abs(sb.x + sb.width / 2.0 - wall.x) : Math.abs(sb.y + sb.depth / 2.0
        - wall.y);
      if (distAcross < wall.assembly.thickness + 50.0) blocked.push({lo: sLo, hi: sHi});
    }

    // Merge blocked intervals and find the free point closest to `preferredAlong`.
    blocked.sort((a, b) -> std.Comparison.compare(a.lo, b.lo));
    final merged:Array<{lo:Float, hi:Float}> = [];
    for (b in blocked) {
      if (merged.length == 0 || b.lo > merged[merged.length - 1].hi) merged.push(b);
      else merged[merged.length - 1] = {
        lo: merged[merged.length - 1].lo,
        hi: Math.max(merged[merged.length - 1].hi,
          b.hi)
      };
    }

    var bestAlong = Math.max(edgePad, Math.min(wall.length - edgePad, preferredAlong));
    var bestDist = Math.POSITIVE_INFINITY;
    var cursor = 0.0;
    for (b in merged) {
      if (b.lo > cursor + 2.0) {
        final cand = Math.max(cursor + 1.0, Math.min(b.lo - 1.0, preferredAlong));
        final d = Math.abs(cand - preferredAlong);
        if (d < bestDist) {
          bestDist = d;
          bestAlong = Math.round(cand);
        }
      }
      cursor = Math.max(cursor, b.hi);
    }
    return bestAlong;
  }

  internal static function loftPolicy(corridor:RoutingCorridor,
      overrideLoft:Null<RoutingCorridor>):{
        drop:Float,
        clearance:Float
      } {
    if (overrideLoft != null) {
      if (overrideLoft is LoftTrunk(d, c)) return {drop: d, clearance: c};
    }
    return switch corridor {
      case LoftTrunk(d, c): {drop: d, clearance: c};
      default: {drop: MepRouter.DEFAULT_LOFT_DROP, clearance: MepRouter.DEFAULT_GIRDER_CLEARANCE};
    };
  }

  internal static function loftZAt(router:MepRouter, storey:Storey, x:Float, y:Float, dropBelowCeilingMm:Float,
      _radius:Float):Float {
    final ceil = ceilingAt(router, storey, x, y);
    return Math.round(ceil - dropBelowCeilingMm);
  }

  internal static function ceilingAt(router:MepRouter, storey:Storey, x:Float, y:Float):Float {
    final storeyTop = storey.elevation * 1.0 + storey.clearHeight;
    var z = Math.POSITIVE_INFINITY;
    for (panel in storey.ceilings) {
      final p = panel.part;
      if (x >= p.x && x <= p.east() && y >= p.y && y <= p.north())
        z = Math.min(z, panel.base(storey.elevation) - (panel.ceiling?.board() ?? 0.0));
    }
    final rooms = [for (s in storey.spaces) s.id].concat([for (r in storey.polygons) r.id]);
    for (room in rooms) {
      for (part in router.plan.building.roomCeilings.get(room) ?? []) {
        if (PolygonRoom.contains(part.path, x, y)) z = Math.min(z, part.bottom);
      }
    }
    return z == Math.POSITIVE_INFINITY ? storeyTop : Math.min(z, storeyTop);
  }

  internal static function ceilingProbe(ep:ResolvedEndpoint):{x:Float, y:Float} {
    final wall = ep.wall;
    if (wall == null) return {x: ep.point.x, y: ep.point.y};
    return MepWallGeometry.wallAt(wall, ep.wallAlong, ep.wallSide, 10.0);
  }

  internal static function safePlenumZ(router:MepRouter, storey:Storey, wall:Wall, x:Float, y:Float,
      radius:Float):Float {
    final wallHead = storey.elevation * 1.0 + storey.clearHeight;
    var topTrackBottom = wallHead - 45.0;
    final wallFrame = router.framing.walls.find(rw -> rw.wall.id == wall.id && rw.storey.id == storey.id);
    if (wallFrame != null) {
      for (entry in wallFrame.schedule) {
        final c = entry.member.component;
        if (c.base > wall.length * 0 && c.base + c.height >= storey.clearHeight - 5.0 && c.height <= 90.0)
          topTrackBottom = Math.min(topTrackBottom, storey.elevation + c.base);
      }
    }
    final ceil = ceilingAt(router, storey, x, y);
    final highLimit = topTrackBottom - radius - 20.0;
    if (ceil + radius + 15.0 < highLimit) return Math.round((ceil + highLimit) / 2.0);
    return Math.round(highLimit);
  }
}

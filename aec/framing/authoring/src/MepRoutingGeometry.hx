package materia.framing.authoring;

import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.arch.ServiceReview.ServiceClash;
import materia.bim.core.OrientedBox as Box;
import materia.bim.core.PolygonRoom;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.framing.authoring.MepIntent.MepWaypoint;
import materia.framing.authoring.MepIntent.RoutingCorridor;
import materia.framing.authoring.MepRouter.GirderClearance;
import materia.framing.authoring.MepRouter.GirderHop;
import materia.framing.authoring.MepRouter.Pt3;
import materia.framing.authoring.MepRouter.ResolvedEndpoint;
import materia.framing.authoring.MepRouter.RoutingObstacle;
import materia.framing.authoring.MepRouter.SkirtingEntry;
import materia.framing.authoring.MepRouter.SlopeViolation;
import materia.framing.authoring.MepRouter.SpanHit;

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

/**
 * Orthogonal loft pathfinding, automatic girder/post hop clearance solver, wall drops,
 * skirting perimeter chains, clash/slope/clearance audits, and 3D spatial geometry helpers.
 */
internal class MepRoutingGeometry {
  // ---------------------------------------------------------------------------
  // Orthogonal loft routing & automatic girder / post hop engine
  // ---------------------------------------------------------------------------

  internal static function routeLoftSpan(ctx:LoftRouteContext, start:Pt3, end:Pt3, laneShift:Float):Pt3 {
    final router = ctx.router;
    final storey = ctx.storey;
    final radius = ctx.radius;
    final clearanceMm = ctx.clearanceMm;
    final hops = ctx.hops;
    final path = ctx.path;
    if (dist3(start, end) < 0.1) return start;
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
        cur = appendPt(cur, step, path);
      }
      cur = appendPt(cur, Pt3(cur.x, cur.y, z), path);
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
        final clashCount = countPolylineClashes(router, trialPts, radius)
          + countSelfOrRunOverlaps(router, path, trialPts, radius);
        final len = polylineLengthMm(trialPts);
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
      for (i in 1...chosenPts.length) cur = appendPt(cur, chosenPts[i], path);
      for (h in bestHops) hops.push(h);
    }
    return cur;
  }

  internal static function appendOrthogonalWithHops(ctx:LoftRouteContext, start:Pt3, target:Pt3):Pt3 {
    final storey = ctx.storey;
    final path = ctx.path;
    var cur = start;
    if (dist3(cur, target) < 0.1) {
      if (target.pinned) path[path.length - 1] = target;
      return target;
    }
    // Route horizontally at current Z (or target Z if starting below wall head) with girder hops, then step vertically.
    final wallHead = storey.elevation + storey.clearHeight;
    final horizZ = Math.max(cur.z, target.z) >= wallHead - 200.0 ? Math.max(cur.z, target.z) : cur.z;
    if (Math.abs(cur.z - horizZ) > 0.5) cur = appendPt(cur, Pt3(cur.x, cur.y, horizZ), path);
    if (Math.abs(cur.x - target.x) > 0.5 || Math.abs(cur.y - target.y) > 0.5) {
      cur = routeLoftSpan(ctx, cur, Pt3(target.x, target.y, horizZ), 0.0);
    }
    if (Math.abs(cur.z - target.z) > 0.5) cur = appendPt(cur, target, path);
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
      final d = segmentBoxDistance(a.x, a.y, z, b.x, b.y, z, obs.box);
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
          if (segmentHasNoClash(router, p0, p1, radius) && segmentHasNoClash(router, p1, p2, radius)
            && segmentHasNoClash(router, p2, p3, radius)) {
            result.push(p0);
            result.push(p1);
            result.push(p2);
            result.push(p3);
            final measuredClear = Math.min(segmentBoxDistance(p1.x, p1.y, p1.z, p2.x, p2.y, p2.z, primary.box),
              Math.min(segmentBoxDistance(p0.x, p0.y, p0.z, p1.x, p1.y, p1.z, primary.box),
              segmentBoxDistance(p2.x, p2.y, p2.z, p3.x, p3.y, p3.z, primary.box))) - radius;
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
          if (segmentHasNoClash(router, p0, p1, radius) && segmentHasNoClash(router, p1, p2, radius)
            && segmentHasNoClash(router, p2, p3, radius)) {
            result.push(p0);
            result.push(p1);
            result.push(p2);
            result.push(p3);
            final measuredClear = segmentBoxDistance(p1.x, p1.y, p1.z, p2.x, p2.y, p2.z, primary.box) - radius;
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

  // ---------------------------------------------------------------------------
  // Wall drops, skirting perimeter chains & stud/opening avoidance
  // ---------------------------------------------------------------------------

  internal static function approachWallDrop(ctx:LoftRouteContext, cur:Pt3, drop:WallDropTarget):Pt3 {
    final router = ctx.router;
    final radius = ctx.radius;
    final path = ctx.path;
    final dropRoom = wallAt(drop.wall, drop.safeAlong, drop.side, MepRouter.ROOM_EXIT_OFFSET);
    final directTop = Pt3(dropRoom.x, dropRoom.y, drop.trunkZ);
    final directBot = Pt3(dropRoom.x, dropRoom.y, drop.plenumZ);
    final directClean = segmentHasNoClash(router, directTop, directBot, radius)
      && loftPointClearOfTrusses(router, dropRoom.x, dropRoom.y, drop.trunkZ, radius)
      && segmentClearOfRuns(router, directTop, directBot, radius);
    if (directClean) {
      final at = routeLoftSpan(ctx, cur, directTop, drop.laneShift);
      return appendPt(at, directBot, path);
    }
    // Step down into the clear ceiling plenum inward from the sloped eave before approaching the wall face.
    var chosenInward = MepRouter.ROOM_EXIT_OFFSET + 600.0;
    for (step in 1...30) {
      final dist = MepRouter.ROOM_EXIT_OFFSET + step * 150.0;
      final q = wallAt(drop.wall, drop.safeAlong, drop.side, dist);
      final qTop = Pt3(q.x, q.y, drop.trunkZ);
      final qBot = Pt3(q.x, q.y, drop.plenumZ);
      if (segmentHasNoClash(router, qTop, qBot, radius) && segmentHasNoClash(router, qBot, directBot, radius)
        && loftPointClearOfTrusses(router, q.x, q.y, drop.trunkZ, radius)
        && segmentClearOfRuns(router, qTop, qBot, radius) && segmentClearOfRuns(router, qBot, directBot, radius)) {
        chosenInward = dist;
        break;
      }
    }
    final inward = wallAt(drop.wall, drop.safeAlong, drop.side, chosenInward);
    var at = routeLoftSpan(ctx, cur, Pt3(inward.x, inward.y, drop.trunkZ), drop.laneShift);
    at = appendPt(at, Pt3(inward.x, inward.y, drop.plenumZ), path);
    return appendPt(at, directBot, path);
  }

  /** Ensure a loft vertex sits strictly below sloped roof trusses/cassettes rather than wedged between two trusses. */
  internal static function loftPointClearOfTrusses(router:MepRouter, x:Float, y:Float, z:Float, radius:Float):Bool {
    final probe = 500.0;
    return segmentHasNoClash(router, Pt3(x - probe, y, z), Pt3(x + probe, y, z), radius)
      && segmentHasNoClash(router, Pt3(x, y - probe, z), Pt3(x, y + probe, z), radius);
  }

  internal static function recordWallDrop(router:MepRouter, wallId:String, along:Float):Void {
    final list = router.usedWallDrops.get(wallId);
    if (list == null) router.usedWallDrops.set(wallId, [along]);
    else list.push(along);
  }

  internal static function targetLoftEntry(target:ResolvedEndpoint, _trunkZ:Float, _radius:Float):{x:Float, y:Float} {
    final wall = target.wall;
    if (wall == null) return {x: target.point.x, y: target.point.y};
    final room = wallAt(wall, target.wallAlong, target.wallSide, MepRouter.ROOM_EXIT_OFFSET);
    return {x: room.x, y: room.y};
  }

  internal static function appendDropToEndpoint(router:MepRouter, cur:Pt3, target:ResolvedEndpoint,
      corridor:RoutingCorridor, radius:Float, path:Array<Pt3>):Void {
    final wall = target.wall;
    final endPt = endpointPt(target);
    if (wall == null) {
      if (Math.abs(cur.x - endPt.x) > 0.5 || Math.abs(cur.y - endPt.y) > 0.5)
        cur = appendPt(cur, Pt3(endPt.x, endPt.y, cur.z), path);
      appendPt(cur, endPt, path);
      return;
    }
    final storey = target.storey;
    final plenumZ = safePlenumZ(router, storey, wall, target.point.x, target.point.y, radius);
    final dropRoom = wallAt(wall, target.wallAlong, target.wallSide, MepRouter.ROOM_EXIT_OFFSET);
    if (Math.abs(cur.x - dropRoom.x) > 0.5 || Math.abs(cur.y - dropRoom.y) > 0.5)
      cur = appendPt(cur, Pt3(dropRoom.x, dropRoom.y, cur.z), path);

    switch corridor {
      case HollowSkirting(heightMm, insetMm):
        final skZ = resolveSkirtingZ(router, storey, heightMm, radius);
        final dropSpec = chooseSafeWallDrop(router, storey, {
          wall: wall,
          side: target.wallSide,
          preferredAlong: target.wallAlong,
          skirtingZ: skZ,
          insetMm: insetMm,
          trunkZ: cur.z,
          radius: radius
        });
        cur = appendPt(cur, Pt3(dropSpec.roomX, dropSpec.roomY, cur.z), path);
        cur = appendPt(cur, Pt3(dropSpec.roomX, dropSpec.roomY, dropSpec.plenumZ), path);
        cur = appendPt(cur, Pt3(dropSpec.shaftX, dropSpec.shaftY, dropSpec.plenumZ), path);
        cur = appendPt(cur, Pt3(dropSpec.shaftX, dropSpec.shaftY, skZ), path);
        cur = appendPt(cur, Pt3(dropSpec.skirtX, dropSpec.skirtY, skZ), path);
        final foot = wallAt(wall, target.wallAlong, target.wallSide, insetMm);
        cur = appendPt(cur, Pt3(foot.x, foot.y, skZ), path);
        cur = appendPt(cur, Pt3(endPt.x, endPt.y, skZ), path);
        appendPt(cur, endPt, path);
      default:
        // Drop outside wall top track -> step into wall stud bay -> drop vertically to device.
        final safeAlong = chooseSafeVerticalAlong(router, storey, {
          wall: wall,
          preferredAlong: target.wallAlong,
          lowZ: Math.min(endPt.z, plenumZ),
          highZ: plenumZ,
          radius: radius
        });
        final safeRoom = wallAt(wall, safeAlong, target.wallSide, MepRouter.ROOM_EXIT_OFFSET);
        if (Math.abs(safeAlong - target.wallAlong) > 0.5) {
          cur = appendPt(cur, Pt3(safeRoom.x, safeRoom.y, cur.z), path);
          cur = appendPt(cur, Pt3(safeRoom.x, safeRoom.y, plenumZ), path);
          final safeShaft = wallAt(wall, safeAlong, target.wallSide, target.wallOffset);
          cur = appendPt(cur, Pt3(safeShaft.x, safeShaft.y, plenumZ), path);
          cur = appendPt(cur, Pt3(safeShaft.x, safeShaft.y, endPt.z), path);
          appendPt(cur, endPt, path);
        } else {
          cur = appendPt(cur, Pt3(dropRoom.x, dropRoom.y, plenumZ), path);
          cur = appendPt(cur, Pt3(endPt.x, endPt.y, plenumZ), path);
          appendPt(cur, endPt, path);
        }
    }
  }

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

  internal static function makeSpaceSkirtingEntry(storey:Storey, space:Space, ep:ResolvedEndpoint,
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
        if (dist > 1.0 && dist < forward - 1.0) at = appendPt(at, Pt3(c.x, c.y, z), path);
      }
    } else if (!goForward && backward > 1.0) {
      for (rev in 0...4) {
        final c = corners[3 - rev];
        final dist = (s0 - c.s + perim) % perim;
        if (dist > 1.0 && dist < backward - 1.0) at = appendPt(at, Pt3(c.x, c.y, z), path);
      }
    }
    return appendOrthogonalXY(at, targetX, targetY, z, path);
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
    final endPt = endpointPt(entry.endpoint);
    final dx = entry.cavityX - foot.x;
    final dy = entry.cavityY - foot.y;
    final stepDist = Math.sqrt(dx * dx + dy * dy);
    var cur = foot;
    if (stepDist > 0.5 && stepDist < entry.endpoint.spec.diameterMm + 2.0) {
      // Flush wall-face device: rise straight from the skirting foot before stepping back onto the wall face.
      cur = appendPt(cur, Pt3(foot.x, foot.y, endPt.z), path);
      appendPt(cur, endPt, path);
      return;
    }
    if (stepDist > 0.5) cur = appendPt(cur, Pt3(entry.cavityX, entry.cavityY, skirtingZ), path);
    appendPt(cur, endPt, path);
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
    final room = wallAt(wall, safeAlong, side, MepRouter.ROOM_EXIT_OFFSET);
    final skirt = wallAt(wall, safeAlong, side, insetMm);
    // Prefer dropping inside the wall cavity between studs when the cavity is wide enough and clash-free.
    final faceDepth = side > 0 ? wall.faceDepth(true) : wall.faceDepth(false);
    final cavityDepth = wall.assembly.coreThickness > 2 * radius + 20.0
      ? Math.round(-(faceDepth - wall.assembly.coreThickness / 4)) * 1.0 : insetMm;
    final cavity = wallAt(wall, safeAlong, side, cavityDepth);
    final cavityClean = segmentHasNoClash(router, Pt3(room.x, room.y, plenumZ),
      Pt3(cavity.x, cavity.y, plenumZ), radius)
      && segmentHasNoClash(router, Pt3(cavity.x, cavity.y, plenumZ), Pt3(cavity.x, cavity.y, skirtingZ), radius)
      && segmentHasNoClash(router, Pt3(cavity.x, cavity.y, skirtingZ), Pt3(skirt.x, skirt.y, skirtingZ),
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

  // ---------------------------------------------------------------------------
  // Built-in verification (clashes, gravity slopes, girder clearances)
  // ---------------------------------------------------------------------------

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

  // ---------------------------------------------------------------------------
  // Geometry & helper utilities
  // ---------------------------------------------------------------------------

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

  internal static function ceilingProbe(ep:ResolvedEndpoint):{x:Float, y:Float} {
    final wall = ep.wall;
    if (wall == null) return {x: ep.point.x, y: ep.point.y};
    return wallAt(wall, ep.wallAlong, ep.wallSide, 10.0);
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

  internal static function segmentHasNoClash(router:MepRouter, a:Pt3, b:Pt3, radius:Float):Bool {
    if (dist3(a, b) < 0.05) return true;
    for (obs in router.obstacles) {
      if (obs.role == "service-box") continue;
      if (!nearSegment({x: a.x, y: a.y, z: a.z}, {x: b.x, y: b.y, z: b.z}, radius, obs)) continue;
      if (segmentBoxDistance(a.x, a.y, a.z, b.x, b.y, b.z, obs.box) < radius - 0.05) return false;
    }
    return true;
  }

  internal static function segmentClearOfRuns(router:MepRouter, a:Pt3, b:Pt3, radius:Float):Bool {
    if (dist3(a, b) < 0.05) return true;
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
      if (dist3(a, b) < 0.05) continue;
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
      if (dist3(a, b) < 0.05) continue;
      final s = ServiceSegment("trial", "trial", "electrical", Math.round(radius * 2), i,
        ServicePoint("", "", "", i == 1 && existing.length > 0 ? existing[existing.length - 1].id : 't${i - 1}', "",
        "", a.x, a.y, a.z, ""),
        ServicePoint("", "", "", 't$i', "", "", b.x, b.y, b.z, ""));
      for (j in 1...existing.length) {
        final ea = existing[j - 1];
        final eb = existing[j];
        if (dist3(ea, eb) < 0.05) continue;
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

  internal static function wallDefaultSide(w:Wall):Int {
    final positive = w.owner == "" ? !w.exteriorPositive : (w.face == "east" || w.face == "south");
    return positive ? 1 : -1;
  }

  internal static function wallAt(w:Wall, along:Float, side:Int, offset:Float):{x:Float, y:Float} {
    final ux = w.vertical ? 0.0 : 1.0, uy = w.vertical ? 1.0 : 0.0;
    final v = side > 0 ? w.faceDepth(true) + offset : -w.faceDepth(false) - offset;
    return {x: w.x + ux * along - uy * v, y: w.y + uy * along + ux * v};
  }

  internal static function projectAlongWall(w:Wall, x:Float, y:Float):Float {
    final raw = w.vertical ? (y - w.y) : (x - w.x);
    return Math.max(0.0, Math.min(w.length * 1.0, raw));
  }

  internal static function wallSideTowardSpace(storey:Storey, w:Wall, spaceId:String):Int {
    for (s in [1, -1]) {
      final probe = wallAt(w, w.length / 2.0, s, 5.0);
      if (roomAt(storey, probe.x, probe.y) == spaceId) return s;
    }
    return wallDefaultSide(w);
  }

  internal static function nearestWallForSpace(storey:Storey, space:Space, x:Float, y:Float):Wall {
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

  internal static function perimeterCoord(space:Space, x:Float, y:Float):Float {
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

  static function polylineLengthMm(pts:Array<Pt3>):Float {
    var sum = 0.0;
    for (i in 1...pts.length) sum += dist3(pts[i - 1], pts[i]);
    return sum;
  }

  internal static function roundCoord(v:Float):Float return v.roundTo(2);

  static function nearSegment(a:{x:Float, y:Float, z:Float}, b:{x:Float, y:Float, z:Float}, radius:Float,
      obs:RoutingObstacle):Bool
    return Math.min(a.x, b.x) - radius < obs.maxX && Math.max(a.x, b.x) + radius > obs.minX
      && Math.min(a.y, b.y) - radius < obs.maxY && Math.max(a.y, b.y) + radius > obs.minY
      && Math.min(a.z, b.z) - radius < obs.maxZ && Math.max(a.z, b.z) + radius > obs.minZ;

  /** Exact minimum distance from segment (a, b) to convex OrientedBox via ternary search, matching `ServiceReview`. */
  static function segmentBoxDistance(ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float, box:Box):Float {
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

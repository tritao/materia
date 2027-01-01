package materia.mep;

import materia.bim.core.ServiceFrame;
import materia.bim.core.Storey;
import materia.mep.MepIntent.PipeIntent;
import materia.mep.MepIntent.RoutingCorridor;
import materia.mep.MepRouter.GirderHop;
import materia.mep.MepRouter.Pt3;
import materia.mep.MepRouter.ResolvedEndpoint;

/** Gravity and pressurized pipe runs. */
internal class MepPipePlanner {
  internal static function routePipe(router:MepRouter, pipe:PipeIntent):Result<Void, String> {
    final allowed = ["cold", "hot", "waste", "rain", "refrigerant", "condensate", "extract"];
    if (!allowed.contains(pipe.system))
      return Err('Unsupported pipe system "${pipe.system}" on pipe #${pipe.id}');
    if (pipe.diameterMm <= 0) return Err('Pipe #${pipe.id} diameter must be positive');
    final from = router.endpointsById.get(pipe.fromId);
    if (from == null) return Err('Unknown start endpoint #${pipe.fromId} on pipe #${pipe.id}');
    final to = router.endpointsById.get(pipe.toId);
    if (to == null) return Err('Unknown end endpoint #${pipe.toId} on pipe #${pipe.id}');
    if (from.storey.id != to.storey.id)
      return Err('Pipe #${pipe.id} spans levels #${from.storey.id} and #${to.storey.id}');

    final isGravity = pipe.system == "waste" || pipe.system == "condensate" || pipe.system == "rain";
    final minSlope = pipe.minSlopePercent ?? (if (isGravity) 1.0 else 0.0);
    if (isGravity || minSlope > 0) return routeGravityPipe(router, pipe, from, to, minSlope);
    return routePressurizedPipe(router, pipe, from, to);
  }

  static function routeGravityPipe(router:MepRouter, pipe:PipeIntent, from:ResolvedEndpoint, to:ResolvedEndpoint,
      minSlopePercent:Float):Result<Void, String> {
    if (to.point.z >= from.point.z)
      return Err('Gravity ${pipe.system} pipe #${pipe.id} cannot run uphill or flat (from z=${from.point.z}mm to z=${to.point.z}mm)');
    final storey = from.storey;
    final label = pipe.label == "" ? pipe.id : pipe.label;
    final corridorName = MepRoutingGeometry.corridorTag(pipe.corridor);

    // Pinned via waypoints are preserved verbatim and strictly validated for monotonic gravity slope.
    if (pipe.via.length > 0) {
      final path:Array<Pt3> = [MepRoutingGeometry.endpointPt(from)];
      var prev = path[0];
      for (vw in pipe.via) {
        final next = MepRoutingGeometry.waypointPt(vw);
        if (next.z >= prev.z)
          return Err('Gravity ${pipe.system} pipe #${pipe.id} via waypoint climbs or is flat (${prev.z}mm -> ${next.z}mm)');
        final h = Math.sqrt((next.x - prev.x) * (next.x - prev.x) + (next.y - prev.y) * (next.y - prev.y));
        if (h > 1e-3 && (prev.z - next.z) / h * 100.0 < minSlopePercent - 1e-6)
          return Err('Gravity ${pipe.system} pipe #${pipe.id} via segment falls below ${minSlopePercent}% slope');
        path.push(next);
        prev = next;
      }
      final endPt = MepRoutingGeometry.endpointPt(to);
      if (endPt.z >= prev.z)
        return Err('Gravity ${pipe.system} pipe #${pipe.id} final segment climbs or is flat (${prev.z}mm -> ${endPt.z}mm)');
      final lastH = Math.sqrt((endPt.x - prev.x) * (endPt.x - prev.x) + (endPt.y - prev.y) * (endPt.y - prev.y));
      if (lastH > 1e-3 && (prev.z - endPt.z) / lastH * 100.0 < minSlopePercent - 1e-6)
        return Err('Gravity ${pipe.system} pipe #${pipe.id} final segment falls below ${minSlopePercent}% slope');
      path.push(endPt);
      router.runs.push(router.finalizeRun({
        id: pipe.id,
        label: label,
        system: pipe.system,
        diameterMm: pipe.diameterMm,
        level: storey.id,
        corridor: corridorName
      }, path, [], false));
      router.requiredSlopeByRun.set(pipe.id, minSlopePercent);
      return Ok();
    }

    // Build orthogonal XY polyline according to corridor policy.
    final xy = buildPipeXY(router, storey, from, to, pipe.corridor, pipe.diameterMm / 2);
    var totalHoriz = 0.0;
    for (i in 1...xy.length) {
      totalHoriz += Math.sqrt((xy[i].x - xy[i - 1].x) * (xy[i].x - xy[i - 1].x)
        + (xy[i].y - xy[i - 1].y) * (xy[i].y - xy[i - 1].y));
    }

    final availableFall = from.point.z - to.point.z;
    final requiredFall = totalHoriz * (minSlopePercent / 100.0);
    if (totalHoriz > 1e-3 && availableFall < requiredFall - 1e-6)
      return Err('Gravity ${pipe.system} pipe #${pipe.id} requires ${Math.round(requiredFall)}mm drop for ${minSlopePercent}% slope over ${Math.round(totalHoriz)}mm, but only ${Math.round(availableFall)}mm is available');

    final path:Array<Pt3> = [MepRoutingGeometry.endpointPt(from)];
    if (totalHoriz <= 1e-3) {
      path.push(MepRoutingGeometry.endpointPt(to));
    } else {
      // Choose starting elevation of the sloped horizontal run.
      final targetRunZ = switch pipe.corridor {
        case UnderSlab(depthMm): storey.elevation - depthMm;
        case ServiceChase(_), WallCavity, HollowSkirting(_, _), LoftTrunk(_, _): from.point.z;
      };
      var runStartZ = Math.min(from.point.z, Math.max(targetRunZ, to.point.z + requiredFall));
      if (runStartZ < from.point.z - 0.5) {
        if (runStartZ < to.point.z + requiredFall) runStartZ = to.point.z + requiredFall;
        if (runStartZ > from.point.z) runStartZ = from.point.z;
        if (runStartZ < from.point.z - 0.5) path.push(Pt3(xy[0].x, xy[0].y, runStartZ));
      }

      // Compute gentle, monotonic slope >= minSlopePercent leaving headroom for a clean terminal vertical drop when available.
      final remainingFall = runStartZ - to.point.z;
      final preferredSlope = Math.max(minSlopePercent, 2.0);
      final preferredFall = totalHoriz * (preferredSlope / 100.0);
      final horizFall = if (remainingFall > preferredFall + 10.0) preferredFall
        else if (remainingFall > requiredFall + 1.0) Math.max(requiredFall, remainingFall * 0.5)
        else remainingFall;
      final effectiveSlope = horizFall / totalHoriz;

      var curZ = runStartZ;
      for (i in 1...xy.length) {
        final dx = xy[i].x - xy[i - 1].x;
        final dy = xy[i].y - xy[i - 1].y;
        final segH = Math.sqrt(dx * dx + dy * dy);
        if (segH < 0.05) continue;
        final isLastHoriz = i == xy.length - 1;
        var nextZ = curZ - segH * effectiveSlope;
        if (nextZ >= curZ - 0.5) nextZ = Math.max(to.point.z, curZ - Math.max(1.0, segH * minSlopePercent / 100.0));
        if (nextZ < to.point.z) nextZ = to.point.z;
        // Snap cleanly to integer mm when slope still satisfies minSlopePercent.
        final snapped = Math.floor(nextZ);
        if (snapped >= to.point.z && (curZ - snapped) / segH * 100.0 >= minSlopePercent - 1e-6 && snapped < curZ)
          nextZ = snapped;
        if (isLastHoriz && Math.abs(nextZ - to.point.z) < 0.5) nextZ = to.point.z;
        curZ = nextZ;
        if (isLastHoriz && Math.abs(curZ - to.point.z) < 1e-4) path.push(MepRoutingGeometry.endpointPt(to));
        else path.push(Pt3(xy[i].x, xy[i].y, curZ));
      }
      final last = path[path.length - 1];
      if (MepRoutingGeometry.dist3(last, MepRoutingGeometry.endpointPt(to)) > 0.05)
        path.push(MepRoutingGeometry.endpointPt(to));
    }

    router.runs.push(router.finalizeRun({
      id: pipe.id,
      label: label,
      system: pipe.system,
      diameterMm: pipe.diameterMm,
      level: storey.id,
      corridor: corridorName
    }, path, [], false));
    router.requiredSlopeByRun.set(pipe.id, minSlopePercent);
    return Ok();
  }

  static function routePressurizedPipe(router:MepRouter, pipe:PipeIntent, from:ResolvedEndpoint,
      to:ResolvedEndpoint):Result<Void, String> {
    final storey = from.storey;
    final label = pipe.label == "" ? pipe.id : pipe.label;
    final radius = pipe.diameterMm / 2;
    final corridorName = MepRoutingGeometry.corridorTag(pipe.corridor);
    final hops:Array<GirderHop> = [];
    final path:Array<Pt3> = [MepRoutingGeometry.endpointPt(from)];
    var cur = path[0];

    if (pipe.via.length > 0) {
      final clearance = switch pipe.corridor {
        case LoftTrunk(_, c): c;
        default: MepRouter.DEFAULT_GIRDER_CLEARANCE;
      };
      final pipeCtx = {
        router: router,
        storey: storey,
        radius: radius,
        clearanceMm: clearance,
        hops: hops,
        path: path
      };
      for (vw in pipe.via) {
        final vPt = MepRoutingGeometry.waypointPt(vw);
        cur = MepLoftGeometry.appendOrthogonalWithHops(pipeCtx, cur, vPt);
      }
      cur = MepLoftGeometry.appendOrthogonalWithHops(pipeCtx, cur, MepRoutingGeometry.endpointPt(to));
      router.runs.push(router.finalizeRun({
        id: pipe.id,
        label: label,
        system: pipe.system,
        diameterMm: pipe.diameterMm,
        level: storey.id,
        corridor: corridorName
      }, path, hops, false));
      router.requiredClearanceByRun.set(pipe.id, clearance);
      return Ok();
    }

    switch pipe.corridor {
      case LoftTrunk(dropMm, clearanceMm):
        final trunkZ = MepLoftGeometry.loftZAt(router, storey, (from.point.x + to.point.x) / 2,
          (from.point.y + to.point.y) / 2, dropMm, radius);
        final startLoft = MepLoftGeometry.targetLoftEntry(from, trunkZ, radius);
        if (from.wall != null && from.wallOffset < 0) {
          final pz = MepLoftGeometry.safePlenumZ(router, storey, from.wall, from.point.x, from.point.y, radius);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(from.point.x, from.point.y, pz), path);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(startLoft.x, startLoft.y, pz), path);
        } else if (Math.abs(startLoft.x - cur.x) > 0.5 || Math.abs(startLoft.y - cur.y) > 0.5) {
          cur = MepRoutingGeometry.appendPt(cur, Pt3(startLoft.x, startLoft.y, cur.z), path);
        }
        cur = MepRoutingGeometry.appendPt(cur, Pt3(startLoft.x, startLoft.y, trunkZ), path);
        final endLoft = MepLoftGeometry.targetLoftEntry(to, trunkZ, radius);
        cur = MepLoftGeometry.routeLoftSpan({
          router: router,
          storey: storey,
          radius: radius,
          clearanceMm: clearanceMm,
          hops: hops,
          path: path
        }, cur, Pt3(endLoft.x, endLoft.y, trunkZ), 0.0);
        MepLoftGeometry.appendDropToEndpoint(router, cur, to, pipe.corridor, radius, path);
        router.requiredClearanceByRun.set(pipe.id, clearanceMm);
      case ServiceChase(wallId):
        final xy = buildPipeXY(router, storey, from, to, ServiceChase(wallId), radius);
        final runZ = Math.min(from.point.z, to.point.z);
        if (Math.abs(cur.z - runZ) > 0.5) cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, runZ), path);
        for (i in 1...xy.length) cur = MepRoutingGeometry.appendPt(cur, Pt3(xy[i].x, xy[i].y, runZ), path);
        cur = MepRoutingGeometry.appendPt(cur, MepRoutingGeometry.endpointPt(to), path);
      case UnderSlab(depthMm):
        final slabZ = storey.elevation - depthMm;
        cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, slabZ), path);
        final xy = buildPipeXY(router, storey, from, to, UnderSlab(depthMm), radius);
        for (i in 1...xy.length) cur = MepRoutingGeometry.appendPt(cur, Pt3(xy[i].x, xy[i].y, slabZ), path);
        cur = MepRoutingGeometry.appendPt(cur, MepRoutingGeometry.endpointPt(to), path);
      case HollowSkirting(heightMm, insetMm):
        final skZ = MepWallGeometry.resolveSkirtingZ(router, storey, heightMm, radius);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, skZ), path);
        final xy = buildPipeXY(router, storey, from, to, HollowSkirting(heightMm, insetMm), radius);
        for (i in 1...xy.length) cur = MepRoutingGeometry.appendPt(cur, Pt3(xy[i].x, xy[i].y, skZ), path);
        cur = MepRoutingGeometry.appendPt(cur, MepRoutingGeometry.endpointPt(to), path);
      case WallCavity:
        // Direct orthogonal transition (e.g. AC refrigerant through wall at indoor height, then vertical drop outside).
        final xy = buildPipeXY(router, storey, from, to, WallCavity, radius);
        for (i in 1...xy.length) cur = MepRoutingGeometry.appendPt(cur, Pt3(xy[i].x, xy[i].y, from.point.z), path);
        cur = MepRoutingGeometry.appendPt(cur, MepRoutingGeometry.endpointPt(to), path);
    }

    router.runs.push(router.finalizeRun({
      id: pipe.id,
      label: label,
      system: pipe.system,
      diameterMm: pipe.diameterMm,
      level: storey.id,
      corridor: corridorName
    }, path, hops, false));
    return Ok();
  }

  static function buildPipeXY(router:MepRouter, storey:Storey, from:ResolvedEndpoint, to:ResolvedEndpoint,
      corridor:RoutingCorridor, radius:Float):Array<{
        x:Float,
        y:Float
      }> {
    final ax = from.point.x, ay = from.point.y, bx = to.point.x, by = to.point.y;
    if (corridor is ServiceChase(wallId)) {
      final frame = findServiceFrameOnWall(router, storey, wallId);
      if (frame != null) {
        final chaseCoord = serviceFramePipeCoord(router, frame, radius);
        if (frame.alongX()) {
          return MepRoutingGeometry.dedupXY([
            {x: ax, y: ay},
            {x: ax, y: chaseCoord},
            {x: bx, y: chaseCoord},
            {x: bx, y: by}
          ]);
        }
        return MepRoutingGeometry.dedupXY([
          {x: ax, y: ay},
          {x: chaseCoord, y: ay},
          {x: chaseCoord, y: by},
          {x: bx, y: by}
        ]);
      }
      final wall = storey.walls.find(w -> w.id == wallId || router.plan.wallBlock(w.id)?.id == wallId);
      if (wall != null) {
        final face = MepWallGeometry.wallAt(wall, 0.0, MepWallGeometry.wallDefaultSide(wall), radius + 15.0);
        if (wall.vertical) {
          return MepRoutingGeometry.dedupXY([
            {x: ax, y: ay},
            {x: face.x, y: ay},
            {x: face.x, y: by},
            {x: bx, y: by}
          ]);
        }
        return MepRoutingGeometry.dedupXY([
          {x: ax, y: ay},
          {x: ax, y: face.y},
          {x: bx, y: face.y},
          {x: bx, y: by}
        ]);
      }
    }
    if (Math.abs(ax - bx) < 0.5 || Math.abs(ay - by) < 0.5)
      return MepRoutingGeometry.dedupXY([{x: ax, y: ay}, {x: bx, y: by}]);
    // Choose the orthogonal L-bend that stays cleaner of framing obstacles.
    final c1 = MepRoutingGeometry.dedupXY([{x: ax, y: ay}, {x: bx, y: ay}, {x: bx, y: by}]);
    final c2 = MepRoutingGeometry.dedupXY([{x: ax, y: ay}, {x: ax, y: by}, {x: bx, y: by}]);
    final z = Math.min(from.point.z, to.point.z);
    final h1 = MepClearance.countXYClashes(router, c1, z, radius);
    final h2 = MepClearance.countXYClashes(router, c2, z, radius);
    return h1 <= h2 ? c1 : c2;
  }

  static function findServiceFrameOnWall(router:MepRouter, storey:Storey, wallId:String):Null<ServiceFrame> {
    final wall = storey.walls.find(w -> w.id == wallId || router.plan.wallBlock(w.id)?.id == wallId);
    if (wall == null) return null;
    for (sf in router.plan.building.serviceFrames) {
      if (sf.level != storey.id) continue;
      if (sf.alongX() != !wall.vertical) continue;
      final cx = sf.x + sf.width / 2.0;
      final cy = sf.y + sf.depth / 2.0;
      final dist = wall.vertical ? Math.abs(cx - wall.x) : Math.abs(cy - wall.y);
      if (dist <= wall.assembly.thickness + sf.reach() + 50.0) return sf;
    }
    return null;
  }

  static function serviceFramePipeCoord(router:MepRouter, sf:ServiceFrame, radius:Float):Float {
    // Pipes run behind the steel posts/rails (away from the room-facing `sf.face`).
    final steel = router.framing.serviceFrames.find(s -> s.spec.id == sf.id);
    final pipeZone = steel?.pipeSpace() ?? sf.reach() * 0.5;
    final offset = Math.max(radius + 5.0, pipeZone / 2.0);
    return switch sf.face {
      case North: sf.y + offset;
      case South: sf.y + sf.depth - offset;
      case East: sf.x + offset;
      case West: sf.x + sf.width - offset;
    };
  }
}

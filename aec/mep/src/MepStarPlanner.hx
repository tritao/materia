package materia.mep;

import materia.mep.MepIntent.CircuitIntent;
import materia.mep.MepRouter.GirderHop;
import materia.mep.MepRouter.Pt3;
import materia.mep.MepRouter.ResolvedEndpoint;

private typedef CabinetTapExit = {
  final slot:Int;
  final trunkZ:Float;
  final radius:Float;
}

/** Dedicated star conduits from a board or cabinet to each target. */
internal class MepStarPlanner {
  internal static function routeStarCircuit(router:MepRouter, circuit:CircuitIntent, source:ResolvedEndpoint,
      targets:Array<ResolvedEndpoint>):Result<Void, String> {
    final storey = source.storey;
    final loft = MepLoftGeometry.loftPolicy(circuit.corridor, circuit.loftTrunk);
    final labelBase = circuit.label == "" ? circuit.id : circuit.label;
    final radius = circuit.diameterMm / 2;
    final lanePitch = circuit.diameterMm + 16.0;
    final n = targets.length;
    final corridorName = MepRoutingGeometry.corridorTag(circuit.corridor);
    final totalUpward = router.starTotalUpward.get(source.point.id) ?? n;

    for (k in 0...n) {
      final target = targets[k];
      final runId = n == 1 ? circuit.id : '${circuit.id}_${k + 1}';
      final runLabel = n == 1 ? labelBase : '$labelBase - ${target.point.label}';

      if (isDownwardWallEntry(source, target)) {
        final exitZ = storey.elevation + 200.0;
        final path:Array<Pt3> = [MepRoutingGeometry.endpointPt(source)];
        var cur = path[0];
        cur = MepRoutingGeometry.appendPt(cur, Pt3(source.point.x, source.point.y, exitZ), path);
        cur = MepRoutingGeometry.appendOrthogonalXY(cur, target.point.x, target.point.y, exitZ, path);
        MepRoutingGeometry.appendPt(cur, MepRoutingGeometry.endpointPt(target), path);
        router.runs.push(router.finalizeRun({
          id: runId,
          label: runLabel,
          system: circuit.system,
          diameterMm: circuit.diameterMm,
          level: storey.id,
          corridor: "wall-entry"
        }, path, [], false));
        continue;
      }

      final slot = router.starBusNext.get(source.point.id) ?? 0;
      router.starBusNext.set(source.point.id, slot + 1);

      final hops:Array<GirderHop> = [];
      final laneShift = (slot - (totalUpward - 1) / 2.0) * lanePitch;
      final srcCeilPt = MepLoftGeometry.ceilingProbe(source);
      final tgtCeilPt = MepLoftGeometry.ceilingProbe(target);
      final baseTrunkZ = MepLoftGeometry.loftZAt(router, storey, (srcCeilPt.x + tgtCeilPt.x) / 2,
        (srcCeilPt.y + tgtCeilPt.y) / 2, loft.drop, radius);

      // Direct ceiling-plenum route for roof entries located in the same room above ceiling without crossing loft trunks.
      if (target.point.device == "roof-entry" && target.wall == null && target.spaceId == source.spaceId
        && totalUpward > 3 && source.wall != null) {
        final tap = ensureStarCabinetTap(router, circuit, source, slot, totalUpward);
        final path:Array<Pt3> = [tap.pt];
        final wall = source.wall;
        final plenumZ = MepLoftGeometry.safePlenumZ(router, storey, wall, tap.pt.x, tap.pt.y, radius);
        var cur = MepRoutingGeometry.appendPt(tap.pt, Pt3(tap.pt.x, tap.pt.y, plenumZ), path);
        final stepPt = wall.vertical ? Pt3(target.point.x, cur.y, plenumZ) : Pt3(cur.x, target.point.y,
          plenumZ);
        cur = MepRoutingGeometry.appendPt(cur, stepPt, path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(target.point.x, target.point.y, plenumZ), path);
        MepRoutingGeometry.appendPt(cur, MepRoutingGeometry.endpointPt(target), path);
        router.runs.push(router.finalizeRun({
          id: runId,
          label: runLabel,
          system: circuit.system,
          diameterMm: circuit.diameterMm,
          level: storey.id,
          corridor: corridorName
        }, path, hops, false));
        router.requiredClearanceByRun.set(runId, loft.clearance);
        continue;
      }

      final zPitch = Math.max(34.0, circuit.diameterMm + 12.0);
      final candidateZs:Array<Float> = if (totalUpward <= 3 && router.highestLoftTopZ <= 0.0) {
        [baseTrunkZ + slot * (circuit.diameterMm + 12.0)];
      } else {
        [for (step in 0...14) baseTrunkZ + step * zPitch];
      };

      final targetWall = target.wall;
      var safeAlong = target.wallAlong;
      var targetPlenumZ = 0.0;
      if (targetWall != null) {
        targetPlenumZ = MepLoftGeometry.safePlenumZ(router, storey, targetWall, target.point.x, target.point.y,
          radius);
        safeAlong = MepLoftGeometry.chooseSafeVerticalAlong(router, storey, {
          wall: targetWall,
          preferredAlong: target.wallAlong,
          lowZ: Math.min(target.point.z, targetPlenumZ),
          highZ: targetPlenumZ,
          radius: radius
        });
      }

      var bestPath:Array<Pt3> = [];
      var bestHops:Array<GirderHop> = [];
      var bestClashes = 2147483647;
      var chosenTrunkZ = candidateZs[0];

      final tapInfo = totalUpward > 3 && source.wall != null
        ? ensureStarCabinetTap(router, circuit, source, slot, totalUpward) : null;

      for (candZ in candidateZs) {
        final trialHops:Array<GirderHop> = [];
        final trialPath:Array<Pt3> = [];
        var cursor:Pt3;
        if (tapInfo != null) {
          trialPath.push(tapInfo.pt);
          cursor = cabinetTapExitSequence(router, source, tapInfo, {slot: slot, trunkZ: candZ, radius: radius},
            trialPath);
        } else {
          trialPath.push(MepRoutingGeometry.endpointPt(source));
          cursor = MepCircuitPlanner.cabinetExitSequence(router, source, {
            index: slot,
            total: totalUpward,
            lanePitch: lanePitch,
            trunkZ: candZ,
            radius: radius
          }, trialPath);
        }

        final trialCtx = {
          router: router,
          storey: storey,
          radius: radius,
          clearanceMm: loft.clearance,
          hops: trialHops,
          path: trialPath
        };
        // Honour any pinned via waypoints verbatim.
        for (vw in circuit.via) {
          final vPt = MepRoutingGeometry.waypointPt(vw);
          cursor = MepLoftGeometry.appendOrthogonalWithHops(trialCtx, cursor, vPt);
        }

        // Drop cleanly from loft to target device (stepping down before sloped eaves when needed).
        if (targetWall != null) {
          cursor = MepLoftGeometry.approachWallDrop(trialCtx, cursor, {
            wall: targetWall,
            side: target.wallSide,
            safeAlong: safeAlong,
            plenumZ: targetPlenumZ,
            trunkZ: candZ,
            laneShift: laneShift
          });
          final endPt = MepRoutingGeometry.endpointPt(target);
          if (Math.abs(safeAlong - target.wallAlong) > 0.5) {
            final safeShaft = MepWallGeometry.wallAt(targetWall, safeAlong, target.wallSide, target.wallOffset);
            cursor = MepRoutingGeometry.appendPt(cursor, Pt3(safeShaft.x, safeShaft.y, targetPlenumZ), trialPath);
            cursor = MepRoutingGeometry.appendPt(cursor, Pt3(safeShaft.x, safeShaft.y, endPt.z), trialPath);
            MepRoutingGeometry.appendPt(cursor, endPt, trialPath);
          } else {
            cursor = MepRoutingGeometry.appendPt(cursor, Pt3(endPt.x, endPt.y, targetPlenumZ), trialPath);
            MepRoutingGeometry.appendPt(cursor, endPt, trialPath);
          }
        } else {
          final targetDrop = MepLoftGeometry.targetLoftEntry(target, candZ, radius);
          final midTarget = Pt3(targetDrop.x, targetDrop.y, candZ);
          cursor = MepLoftGeometry.routeLoftSpan(trialCtx, cursor, midTarget, laneShift);
          MepLoftGeometry.appendDropToEndpoint(router, cursor, target, circuit.corridor, radius, trialPath);
        }

        final clashCount = MepClearance.countPolylineClashes(router, trialPath, radius)
          + MepClearance.countSelfOrRunOverlaps(router, [], trialPath, radius);
        if (clashCount < bestClashes) {
          bestClashes = clashCount;
          bestPath = trialPath;
          bestHops = trialHops;
          chosenTrunkZ = candZ;
          if (clashCount == 0) break;
        }
      }

      if (targetWall != null) MepLoftGeometry.recordWallDrop(router, targetWall.id, safeAlong);
      if (chosenTrunkZ + radius > router.highestLoftTopZ) router.highestLoftTopZ = chosenTrunkZ + radius;

      final built = router.finalizeRun({
        id: runId,
        label: runLabel,
        system: circuit.system,
        diameterMm: circuit.diameterMm,
        level: storey.id,
        corridor: corridorName
      }, bestPath, bestHops, false);
      router.runs.push(built);
      router.requiredClearanceByRun.set(runId, loft.clearance);
    }
    return Ok();
  }

  internal static function isDownwardWallEntry(source:ResolvedEndpoint, target:ResolvedEndpoint):Bool
    return target.point.device == "street-entry"
      || (target.wall != null && source.wall != null && target.wall.id == source.wall.id
      && target.point.z < source.point.z - 50.0);

  static function ensureStarCabinetTap(router:MepRouter, circuit:CircuitIntent, source:ResolvedEndpoint, slot:Int,
      totalUpward:Int):{
        pt:Pt3,
        along:Float
      } {
    final cached = router.starBusTaps.get(source.point.id);
    if (cached != null) return cached[slot < cached.length ? slot : cached.length - 1];
    final wall = source.wall;
    if (wall == null) return {pt: MepRoutingGeometry.endpointPt(source), along: source.wallAlong};
    final storey = source.storey;
    final maxDia = Math.max(circuit.diameterMm, router.starMaxDiameter.get(source.point.id) ?? circuit.diameterMm);
    final margin = maxDia / 2.0 + 6.0;
    final probe = MepWallGeometry.wallAt(wall, source.wallAlong, source.wallSide, -20.0);
    final box = router.plan.building.serviceBoxes.find(b -> b.level == storey.id
      && b.holds(probe.x, probe.y, b.z + 10));
    final minA = if (box != null)(if (wall.vertical)(box.y - wall.y + margin) else (box.x - wall.x + margin))
      else Math.max(80.0, source.wallAlong - 200.0);
    final maxA = if (box != null)(if (wall.vertical)(box.y + box.depth - wall.y - margin)
      else (box.x + box.width - wall.x - margin)) else Math.min(wall.length - 80.0, source.wallAlong + 200.0);
    final leftCount = Math.floor((totalUpward - 1) / 2.0);
    final rightCount = totalUpward - 1 - leftCount;
    final minCenterGap = maxDia / 2.0 + 25.0;
    final leftPitch = leftCount > 0 ? Math.min(55.0,
      Math.max(38.0, (source.wallAlong - minA) / leftCount)) : 0.0;
    final rightPitch = rightCount > 0 ? Math.min(55.0,
      Math.max(38.0, (maxA - source.wallAlong) / rightCount)) : 0.0;

    final alongs:Array<Float> = [];
    for (i in 0...leftCount) {
      final step = leftCount - i;
      final d = Math.max(minCenterGap + (step - 1) * 42.0, step * leftPitch);
      alongs.push(Math.round(Math.max(minA, source.wallAlong - d)) * 1.0);
    }
    alongs.push(source.wallAlong);
    for (i in 0...rightCount) {
      final step = i + 1;
      final d = Math.max(minCenterGap + (step - 1) * 42.0, step * rightPitch);
      alongs.push(Math.round(Math.min(maxA, source.wallAlong + d)) * 1.0);
    }

    final taps:Array<{pt:Pt3, along:Float}> = [];
    final leftTaps:Array<{pt:Pt3, along:Float}> = [];
    final rightTaps:Array<{pt:Pt3, along:Float}> = [];
    for (i in 0...alongs.length) {
      final a = alongs[i];
      if (Math.abs(a - source.wallAlong) <= 1.0) {
        taps.push({pt: MepRoutingGeometry.endpointPt(source), along: source.wallAlong});
      } else {
        final xy = MepWallGeometry.wallAt(wall, a, source.wallSide, source.wallOffset);
        final tid = '${source.point.id}_tap_${i + 1}';
        final pt = Pt3(xy.x, xy.y, source.point.z, tid, true);
        final item = {pt: pt, along: a};
        taps.push(item);
        if (a < source.wallAlong) leftTaps.push(item);
        else rightTaps.push(item);
      }
    }
    leftTaps.sort((p, q) -> std.Comparison.compare(q.along, p.along));
    rightTaps.sort((p, q) -> std.Comparison.compare(p.along, q.along));
    if (leftTaps.length > 0) {
      final path:Array<Pt3> = [MepRoutingGeometry.endpointPt(source)];
      for (t in leftTaps) path.push(t.pt);
      router.runs.push(router.finalizeRun({
        id: '${source.point.id}_bus_l',
        label: '${source.point.label} left bus',
        system: circuit.system,
        diameterMm: Math.min(circuit.diameterMm, 25.0),
        level: storey.id,
        corridor: "cabinet-bus"
      }, path, [], false));
    }
    if (rightTaps.length > 0) {
      final path:Array<Pt3> = [MepRoutingGeometry.endpointPt(source)];
      for (t in rightTaps) path.push(t.pt);
      router.runs.push(router.finalizeRun({
        id: '${source.point.id}_bus_r',
        label: '${source.point.label} right bus',
        system: circuit.system,
        diameterMm: Math.min(circuit.diameterMm, 25.0),
        level: storey.id,
        corridor: "cabinet-bus"
      }, path, [], false));
    }
    router.starBusTaps.set(source.point.id, taps);
    return taps[slot < taps.length ? slot : taps.length - 1];
  }

  static function cabinetTapExitSequence(router:MepRouter, source:ResolvedEndpoint, tap:{pt:Pt3, along:Float},
      exit:CabinetTapExit, path:Array<Pt3>):Pt3 {
    final storey = source.storey;
    final wall = source.wall;
    final trunkZ = exit.trunkZ;
    final radius = exit.radius;
    if (wall == null) return MepRoutingGeometry.appendPt(tap.pt, Pt3(tap.pt.x, tap.pt.y, trunkZ), path);
    final plenumZ = MepLoftGeometry.safePlenumZ(router, storey, wall, tap.pt.x, tap.pt.y, radius);
    var cur = tap.pt;
    if (source.wallOffset < 0) cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, plenumZ), path);
    final baseInward = MepRouter.ROOM_EXIT_OFFSET + 200.0 + exit.slot * (radius * 2 + 24.0);
    var chosenInward = baseInward;
    for (step in 0...32) {
      final dist = baseInward + step * 120.0;
      final out = MepWallGeometry.wallAt(wall, tap.along, source.wallSide, dist);
      final pPlenum = Pt3(out.x, out.y, plenumZ);
      final pLoft = Pt3(out.x, out.y, trunkZ);
      if (MepClearance.segmentHasNoClash(router, cur, pPlenum, radius)
        && MepClearance.segmentHasNoClash(router, pPlenum, pLoft, radius)
        && MepLoftGeometry.loftPointClearOfTrusses(router, out.x, out.y, trunkZ, radius)
        && MepClearance.segmentClearOfRuns(router, cur, pPlenum, radius)
        && MepClearance.segmentClearOfRuns(router, pPlenum, pLoft, radius)) {
        chosenInward = dist;
        break;
      }
    }
    final room = MepWallGeometry.wallAt(wall, tap.along, source.wallSide, chosenInward);
    cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, source.wallOffset < 0 ? plenumZ : cur.z), path);
    cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, trunkZ), path);
    return cur;
  }
}

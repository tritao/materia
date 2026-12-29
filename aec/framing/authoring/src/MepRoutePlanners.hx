package materia.framing.authoring;

import materia.bim.core.ServiceFrame;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.framing.authoring.MepIntent.CircuitIntent;
import materia.framing.authoring.MepIntent.PipeIntent;
import materia.framing.authoring.MepIntent.RoutingCorridor;
import materia.framing.authoring.MepRouter.GirderHop;
import materia.framing.authoring.MepRouter.Pt3;
import materia.framing.authoring.MepRouter.ResolvedEndpoint;
import materia.framing.authoring.MepRouter.SkirtingEntry;

private typedef CabinetTapExit = {
  final slot:Int;
  final trunkZ:Float;
  final radius:Float;
}

private typedef CabinetFanExit = {
  final index:Int;
  final total:Int;
  final lanePitch:Float;
  final trunkZ:Float;
  final radius:Float;
}

/**
 * Discipline-specific MEP route planners for electrical/telecom circuits (star, skirting, loft trunk)
 * and plumbing/HVAC pipes (gravity sloped drains and pressurized distribution runs).
 */
internal class MepRoutePlanners {
  // ---------------------------------------------------------------------------
  // Circuit routing (Electrical & ITED Telecom)
  // ---------------------------------------------------------------------------

  internal static function routeCircuit(router:MepRouter, circuit:CircuitIntent):Result<Void, String> {
    if (circuit.system != "electrical" && circuit.system != "telecom")
      return Err('Circuit #${circuit.id} must use system "electrical" or "telecom", got "${circuit.system}"');
    if (circuit.diameterMm <= 0) return Err('Circuit #${circuit.id} diameter must be positive');
    if (circuit.targetIds.length == 0) return Err('Circuit #${circuit.id} requires at least one target endpoint');
    final limit = circuit.maxPointsPerCircuit;
    if (limit != null && circuit.targetIds.length > limit)
      return Err('Circuit #${circuit.id} has ${circuit.targetIds.length} targets, exceeding maxPointsPerCircuit=$limit');

    final source = router.endpointsById.get(circuit.sourceId);
    if (source == null) return Err('Unknown source endpoint #${circuit.sourceId} on circuit #${circuit.id}');
    final targets:Array<ResolvedEndpoint> = [];
    for (tid in circuit.targetIds) {
      final t = router.endpointsById.get(tid);
      if (t == null) return Err('Unknown target endpoint #$tid on circuit #${circuit.id}');
      if (t.storey.id != source.storey.id)
        return Err('Target #$tid is on level #${t.storey.id}, expected #${source.storey.id}');
      targets.push(t);
    }

    final useStar = switch circuit.topology {
      case Star: true;
      case TrunkAndBranch: false;
      case Auto: circuit.system == "telecom";
    };
    if (useStar) return routeStarCircuit(router, circuit, source, targets);
    return switch circuit.corridor {
      case HollowSkirting(heightMm, insetMm):
        routeSkirtingCircuit(router, circuit, source, targets, heightMm, insetMm);
      default:
        routeLoftCircuit(router, circuit, source, targets);
    };
  }

  static function routeStarCircuit(router:MepRouter, circuit:CircuitIntent, source:ResolvedEndpoint,
      targets:Array<ResolvedEndpoint>):Result<Void, String> {
    final storey = source.storey;
    final loft = MepRoutingGeometry.loftPolicy(circuit.corridor, circuit.loftTrunk);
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
      final srcCeilPt = MepRoutingGeometry.ceilingProbe(source);
      final tgtCeilPt = MepRoutingGeometry.ceilingProbe(target);
      final baseTrunkZ = MepRoutingGeometry.loftZAt(router, storey, (srcCeilPt.x + tgtCeilPt.x) / 2,
        (srcCeilPt.y + tgtCeilPt.y) / 2, loft.drop, radius);

      // Direct ceiling-plenum route for roof entries located in the same room above ceiling without crossing loft trunks.
      if (target.point.device == "roof-entry" && target.wall == null && target.spaceId == source.spaceId
        && totalUpward > 3 && source.wall != null) {
        final tap = ensureStarCabinetTap(router, circuit, source, slot, totalUpward);
        final path:Array<Pt3> = [tap.pt];
        final wall = source.wall;
        final plenumZ = MepRoutingGeometry.safePlenumZ(router, storey, wall, tap.pt.x, tap.pt.y, radius);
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
        targetPlenumZ = MepRoutingGeometry.safePlenumZ(router, storey, targetWall, target.point.x, target.point.y,
          radius);
        safeAlong = MepRoutingGeometry.chooseSafeVerticalAlong(router, storey, {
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
          cursor = cabinetExitSequence(router, source, {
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
          cursor = MepRoutingGeometry.appendOrthogonalWithHops(trialCtx, cursor, vPt);
        }

        // Drop cleanly from loft to target device (stepping down before sloped eaves when needed).
        if (targetWall != null) {
          cursor = MepRoutingGeometry.approachWallDrop(trialCtx, cursor, {
            wall: targetWall,
            side: target.wallSide,
            safeAlong: safeAlong,
            plenumZ: targetPlenumZ,
            trunkZ: candZ,
            laneShift: laneShift
          });
          final endPt = MepRoutingGeometry.endpointPt(target);
          if (Math.abs(safeAlong - target.wallAlong) > 0.5) {
            final safeShaft = MepRoutingGeometry.wallAt(targetWall, safeAlong, target.wallSide, target.wallOffset);
            cursor = MepRoutingGeometry.appendPt(cursor, Pt3(safeShaft.x, safeShaft.y, targetPlenumZ), trialPath);
            cursor = MepRoutingGeometry.appendPt(cursor, Pt3(safeShaft.x, safeShaft.y, endPt.z), trialPath);
            MepRoutingGeometry.appendPt(cursor, endPt, trialPath);
          } else {
            cursor = MepRoutingGeometry.appendPt(cursor, Pt3(endPt.x, endPt.y, targetPlenumZ), trialPath);
            MepRoutingGeometry.appendPt(cursor, endPt, trialPath);
          }
        } else {
          final targetDrop = MepRoutingGeometry.targetLoftEntry(target, candZ, radius);
          final midTarget = Pt3(targetDrop.x, targetDrop.y, candZ);
          cursor = MepRoutingGeometry.routeLoftSpan(trialCtx, cursor, midTarget, laneShift);
          MepRoutingGeometry.appendDropToEndpoint(router, cursor, target, circuit.corridor, radius, trialPath);
        }

        final clashCount = MepRoutingGeometry.countPolylineClashes(router, trialPath, radius)
          + MepRoutingGeometry.countSelfOrRunOverlaps(router, [], trialPath, radius);
        if (clashCount < bestClashes) {
          bestClashes = clashCount;
          bestPath = trialPath;
          bestHops = trialHops;
          chosenTrunkZ = candZ;
          if (clashCount == 0) break;
        }
      }

      if (targetWall != null) MepRoutingGeometry.recordWallDrop(router, targetWall.id, safeAlong);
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
    final probe = MepRoutingGeometry.wallAt(wall, source.wallAlong, source.wallSide, -20.0);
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
        final xy = MepRoutingGeometry.wallAt(wall, a, source.wallSide, source.wallOffset);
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
    final plenumZ = MepRoutingGeometry.safePlenumZ(router, storey, wall, tap.pt.x, tap.pt.y, radius);
    var cur = tap.pt;
    if (source.wallOffset < 0) cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, plenumZ), path);
    final baseInward = MepRouter.ROOM_EXIT_OFFSET + 200.0 + exit.slot * (radius * 2 + 24.0);
    var chosenInward = baseInward;
    for (step in 0...32) {
      final dist = baseInward + step * 120.0;
      final out = MepRoutingGeometry.wallAt(wall, tap.along, source.wallSide, dist);
      final pPlenum = Pt3(out.x, out.y, plenumZ);
      final pLoft = Pt3(out.x, out.y, trunkZ);
      if (MepRoutingGeometry.segmentHasNoClash(router, cur, pPlenum, radius)
        && MepRoutingGeometry.segmentHasNoClash(router, pPlenum, pLoft, radius)
        && MepRoutingGeometry.loftPointClearOfTrusses(router, out.x, out.y, trunkZ, radius)
        && MepRoutingGeometry.segmentClearOfRuns(router, cur, pPlenum, radius)
        && MepRoutingGeometry.segmentClearOfRuns(router, pPlenum, pLoft, radius)) {
        chosenInward = dist;
        break;
      }
    }
    final room = MepRoutingGeometry.wallAt(wall, tap.along, source.wallSide, chosenInward);
    cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, source.wallOffset < 0 ? plenumZ : cur.z), path);
    cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, trunkZ), path);
    return cur;
  }

  static function routeSkirtingCircuit(router:MepRouter, circuit:CircuitIntent, source:ResolvedEndpoint,
      targets:Array<ResolvedEndpoint>, heightMm:Float, insetMm:Float):Result<Void, String> {
    final storey = source.storey;
    final loft = MepRoutingGeometry.loftPolicy(circuit.corridor, circuit.loftTrunk);
    final labelBase = circuit.label == "" ? circuit.id : circuit.label;
    final radius = circuit.diameterMm / 2;
    final skirtingZ = MepRoutingGeometry.resolveSkirtingZ(router, storey, heightMm, radius);
    final srcCeilPt = MepRoutingGeometry.ceilingProbe(source);
    final requestedTrunkZ = MepRoutingGeometry.loftZAt(router, storey, srcCeilPt.x, srcCeilPt.y, loft.drop, radius);
    final hub = allocateBoardHub(router, circuit, source, requestedTrunkZ, radius, loft.clearance);
    final boardRoot = hub.anchor;
    final trunkZ = hub.trunkZ;

    // Group targets by room while preserving deterministic encounter order.
    final roomOrder:Array<String> = [];
    final byRoom:Map<String, Array<ResolvedEndpoint>> = [];
    for (t in targets) {
      final key = t.spaceId ?? "__free__";
      final list = byRoom.get(key);
      if (list == null) {
        roomOrder.push(key);
        byRoom.set(key, [t]);
      } else {
        list.push(t);
      }
    }

    // Build loft trunk path through any pinned via waypoints first.
    var trunkAnchor = boardRoot;
    if (circuit.via.length > 0) {
      final viaHops:Array<GirderHop> = [];
      final viaPath:Array<Pt3> = [boardRoot];
      var cur = boardRoot;
      final viaCtx = {
        router: router,
        storey: storey,
        radius: radius,
        clearanceMm: loft.clearance,
        hops: viaHops,
        path: viaPath
      };
      for (vw in circuit.via) {
        final vPt = MepRoutingGeometry.waypointPt(vw);
        cur = MepRoutingGeometry.appendOrthogonalWithHops(viaCtx, cur, vPt);
      }
      final anchorId = '${circuit.id}_via_end';
      final pinnedEnd = Pt3(cur.x, cur.y, cur.z, anchorId, true);
      viaPath[viaPath.length - 1] = pinnedEnd;
      router.runs.push(router.finalizeRun({
        id: '${circuit.id}_trunk',
        label: '$labelBase trunk',
        system: circuit.system,
        diameterMm: circuit.diameterMm,
        level: storey.id,
        corridor: "loft-skirting"
      }, viaPath, viaHops, false));
      router.requiredClearanceByRun.set('${circuit.id}_trunk', loft.clearance);
      trunkAnchor = pinnedEnd;
    }

    var chainCounter = 0;
    final allChains:Array<{roomKey:String, space:Null<Space>, chain:Array<SkirtingEntry>}> = [];
    for (roomKey in roomOrder) {
      final group = byRoom.get(roomKey) ?? [];
      final space = storey.spaces.find(s -> s.id == roomKey);
      final chains = space != null
        ? MepRoutingGeometry.partitionSkirtingChains(storey, space, group, skirtingZ, insetMm, radius)
        : [for (ep in group) [MepRoutingGeometry.makeDirectSkirtingEntry(storey, ep, insetMm)]];
      for (chain in chains) allChains.push({roomKey: roomKey, space: space, chain: chain});
    }

    // Pre-select safe wall drops for every chain so feeder drops never collide across chains.
    final dropSpecs = [for (item in allChains) {
      final first = item.chain[0];
      final dropHint = MepRoutingGeometry.skirtingDropHint(item.space, item.chain, radius);
      final spec = MepRoutingGeometry.chooseSafeWallDrop(router, storey, {
        wall: first.wall,
        side: first.endpoint.wallSide,
        preferredAlong: dropHint.preferred,
        skirtingZ: skirtingZ,
        insetMm: insetMm,
        trunkZ: trunkZ,
        radius: radius,
        avoidAlongs: dropHint.avoid
      });
      MepRoutingGeometry.recordWallDrop(router, first.wall.id, spec.along);
      spec;
    }];

    // Build one shared loft trunk spine when multiple skirting chains branch from the board so branches never overlap.
    final chainAnchors:Array<Pt3> = [];
    if (allChains.length == 1) {
      chainAnchors.push(trunkAnchor);
    } else {
      for (_ in 0...allChains.length) chainAnchors.push(trunkAnchor);
      final rootX = trunkAnchor.x;
      final spineY = trunkAnchor.y;
      final rootNode = Math.abs(trunkAnchor.z - trunkZ) > 0.5
        ? Pt3(rootX, spineY, trunkZ, '${circuit.id}_hub', true) : trunkAnchor;
      if (Math.abs(trunkAnchor.z - trunkZ) > 0.5) {
        router.runs.push(router.finalizeRun({
          id: '${circuit.id}_rise',
          label: '$labelBase loft riser',
          system: circuit.system,
          diameterMm: circuit.diameterMm,
          level: storey.id,
          corridor: "loft-trunk"
        }, [
          trunkAnchor,
          rootNode
        ], [], false));
        router.requiredClearanceByRun.set('${circuit.id}_rise', loft.clearance);
      }
      final leftIndices:Array<Int> = [];
      final rightIndices:Array<Int> = [];
      for (ci in 0...allChains.length) {
        final jx = Math.round(dropSpecs[ci].roomX) * 1.0;
        if (Math.abs(jx - rootX) < 1.0) chainAnchors[ci] = rootNode;
        else if (jx < rootX) leftIndices.push(ci);
        else rightIndices.push(ci);
      }
      leftIndices.sort((a, b) -> std.Comparison.compare(dropSpecs[b].roomX, dropSpecs[a].roomX));
      rightIndices.sort((a, b) -> std.Comparison.compare(dropSpecs[a].roomX, dropSpecs[b].roomX));
      function emitSpineBranch(indices:Array<Int>, suffix:String):Void {
        if (indices.length == 0) return;
        final spineHops:Array<GirderHop> = [];
        final spinePath:Array<Pt3> = [rootNode];
        var spineCur = rootNode;
        for (ci in indices) {
          final jx = Math.round(dropSpecs[ci].roomX) * 1.0;
          final targetSpine = Pt3(jx, spineY, trunkZ);
          if (Math.abs(targetSpine.x - spineCur.x) >= 1.0) {
            spineCur = MepRoutingGeometry.routeLoftSpan({
              router: router,
              storey: storey,
              radius: radius,
              clearanceMm: loft.clearance,
              hops: spineHops,
              path: spinePath
            }, spineCur, targetSpine, 0.0);
          }
          final jId = '${circuit.id}_tj${ci + 1}';
          final jNode = Pt3(spineCur.x, spineCur.y, spineCur.z, jId, true);
          spinePath[spinePath.length - 1] = jNode;
          spineCur = jNode;
          chainAnchors[ci] = jNode;
        }
        if (spinePath.length >= 2) {
          final spineId = '${circuit.id}_spine$suffix';
          router.runs.push(router.finalizeRun({
            id: spineId,
            label: '$labelBase loft trunk',
            system: circuit.system,
            diameterMm: circuit.diameterMm,
            level: storey.id,
            corridor: "loft-trunk"
          }, spinePath, spineHops, false));
          router.requiredClearanceByRun.set(spineId, loft.clearance);
        }
      }
      emitSpineBranch(leftIndices, "_w");
      emitSpineBranch(rightIndices, "_e");
    }

    for (ci in 0...allChains.length) {
      final item = allChains[ci];
      final roomKey = item.roomKey;
      final space = item.space;
      final chain = item.chain;
      chainCounter++;
      final chainId = allChains.length == 1 ? circuit.id : '${circuit.id}_r$chainCounter';
      final chainLabel = roomKey == "__free__" ? labelBase : '$labelBase ($roomKey)';
      final first = chain[0];
      final dropSpec = dropSpecs[ci];

      final hops:Array<GirderHop> = [];
      final startAnchor = chainAnchors[ci];
      final path:Array<Pt3> = [startAnchor];
      var cur = MepRoutingGeometry.approachWallDrop({
        router: router,
        storey: storey,
        radius: radius,
        clearanceMm: loft.clearance,
        hops: hops,
        path: path
      }, startAnchor, {
        wall: first.wall,
        side: first.endpoint.wallSide,
        safeAlong: dropSpec.along,
        plenumZ: dropSpec.plenumZ,
        trunkZ: trunkZ,
        laneShift: 0.0
      });

      // Step into stud bay -> drop to skirting -> step to skirting.
      cur = MepRoutingGeometry.appendPt(cur, Pt3(dropSpec.shaftX, dropSpec.shaftY, dropSpec.plenumZ), path);
      cur = MepRoutingGeometry.appendPt(cur, Pt3(dropSpec.shaftX, dropSpec.shaftY, skirtingZ), path);
      cur = MepRoutingGeometry.appendPt(cur, Pt3(dropSpec.skirtX, dropSpec.skirtY, skirtingZ), path);

      // Walk along room perimeter skirting through every target in this door-free chain.
      final footNodes:Array<Pt3> = [];
      for (idx in 0...chain.length) {
        final entry = chain[idx];
        if (space != null) {
          cur = MepRoutingGeometry.appendSkirtingWalk(router, cur, space,
            {x: entry.footX, y: entry.footY, z: skirtingZ}, insetMm, path);
        }
        else {
          cur = MepRoutingGeometry.appendOrthogonalXY(cur, entry.footX, entry.footY, skirtingZ, path);
        }
        final footId = idx < chain.length - 1 ? '${chainId}_foot_${idx + 1}' : "";
        final footNode = Pt3(entry.footX, entry.footY, skirtingZ, footId, footId != "");
        if (MepRoutingGeometry.dist3(path[path.length - 1], footNode) < 0.05) path[path.length - 1] = footNode;
        else path.push(footNode);
        cur = footNode;
        footNodes.push(footNode);
      }

      // Terminate the main skirting run into the final device in the chain.
      final lastEntry = chain[chain.length - 1];
      MepRoutingGeometry.appendSkirtingRiser(cur, lastEntry, skirtingZ, path);
      router.runs.push(router.finalizeRun({
        id: chainId,
        label: chainLabel,
        system: circuit.system,
        diameterMm: circuit.diameterMm,
        level: storey.id,
        corridor: "hollow-skirting"
      }, path, hops, false));
      router.requiredClearanceByRun.set(chainId, loft.clearance);

      // Emit short orthogonal riser branches for earlier sockets in the chain (strict tree: each socket is a leaf).
      for (idx in 0...chain.length - 1) {
        final entry = chain[idx];
        final branchPath:Array<Pt3> = [footNodes[idx]];
        MepRoutingGeometry.appendSkirtingRiser(footNodes[idx], entry, skirtingZ, branchPath);
        final branchId = '${chainId}_s${idx + 1}';
        router.runs.push(router.finalizeRun({
          id: branchId,
          label: '${entry.endpoint.point.label} riser',
          system: circuit.system,
          diameterMm: circuit.diameterMm,
          level: storey.id,
          corridor: "hollow-skirting"
        }, branchPath, [], false));
        router.requiredClearanceByRun.set(branchId, loft.clearance);
      }
    }
    return Ok();
  }

  static function routeLoftCircuit(router:MepRouter, circuit:CircuitIntent, source:ResolvedEndpoint,
      targets:Array<ResolvedEndpoint>):Result<Void, String> {
    final storey = source.storey;
    final loft = MepRoutingGeometry.loftPolicy(circuit.corridor, circuit.loftTrunk);
    final labelBase = circuit.label == "" ? circuit.id : circuit.label;
    final radius = circuit.diameterMm / 2;
    final srcCeilPt = MepRoutingGeometry.ceilingProbe(source);
    final requestedTrunkZ = MepRoutingGeometry.loftZAt(router, storey, srcCeilPt.x, srcCeilPt.y, loft.drop, radius);
    final corridorName = MepRoutingGeometry.corridorTag(circuit.corridor);

    // Order targets deterministically by nearest-neighbor from source to minimize trunk length.
    final ordered = MepRoutingGeometry.orderTargetsNearest(source, targets);

    // If source is already at loft height (e.g. direct loft trunk point), start directly without a wall riser.
    final sourceAtLoft = Math.abs(source.point.z - requestedTrunkZ) < 1.0 && source.wall == null;
    final hub = sourceAtLoft ? {anchor: MepRoutingGeometry.endpointPt(source), trunkZ: requestedTrunkZ}
      : allocateBoardHub(router, circuit, source, requestedTrunkZ, radius, loft.clearance);
    final startNode = hub.anchor;
    final trunkZ = hub.trunkZ;

    // For 3+ targets without manual via overrides, build a planar Prim MST tree in the loft so branches never self-cross.
    if (ordered.length >= 3 && circuit.via.length == 0) {
      final treeNodes:Array<Pt3> = [];
      var rootNode = startNode;
      if (Math.abs(rootNode.z - trunkZ) > 0.5) {
        final risen = Pt3(rootNode.x, rootNode.y, trunkZ, '${circuit.id}_root', true);
        router.runs.push(router.finalizeRun({
          id: '${circuit.id}_rise',
          label: '$labelBase loft riser',
          system: circuit.system,
          diameterMm: circuit.diameterMm,
          level: storey.id,
          corridor: corridorName
        }, [
          rootNode,
          risen
        ], [], false));
        router.requiredClearanceByRun.set('${circuit.id}_rise', loft.clearance);
        rootNode = risen;
      }
      treeNodes.push(rootNode);

      final remaining = targets.copy();
      var edgeIndex = 0;
      while (remaining.length > 0) {
        var bestNodeIdx = 0;
        var bestRemIdx = 0;
        var bestDist = Math.POSITIVE_INFINITY;
        for (ni in 0...treeNodes.length) {
          final n = treeNodes[ni];
          for (ri in 0...remaining.length) {
            final t = remaining[ri];
            final entry = MepRoutingGeometry.targetLoftEntry(t, trunkZ, radius);
            final dx = entry.x - n.x;
            final dy = entry.y - n.y;
            final d = dx * dx + dy * dy;
            if (d < bestDist) {
              bestDist = d;
              bestNodeIdx = ni;
              bestRemIdx = ri;
            }
          }
        }
        final parentNode = treeNodes[bestNodeIdx];
        final target = remaining.splice(bestRemIdx, 1)[0];
        edgeIndex++;
        final entry = MepRoutingGeometry.targetLoftEntry(target, trunkZ, radius);
        final targetAtLoft = Math.abs(target.point.z - trunkZ) < 1.0 && target.wall == null;
        final jId = '${circuit.id}_j$edgeIndex';
        final destPt = targetAtLoft ? MepRoutingGeometry.endpointPt(target) : Pt3(entry.x, entry.y, trunkZ, jId,
          true);

        final edgeHops:Array<GirderHop> = [];
        final edgePath:Array<Pt3> = [parentNode];
        final cur = MepRoutingGeometry.routeLoftSpan({
          router: router,
          storey: storey,
          radius: radius,
          clearanceMm: loft.clearance,
          hops: edgeHops,
          path: edgePath
        }, parentNode, destPt, 0.0);
        if (!targetAtLoft) {
          final jNode = Pt3(cur.x, cur.y, cur.z, jId, true);
          edgePath[edgePath.length - 1] = jNode;
          treeNodes.push(jNode);
          final edgeId = edgeIndex == 1 ? circuit.id : '${circuit.id}_t$edgeIndex';
          router.runs.push(router.finalizeRun({
            id: edgeId,
            label: edgeIndex == 1 ? labelBase : '$labelBase (${target.point.label})',
            system: circuit.system,
            diameterMm: circuit.diameterMm,
            level: storey.id,
            corridor: corridorName
          }, edgePath, edgeHops, false));
          router.requiredClearanceByRun.set(edgeId, loft.clearance);

          final dropPath:Array<Pt3> = [jNode];
          MepRoutingGeometry.appendDropToEndpoint(router, jNode, target, circuit.corridor, radius, dropPath);
          final dropId = '${circuit.id}_b$edgeIndex';
          router.runs.push(router.finalizeRun({
            id: dropId,
            label: '${target.point.label} drop',
            system: circuit.system,
            diameterMm: circuit.diameterMm,
            level: storey.id,
            corridor: corridorName
          }, dropPath, [], false));
          router.requiredClearanceByRun.set(dropId, loft.clearance);
        } else {
          final edgeId = edgeIndex == 1 ? circuit.id : '${circuit.id}_t$edgeIndex';
          router.runs.push(router.finalizeRun({
            id: edgeId,
            label: edgeIndex == 1 ? labelBase : '$labelBase (${target.point.label})',
            system: circuit.system,
            diameterMm: circuit.diameterMm,
            level: storey.id,
            corridor: corridorName
          }, edgePath, edgeHops, false));
          router.requiredClearanceByRun.set(edgeId, loft.clearance);
        }
      }
      return Ok();
    }

    final hops:Array<GirderHop> = [];
    final trunkPath:Array<Pt3> = [startNode];
    var cur = startNode;

    final trunkCtx = {
      router: router,
      storey: storey,
      radius: radius,
      clearanceMm: loft.clearance,
      hops: hops,
      path: trunkPath
    };
    // Honour pinned via waypoints verbatim along the main trunk.
    for (vw in circuit.via) {
      final vPt = MepRoutingGeometry.waypointPt(vw);
      cur = MepRoutingGeometry.appendOrthogonalWithHops(trunkCtx, cur, vPt);
    }

    final junctions:Array<Pt3> = [];
    for (i in 0...ordered.length) {
      final target = ordered[i];
      final entry = MepRoutingGeometry.targetLoftEntry(target, trunkZ, radius);
      final targetAtLoft = Math.abs(target.point.z - trunkZ) < 1.0 && target.wall == null;
      final destPt = targetAtLoft ? MepRoutingGeometry.endpointPt(target) : Pt3(entry.x, entry.y, trunkZ);
      cur = MepRoutingGeometry.routeLoftSpan(trunkCtx, cur, destPt, 0.0);
      if (i < ordered.length - 1) {
        final jId = '${circuit.id}_j${i + 1}';
        final jNode = Pt3(cur.x, cur.y, cur.z, jId, true);
        trunkPath[trunkPath.length - 1] = jNode;
        cur = jNode;
        junctions.push(jNode);
      } else if (!targetAtLoft) {
        MepRoutingGeometry.appendDropToEndpoint(router, cur, target, circuit.corridor, radius, trunkPath);
      }
    }

    router.runs.push(router.finalizeRun({
      id: circuit.id,
      label: labelBase,
      system: circuit.system,
      diameterMm: circuit.diameterMm,
      level: storey.id,
      corridor: corridorName
    }, trunkPath, hops, false));
    router.requiredClearanceByRun.set(circuit.id, loft.clearance);

    // Emit drop branches for intermediate targets.
    for (i in 0...ordered.length - 1) {
      final target = ordered[i];
      final branchPath:Array<Pt3> = [junctions[i]];
      MepRoutingGeometry.appendDropToEndpoint(router, junctions[i], target, circuit.corridor, radius, branchPath);
      final branchId = '${circuit.id}_b${i + 1}';
      router.runs.push(router.finalizeRun({
        id: branchId,
        label: '${target.point.label} drop',
        system: circuit.system,
        diameterMm: circuit.diameterMm,
        level: storey.id,
        corridor: corridorName
      }, branchPath, [], false));
      router.requiredClearanceByRun.set(branchId, loft.clearance);
    }
    return Ok();
  }

  static function allocateBoardHub(router:MepRouter, circuit:CircuitIntent, source:ResolvedEndpoint,
      requestedTrunkZ:Float, radius:Float, clearance:Float):{
        anchor:Pt3,
        trunkZ:Float
      } {
    final total = router.boardCircuitTotals.get(source.point.id) ?? 1;
    if (total <= 1 || circuit.via.length > 0) {
      return {
        anchor: ensureBoardLoftRoot(router, circuit, source, requestedTrunkZ, radius, clearance),
        trunkZ: requestedTrunkZ
      };
    }

    var hubs = router.boardHubs.get(source.point.id);
    final baseZ = router.boardHubBaseZ.get(source.point.id) ?? requestedTrunkZ;
    if (hubs == null) {
      final storey = source.storey;
      final path:Array<Pt3> = [MepRoutingGeometry.endpointPt(source)];
      var cur = path[0];
      final wall = source.wall;
      if (wall != null) {
        final plenumZ = MepRoutingGeometry.safePlenumZ(router, storey, wall, source.point.x, source.point.y, radius);
        final room = MepRoutingGeometry.wallAt(wall, source.wallAlong, source.wallSide, MepRouter.ROOM_EXIT_OFFSET);
        if (source.wallOffset < 0) {
          cur = MepRoutingGeometry.appendPt(cur, Pt3(source.point.x, source.point.y, plenumZ), path);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, plenumZ), path);
        } else {
          cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, source.point.z), path);
        }
        cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, baseZ), path);
      } else if (Math.abs(source.point.z - baseZ) > 0.5) {
        cur = MepRoutingGeometry.appendPt(cur, Pt3(source.point.x, source.point.y, baseZ), path);
      }
      hubs = [];
      for (i in 0...total) {
        final inward = 520.0 + i * 180.0;
        final pos = wall != null ? MepRoutingGeometry.wallAt(wall, source.wallAlong, source.wallSide, inward)
          : {x: cur.x, y: cur.y + inward};
        final hubPt = Pt3(pos.x, pos.y, baseZ, '${source.point.id}_hub_${i + 1}', true);
        cur = MepRoutingGeometry.appendPt(cur, hubPt, path);
        hubs.push(hubPt);
      }
      final riserId = '${source.point.id}_riser';
      router.runs.push(router.finalizeRun({
        id: riserId,
        label: '${source.point.label} riser',
        system: circuit.system,
        diameterMm: circuit.diameterMm,
        level: storey.id,
        corridor: "loft-riser"
      }, path, [], false));
      router.requiredClearanceByRun.set(riserId, clearance);
      router.boardHubs.set(source.point.id, hubs);
      router.boardHubBaseZ.set(source.point.id, baseZ);
    }

    final idx = router.boardHubNext.get(source.point.id) ?? 0;
    router.boardHubNext.set(source.point.id, idx + 1);
    final anchor = hubs[idx < hubs.length ? idx : hubs.length - 1];
    // Reserve the baseZ spine layer so first circuit rises cleanly above the horizontal manifold spine.
    if (router.highestLoftTopZ < baseZ + radius) router.highestLoftTopZ = baseZ + radius;
    final trunkZ = allocateLoftZ(router, Math.max(requestedTrunkZ, baseZ), radius);
    return {anchor: anchor, trunkZ: trunkZ};
  }

  static function allocateLoftZ(router:MepRouter, minZ:Float, radius:Float):Float {
    final z = router.highestLoftTopZ <= 0.0 ? minZ : Math.max(minZ, Math.ceil(router.highestLoftTopZ + radius + 12.0));
    router.highestLoftTopZ = z + radius;
    return z;
  }

  static function ensureBoardLoftRoot(router:MepRouter, circuit:CircuitIntent, source:ResolvedEndpoint, trunkZ:Float,
      radius:Float, clearance:Float):Pt3 {
    final cached = router.boardLoftRoots.get(source.point.id);
    if (cached != null) return cached;
    final storey = source.storey;
    final path:Array<Pt3> = [MepRoutingGeometry.endpointPt(source)];
    var cur = path[0];
    final wall = source.wall;
    if (wall != null) {
      final plenumZ = MepRoutingGeometry.safePlenumZ(router, storey, wall, source.point.x, source.point.y, radius);
      final room = MepRoutingGeometry.wallAt(wall, source.wallAlong, source.wallSide, MepRouter.ROOM_EXIT_OFFSET);
      if (source.wallOffset < 0) {
        cur = MepRoutingGeometry.appendPt(cur, Pt3(source.point.x, source.point.y, plenumZ), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, plenumZ), path);
      } else {
        cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, source.point.z), path);
      }
      cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, trunkZ), path);
    } else if (Math.abs(source.point.z - trunkZ) > 0.5) {
      cur = MepRoutingGeometry.appendPt(cur, Pt3(source.point.x, source.point.y, trunkZ), path);
    }
    final rootId = '${source.point.id}_loft';
    final rootPt = Pt3(cur.x, cur.y, cur.z, rootId, true);
    if (MepRoutingGeometry.dist3(path[path.length - 1], rootPt) < 0.05) path[path.length - 1] = rootPt;
    else path.push(rootPt);
    if (path.length >= 2) {
      final riserId = '${source.point.id}_riser';
      router.runs.push(router.finalizeRun({
        id: riserId,
        label: '${source.point.label} riser',
        system: circuit.system,
        diameterMm: circuit.diameterMm,
        level: storey.id,
        corridor: "loft-riser"
      }, path, [], false));
      router.requiredClearanceByRun.set(riserId, clearance);
    }
    router.boardLoftRoots.set(source.point.id, rootPt);
    return rootPt;
  }

  static function cabinetExitSequence(router:MepRouter, source:ResolvedEndpoint, exit:CabinetFanExit,
      path:Array<Pt3>):Pt3 {
    final storey = source.storey;
    final wall = source.wall;
    final index = exit.index;
    final total = exit.total;
    final lanePitch = exit.lanePitch;
    final trunkZ = exit.trunkZ;
    final radius = exit.radius;
    var cur = path[0];
    final c = index - (total - 1) / 2.0;
    if (wall != null) {
      final plenumZ = MepRoutingGeometry.safePlenumZ(router, storey, wall, source.point.x, source.point.y, radius);
      final alongShift = chooseCabinetExitAlong(router, storey, wall, source.wallAlong, c, lanePitch, radius);
      // Fan out orthogonally inside cabinet zone so star conduits leave in non-collinear directions.
      final exitXY = MepRoutingGeometry.wallAt(wall, alongShift, source.wallSide, source.wallOffset);
      if (Math.abs(alongShift - source.wallAlong) > 0.5) {
        final zStagger = if (total > 3)(if (index % 2 == 0) 0.0 else lanePitch) else 0.0;
        if (zStagger > 0) cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, cur.z + zStagger), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(exitXY.x, exitXY.y, cur.z), path);
      }
      final room = MepRoutingGeometry.wallAt(wall, alongShift, source.wallSide,
        MepRouter.ROOM_EXIT_OFFSET + index * (radius * 2 + 12.0));
      if (source.wallOffset < 0) {
        cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, plenumZ), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, plenumZ), path);
      } else {
        cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, cur.z), path);
      }
      cur = MepRoutingGeometry.appendPt(cur, Pt3(room.x, room.y, trunkZ), path);
    } else {
      final dx = c * lanePitch;
      if (Math.abs(dx) > 0.5) cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x + dx, cur.y, cur.z), path);
      cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, trunkZ), path);
    }
    return cur;
  }

  static function chooseCabinetExitAlong(router:MepRouter, storey:Storey, wall:Wall, baseAlong:Float,
      centeredIndex:Float, pitch:Float, radius:Float):Float {
    final desired = Math.max(80.0, Math.min(wall.length - 80.0, baseAlong + centeredIndex * pitch));
    if (Math.abs(centeredIndex) < 1e-6) return baseAlong;
    final box = router.plan.building.serviceBoxes.find(b -> b.level == storey.id
      && b.holds(MepRoutingGeometry.wallAt(wall, baseAlong, MepRoutingGeometry.wallDefaultSide(wall), -20.0).x,
      MepRoutingGeometry.wallAt(wall, baseAlong, MepRoutingGeometry.wallDefaultSide(wall), -20.0).y, b.z + 10));
    if (box == null) return desired;
    final minA = wall.vertical ? (box.y - wall.y + radius + 5.0) : (box.x - wall.x + radius + 5.0);
    final maxA = wall.vertical ? (box.y + box.depth - wall.y - radius - 5.0) : (box.x + box.width - wall.x - radius
      - 5.0);
    return Math.max(minA, Math.min(maxA, desired));
  }

  // ---------------------------------------------------------------------------
  // Plumbing & HVAC pipe routing
  // ---------------------------------------------------------------------------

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
        cur = MepRoutingGeometry.appendOrthogonalWithHops(pipeCtx, cur, vPt);
      }
      cur = MepRoutingGeometry.appendOrthogonalWithHops(pipeCtx, cur, MepRoutingGeometry.endpointPt(to));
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
        final trunkZ = MepRoutingGeometry.loftZAt(router, storey, (from.point.x + to.point.x) / 2,
          (from.point.y + to.point.y) / 2, dropMm, radius);
        final startLoft = MepRoutingGeometry.targetLoftEntry(from, trunkZ, radius);
        if (from.wall != null && from.wallOffset < 0) {
          final pz = MepRoutingGeometry.safePlenumZ(router, storey, from.wall, from.point.x, from.point.y, radius);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(from.point.x, from.point.y, pz), path);
          cur = MepRoutingGeometry.appendPt(cur, Pt3(startLoft.x, startLoft.y, pz), path);
        } else if (Math.abs(startLoft.x - cur.x) > 0.5 || Math.abs(startLoft.y - cur.y) > 0.5) {
          cur = MepRoutingGeometry.appendPt(cur, Pt3(startLoft.x, startLoft.y, cur.z), path);
        }
        cur = MepRoutingGeometry.appendPt(cur, Pt3(startLoft.x, startLoft.y, trunkZ), path);
        final endLoft = MepRoutingGeometry.targetLoftEntry(to, trunkZ, radius);
        cur = MepRoutingGeometry.routeLoftSpan({
          router: router,
          storey: storey,
          radius: radius,
          clearanceMm: clearanceMm,
          hops: hops,
          path: path
        }, cur, Pt3(endLoft.x, endLoft.y, trunkZ), 0.0);
        MepRoutingGeometry.appendDropToEndpoint(router, cur, to, pipe.corridor, radius, path);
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
        final skZ = MepRoutingGeometry.resolveSkirtingZ(router, storey, heightMm, radius);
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
        final face = MepRoutingGeometry.wallAt(wall, 0.0, MepRoutingGeometry.wallDefaultSide(wall), radius + 15.0);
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
    final h1 = MepRoutingGeometry.countXYClashes(router, c1, z, radius);
    final h2 = MepRoutingGeometry.countXYClashes(router, c2, z, radius);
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

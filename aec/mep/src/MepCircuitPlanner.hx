package materia.mep;

import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.mep.MepIntent.CircuitIntent;
import materia.mep.MepRouter.GirderHop;
import materia.mep.MepRouter.Pt3;
import materia.mep.MepRouter.ResolvedEndpoint;
import materia.mep.MepRouter.SkirtingEntry;

private typedef CabinetFanExit = {
  final index:Int;
  final total:Int;
  final lanePitch:Float;
  final trunkZ:Float;
  final radius:Float;
}

/** Trunk-and-branch electrical and telecom circuits along loft and hollow skirting corridors. */
internal class MepCircuitPlanner {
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
    if (useStar) return MepStarPlanner.routeStarCircuit(router, circuit, source, targets);
    return switch circuit.corridor {
      case HollowSkirting(heightMm, insetMm):
        routeSkirtingCircuit(router, circuit, source, targets, heightMm, insetMm);
      default:
        routeLoftCircuit(router, circuit, source, targets);
    };
  }

  static function routeSkirtingCircuit(router:MepRouter, circuit:CircuitIntent, source:ResolvedEndpoint,
      targets:Array<ResolvedEndpoint>, heightMm:Float, insetMm:Float):Result<Void, String> {
    final storey = source.storey;
    final loft = MepLoftGeometry.loftPolicy(circuit.corridor, circuit.loftTrunk);
    final labelBase = circuit.label == "" ? circuit.id : circuit.label;
    final radius = circuit.diameterMm / 2;
    final skirtingZ = MepWallGeometry.resolveSkirtingZ(router, storey, heightMm, radius);
    final srcCeilPt = MepLoftGeometry.ceilingProbe(source);
    final requestedTrunkZ = MepLoftGeometry.loftZAt(router, storey, srcCeilPt.x, srcCeilPt.y, loft.drop, radius);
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
        cur = MepLoftGeometry.appendOrthogonalWithHops(viaCtx, cur, vPt);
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
        ? MepWallGeometry.partitionSkirtingChains(storey, space, group, skirtingZ, insetMm, radius)
        : [for (ep in group) [MepWallGeometry.makeDirectSkirtingEntry(storey, ep, insetMm)]];
      for (chain in chains) allChains.push({roomKey: roomKey, space: space, chain: chain});
    }

    // Pre-select safe wall drops for every chain so feeder drops never collide across chains.
    final dropSpecs = [for (item in allChains) {
      final first = item.chain[0];
      final dropHint = MepWallGeometry.skirtingDropHint(item.space, item.chain, radius);
      final spec = MepLoftGeometry.chooseSafeWallDrop(router, storey, {
        wall: first.wall,
        side: first.endpoint.wallSide,
        preferredAlong: dropHint.preferred,
        skirtingZ: skirtingZ,
        insetMm: insetMm,
        trunkZ: trunkZ,
        radius: radius,
        avoidAlongs: dropHint.avoid
      });
      MepLoftGeometry.recordWallDrop(router, first.wall.id, spec.along);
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
            spineCur = MepLoftGeometry.routeLoftSpan({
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
      var cur = MepLoftGeometry.approachWallDrop({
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
          cur = MepWallGeometry.appendSkirtingWalk(router, cur, space,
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
      MepWallGeometry.appendSkirtingRiser(cur, lastEntry, skirtingZ, path);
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
        MepWallGeometry.appendSkirtingRiser(footNodes[idx], entry, skirtingZ, branchPath);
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
    final loft = MepLoftGeometry.loftPolicy(circuit.corridor, circuit.loftTrunk);
    final labelBase = circuit.label == "" ? circuit.id : circuit.label;
    final radius = circuit.diameterMm / 2;
    final srcCeilPt = MepLoftGeometry.ceilingProbe(source);
    final requestedTrunkZ = MepLoftGeometry.loftZAt(router, storey, srcCeilPt.x, srcCeilPt.y, loft.drop, radius);
    final corridorName = MepRoutingGeometry.corridorTag(circuit.corridor);

    // Order targets deterministically by nearest-neighbor from source to minimize trunk length.
    final ordered = MepWallGeometry.orderTargetsNearest(source, targets);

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
            final entry = MepLoftGeometry.targetLoftEntry(t, trunkZ, radius);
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
        final entry = MepLoftGeometry.targetLoftEntry(target, trunkZ, radius);
        final targetAtLoft = Math.abs(target.point.z - trunkZ) < 1.0 && target.wall == null;
        final jId = '${circuit.id}_j$edgeIndex';
        final destPt = targetAtLoft ? MepRoutingGeometry.endpointPt(target) : Pt3(entry.x, entry.y, trunkZ, jId,
          true);

        final edgeHops:Array<GirderHop> = [];
        final edgePath:Array<Pt3> = [parentNode];
        final cur = MepLoftGeometry.routeLoftSpan({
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
          MepLoftGeometry.appendDropToEndpoint(router, jNode, target, circuit.corridor, radius, dropPath);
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
      cur = MepLoftGeometry.appendOrthogonalWithHops(trunkCtx, cur, vPt);
    }

    final junctions:Array<Pt3> = [];
    for (i in 0...ordered.length) {
      final target = ordered[i];
      final entry = MepLoftGeometry.targetLoftEntry(target, trunkZ, radius);
      final targetAtLoft = Math.abs(target.point.z - trunkZ) < 1.0 && target.wall == null;
      final destPt = targetAtLoft ? MepRoutingGeometry.endpointPt(target) : Pt3(entry.x, entry.y, trunkZ);
      cur = MepLoftGeometry.routeLoftSpan(trunkCtx, cur, destPt, 0.0);
      if (i < ordered.length - 1) {
        final jId = '${circuit.id}_j${i + 1}';
        final jNode = Pt3(cur.x, cur.y, cur.z, jId, true);
        trunkPath[trunkPath.length - 1] = jNode;
        cur = jNode;
        junctions.push(jNode);
      } else if (!targetAtLoft) {
        MepLoftGeometry.appendDropToEndpoint(router, cur, target, circuit.corridor, radius, trunkPath);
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
      MepLoftGeometry.appendDropToEndpoint(router, junctions[i], target, circuit.corridor, radius, branchPath);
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
        final plenumZ = MepLoftGeometry.safePlenumZ(router, storey, wall, source.point.x, source.point.y, radius);
        final room = MepWallGeometry.wallAt(wall, source.wallAlong, source.wallSide, MepRouter.ROOM_EXIT_OFFSET);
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
        final pos = wall != null ? MepWallGeometry.wallAt(wall, source.wallAlong, source.wallSide, inward)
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
      final plenumZ = MepLoftGeometry.safePlenumZ(router, storey, wall, source.point.x, source.point.y, radius);
      final room = MepWallGeometry.wallAt(wall, source.wallAlong, source.wallSide, MepRouter.ROOM_EXIT_OFFSET);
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

  internal static function cabinetExitSequence(router:MepRouter, source:ResolvedEndpoint, exit:CabinetFanExit,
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
      final plenumZ = MepLoftGeometry.safePlenumZ(router, storey, wall, source.point.x, source.point.y, radius);
      final alongShift = chooseCabinetExitAlong(router, storey, wall, source.wallAlong, c, lanePitch, radius);
      // Fan out orthogonally inside cabinet zone so star conduits leave in non-collinear directions.
      final exitXY = MepWallGeometry.wallAt(wall, alongShift, source.wallSide, source.wallOffset);
      if (Math.abs(alongShift - source.wallAlong) > 0.5) {
        final zStagger = if (total > 3)(if (index % 2 == 0) 0.0 else lanePitch) else 0.0;
        if (zStagger > 0) cur = MepRoutingGeometry.appendPt(cur, Pt3(cur.x, cur.y, cur.z + zStagger), path);
        cur = MepRoutingGeometry.appendPt(cur, Pt3(exitXY.x, exitXY.y, cur.z), path);
      }
      final room = MepWallGeometry.wallAt(wall, alongShift, source.wallSide,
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
      && b.holds(MepWallGeometry.wallAt(wall, baseAlong, MepWallGeometry.wallDefaultSide(wall), -20.0).x,
      MepWallGeometry.wallAt(wall, baseAlong, MepWallGeometry.wallDefaultSide(wall), -20.0).y, b.z + 10));
    if (box == null) return desired;
    final minA = wall.vertical ? (box.y - wall.y + radius + 5.0) : (box.x - wall.x + radius + 5.0);
    final maxA = wall.vertical ? (box.y + box.depth - wall.y - radius - 5.0) : (box.x + box.width - wall.x - radius
      - 5.0);
    return Math.max(minA, Math.min(maxA, desired));
  }
}

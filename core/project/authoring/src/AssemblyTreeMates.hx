package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.ComponentDiagnostic;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import std.collections.ReadonlyArray;

/** Places the occurrences of an open mate tree: rigid mates first, then joint values. */
internal class AssemblyTreeMates {
  /**
   * Topological BFS rigid port-to-port mate solver for occurrences that omit an explicit pose.
   *
   * - Wave 1 seeds every occurrence with `hasExplicitPose == true` at its authored pose and solves
   *   connected un-posed occurrences via `child.pose = parent.pose * parent.portB * invert(child.portA)`.
   * - Wave 2 seeds remaining in-degree 0 roots at their default identity pose and propagates BFS.
   * - Wave 3 emits `assembly.rigidMateCycle` diagnostics for any ungrounded cycle without looping.
   * - Conflicting redundant fixed mates on an auto-solved occurrence emit `assembly.overConstrainedMate`.
   * - Explicit authored poses are never overwritten.
   */
  public static function solveRigidMates(resolved:ReadonlyArray<ResolvedOccurrence>, mates:ReadonlyArray<AssemblyMate>,
      occOffsets:Map<String, Int>, diagnostics:Array<ComponentDiagnostic>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):{
        poses:Map<String, BlueprintPose>,
        rigidChildren:Map<String, Array<String>>
      } {
    final poses = Map<String, BlueprintPose>();
    final rigidChildren = Map<String, Array<String>>();
    final occById = Map<String, ResolvedOccurrence>();
    for (occ in resolved) {
      occById.set(occ.id, occ);
      poses.set(occ.id, occ.pose);
    }

    final edges:Array<{
      mateIndex:Int,
      mate:AssemblyMate,
      fromOcc:String,
      toOcc:String,
      fromPose:BlueprintPose,
      toPose:BlueprintPose,
      alignPose:BlueprintPose,
      fixed:Bool
    }> = [];
    final adj = Map<String, Array<{
      mateIndex:Int,
      mate:AssemblyMate,
      fromOcc:String,
      toOcc:String,
      neighbor:String,
      myPort:BlueprintPose,
      neighborPort:BlueprintPose,
      alignPose:BlueprintPose,
      fixed:Bool,
      reversed:Bool
    }>>();

    function addAdj(owner:String, entry:{
      mateIndex:Int,
      mate:AssemblyMate,
      fromOcc:String,
      toOcc:String,
      neighbor:String,
      myPort:BlueprintPose,
      neighborPort:BlueprintPose,
      alignPose:BlueprintPose,
      fixed:Bool,
      reversed:Bool
    }):Void {
      var list = adj.get(owner);
      if (list == null) {
        list = [];
        adj.set(owner, list);
      }
      list.push(entry);
    }

    for (i in 0...mates.length) {
      final m = mates[i];
      final normKind = m.kind.trim().toLowerCase();
      final isFixed = normKind == "fixed";
      final isKin = m.isKinematic();
      if (!isFixed && !isKin) continue;
      final f = AssemblyPortReferences.splitPortRef(m.from);
      final t = AssemblyPortReferences.splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      final fromOcc = occById.get(f.occId);
      final toOcc = occById.get(t.occId);
      if (fromOcc == null || toOcc == null) continue;
      final fromPortPose = AssemblyPortReferences.resolvedLocalPortPose(fromOcc, f.portName, extraPortFrames);
      final toPortPose = AssemblyPortReferences.resolvedLocalPortPose(toOcc, t.portName, extraPortFrames);
      if (fromPortPose == null || toPortPose == null) continue;
      final alignPose = mateAlignmentPose(m);

      edges.push({
        mateIndex: i,
        mate: m,
        fromOcc: f.occId,
        toOcc: t.occId,
        fromPose: fromPortPose,
        toPose: toPortPose,
        alignPose: alignPose,
        fixed: isFixed
      });
      addAdj(f.occId, {
        mateIndex: i,
        mate: m,
        fromOcc: f.occId,
        toOcc: t.occId,
        neighbor: t.occId,
        myPort: fromPortPose,
        neighborPort: toPortPose,
        alignPose: alignPose,
        fixed: isFixed,
        reversed: false
      });
      if (isFixed) {
        addAdj(t.occId, {
          mateIndex: i,
          mate: m,
          fromOcc: f.occId,
          toOcc: t.occId,
          neighbor: f.occId,
          myPort: toPortPose,
          neighborPort: fromPortPose,
          alignPose: alignPose.invert(),
          fixed: true,
          reversed: true
        });
      }
    }

    if (edges.length == 0) return {poses: poses, rigidChildren: rigidChildren};

    final solved = Map<String, Bool>();
    final solvedViaReverse = Map<String, Bool>();
    final usedMate = Map<Int, Bool>();

    function recordRigidChild(parentId:String, childId:String):Void {
      var list = rigidChildren.get(parentId);
      if (list == null) {
        list = [];
        rigidChildren.set(parentId, list);
      }
      if (!list.contains(childId)) list.push(childId);
    }

    function runBfs(seeds:Array<String>):Void {
      final expanded:Array<String> = [];
      final queue:Array<String> = [];
      for (id in seeds) {
        final occ = occById.get(id);
        if (occ == null || solved.exists(id)) continue;
        solved.set(id, true);
        poses.set(id, occ.pose);
        queue.push(id);
        expanded.push(id);
      }

      // Pass A: prioritize forward (from -> to) mates before reversed fixed mates so explicit-override
      // downstream children never override a parent -> child solve regardless of declaration order.
      var head = 0;
      while (head < queue.length) {
        final curId = queue[head++];
        final curPose = poses.get(curId);
        if (curPose == null) continue;
        final steps = adj.get(curId);
        if (steps == null) continue;
        for (step in steps) {
          if (step.reversed) continue;
          final nbId = step.neighbor;
          if (!solved.exists(nbId)) {
            final nbPose = curPose.compose(step.myPort).compose(step.alignPose).compose(step.neighborPort.invert());
            poses.set(nbId, nbPose);
            solved.set(nbId, true);
            usedMate.set(step.mateIndex, true);
            recordRigidChild(curId, nbId);
            queue.push(nbId);
            expanded.push(nbId);
          }
        }
      }

      // Pass B: solve any remaining connected occurrences via reversed fixed mates (and propagate forward).
      final revQueue = [for (id in expanded) id];
      var revHead = 0;
      while (revHead < revQueue.length) {
        final curId = revQueue[revHead++];
        final curPose = poses.get(curId);
        if (curPose == null) continue;
        final steps = adj.get(curId);
        if (steps == null) continue;
        for (step in steps) {
          final nbId = step.neighbor;
          if (!solved.exists(nbId)) {
            final nbPose = curPose.compose(step.myPort).compose(step.alignPose).compose(step.neighborPort.invert());
            poses.set(nbId, nbPose);
            solved.set(nbId, true);
            if (step.reversed) solvedViaReverse.set(nbId, true);
            usedMate.set(step.mateIndex, true);
            recordRigidChild(curId, nbId);
            revQueue.push(nbId);
          }
        }
      }
    }

    // Wave 1: seed occurrences that are grounded or explicitly author a pose (unless grounded == false).
    final explicitSeeds = [
      for (occ in resolved)
        if (occ.grounded == true || (occ.grounded == null && occ.hasExplicitPose)) occ.id
    ];
    runBfs(explicitSeeds);

    // Wave 2: seed remaining ungrounded roots (in-degree 0 in the unsolved mate subgraph) at identity.
    final inDeg = Map<String, Int>();
    for (edge in edges) {
      if (!solved.exists(edge.fromOcc) && !solved.exists(edge.toOcc)) {
        inDeg.set(edge.toOcc, (inDeg.get(edge.toOcc) ?? 0) + 1);
      }
    }
    final rootSeeds = [for (occ in resolved) if (!solved.exists(occ.id) && (inDeg.get(occ.id) ?? 0) == 0) occ.id];
    runBfs(rootSeeds);

    // Check unused fixed mates for genuine over-constraints on auto-solved occurrences.
    // A mate whose `to` occurrence explicitly authors its own pose is an intentional override
    // unless `from` was itself solved in reverse (two reversed mates competing to place `from`).
    for (edge in edges) {
      if (!edge.fixed || usedMate.exists(edge.mateIndex)) continue;
      if (!solved.exists(edge.fromOcc) || !solved.exists(edge.toOcc)) continue;
      final fromOcc = occById.get(edge.fromOcc);
      final toOcc = occById.get(edge.toOcc);
      if (fromOcc == null || toOcc == null) continue;
      final constrainsTarget = !toOcc.hasExplicitPose
        || (!fromOcc.hasExplicitPose && solvedViaReverse.exists(edge.fromOcc));
      if (!constrainsTarget) continue;
      final fromPose = poses.get(edge.fromOcc);
      final toPose = poses.get(edge.toOcc);
      if (fromPose == null || toPose == null) continue;
      final worldA = fromPose.compose(edge.fromPose).compose(edge.alignPose);
      final worldB = toPose.compose(edge.toPose);
      if (!worldA.closeTo(worldB)) {
        final ownerId = edge.mate.id ?? (if (edge.mate.label.trim() != "") edge.mate.label else edge.toOcc);
        diagnostics.push(ComponentDiagnostic("assembly.overConstrainedMate", ownerId,
          'Fixed mate "$ownerId" conflicts with already-solved rigid pose between #${edge.fromOcc} and #${edge.toOcc}',
          Warning, edge.mate.offset));
      }
    }

    // Wave 3: any occurrence still unsolved is blocked by an ungrounded rigid mate cycle.
    for (occ in resolved) {
      if (!solved.exists(occ.id)) {
        poses.set(occ.id, occ.pose);
        diagnostics.push(ComponentDiagnostic("assembly.rigidMateCycle", occ.id,
          'Occurrence #${occ.id} is part of an ungrounded rigid mate cycle and has no explicit pose', Error,
          occOffsets.get(occ.id)));
      }
    }

    return {poses: poses, rigidChildren: rigidChildren};
  }

  public static function applyKinematicMates(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, ?restPoses:Map<String, BlueprintPose>,
      ?jointOverrides:Map<String, Float>, ?rigidChildren:Map<String, Array<String>>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Map<String, BlueprintPose> {
    final poses = Map<String, BlueprintPose>();
    final occById = Map<String, ResolvedOccurrence>();
    final occIndex = Map<String, Int>();
    for (i in 0...resolved.length) {
      final occ = resolved[i];
      occById.set(occ.id, occ);
      occIndex.set(occ.id, i);
      poses.set(occ.id, restPoses?.get(occ.id) ?? occ.pose);
    }

    function effectiveValue(mate:AssemblyMate, toOcc:String):Float {
      if (jointOverrides != null) {
        if (mate.id != null && jointOverrides.exists(mate.id)) return jointOverrides.get(mate.id) ?? mate.value;
        if (jointOverrides.exists(toOcc)) return jointOverrides.get(toOcc) ?? mate.value;
        if (mate.label.trim() != "" && jointOverrides.exists(mate.label))
          return jointOverrides.get(mate.label) ?? mate.value;
      }
      return mate.value;
    }

    // Build directed mate graph (fromOcc -> toOcc) for topological ordering and downstream propagation.
    final childrenByOcc = Map<String, Array<String>>();
    final inDegree = Map<String, Int>();
    for (occ in resolved) inDegree.set(occ.id, 0);

    final parsedMates:Array<{
      mate:AssemblyMate,
      index:Int,
      fromOcc:String,
      fromPort:String,
      toOcc:String,
      toPort:String
    }> = [];
    var hasActive = false;
    for (i in 0...mates.length) {
      final m = mates[i];
      final f = AssemblyPortReferences.splitPortRef(m.from);
      final t = AssemblyPortReferences.splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      if (!occById.exists(f.occId) || !occById.exists(t.occId)) continue;
      parsedMates.push({
        mate: m,
        index: i,
        fromOcc: f.occId,
        fromPort: f.portName,
        toOcc: t.occId,
        toPort: t.portName
      });
      // If a fixed mate was solved in reverse (toOcc -> fromOcc) during rigid mate solving,
      // orient its downstream propagation edge along the solved parent -> child direction.
      final reversedFixed = !m.isKinematic() && rigidChildren != null
        && (rigidChildren.get(t.occId)?.contains(f.occId) == true);
      final edgeParent = reversedFixed ? t.occId : f.occId;
      final edgeChild = reversedFixed ? f.occId : t.occId;
      var list = childrenByOcc.get(edgeParent);
      if (list == null) {
        list = [];
        childrenByOcc.set(edgeParent, list);
      }
      if (!list.contains(edgeChild)) {
        list.push(edgeChild);
        inDegree.set(edgeChild, (inDegree.get(edgeChild) ?? 0) + 1);
      }
      if (m.isKinematic() && effectiveValue(m, t.occId) != 0.0) hasActive = true;
    }
    if (!hasActive) return poses;

    // Kahn's topological sort for deterministic parent-before-child evaluation.
    final topoRank = Map<String, Int>();
    final queue:Array<String> = [];
    for (occ in resolved) {
      if ((inDegree.get(occ.id) ?? 0) == 0) queue.push(occ.id);
    }
    var head = 0;
    var rank = 0;
    while (head < queue.length) {
      final cur = queue[head++];
      topoRank.set(cur, rank++);
      final kids = childrenByOcc.get(cur);
      if (kids == null) continue;
      for (kid in kids) {
        final nextDeg = (inDegree.get(kid) ?? 0) - 1;
        inDegree.set(kid, nextDeg);
        if (nextDeg == 0) queue.push(kid);
      }
    }
    for (occ in resolved) {
      if (!topoRank.exists(occ.id)) topoRank.set(occ.id, rank++);
    }

    parsedMates.sort((a, b) -> {
      final ra = topoRank.get(a.fromOcc) ?? 0;
      final rb = topoRank.get(b.fromOcc) ?? 0;
      if (ra != rb) return ra < rb ? -1 : 1;
      return if (a.index < b.index) -1 else if (a.index > b.index) 1 else 0;
    });

    for (entry in parsedMates) {
      final mate = entry.mate;
      if (!mate.isKinematic()) continue;
      final q = effectiveValue(mate, entry.toOcc);
      if (!Math.isFinite(q) || q == 0.0) continue;

      final parentOcc = occById.get(entry.fromOcc);
      final childOcc = occById.get(entry.toOcc);
      final parentPose = poses.get(entry.fromOcc);
      final childPose = poses.get(entry.toOcc);
      if (parentOcc == null || childOcc == null || parentPose == null || childPose == null) continue;

      final jointFrame = resolveJointFrame(parentOcc, entry.fromPort, parentPose, childOcc, entry.toPort, childPose,
        extraPortFrames);
      final w = jointFrame.transformVector(mate.axisX, mate.axisY, mate.axisZ);
      final wLen = Math.sqrt(w.x * w.x + w.y * w.y + w.z * w.z);
      if (wLen <= 1e-9) continue;
      final ux = w.x / wLen;
      final uy = w.y / wLen;
      final uz = w.z / wLen;

      final normKind = mate.kind.trim().toLowerCase();
      final delta:BlueprintPose = if (normKind == "prismatic") {
        BlueprintPose.translate(ux * q, uy * q, uz * q);
      } else {
        BlueprintPose.rotationAroundAxisDeg(jointFrame.ox, jointFrame.oy, jointFrame.oz, ux, uy, uz, q);
      };

      // Propagate rigid transform to child and all downstream occurrences in its kinematic subtree.
      final subtree = collectDownstream(entry.toOcc, entry.fromOcc, childrenByOcc);
      for (id in subtree) {
        final existing = poses.get(id);
        if (existing != null) poses.set(id, delta.compose(existing));
      }
    }

    return poses;
  }

  static function mateAlignmentPose(mate:AssemblyMate):BlueprintPose {
    final flip = mate.align == "face_to_face";
    if (!flip && mate.roll == 0.0 && mate.offsetX == 0.0 && mate.offsetY == 0.0 && mate.offsetZ == 0.0) {
      return BlueprintPose.identity();
    }
    final rad = mate.roll * Math.PI / 180.0;
    final rawC = Math.cos(rad);
    final rawS = Math.sin(rad);
    final c = Math.abs(rawC) < 1e-15 ? 0.0 : rawC;
    final s = Math.abs(rawS) < 1e-15 ? 0.0 : rawS;
    if (flip) {
      return BlueprintPose(mate.offsetX, mate.offsetY, mate.offsetZ,
        c, s, 0.0,
        s, -c, 0.0,
        0.0, 0.0, -1.0);
    }
    return BlueprintPose(mate.offsetX, mate.offsetY, mate.offsetZ,
      c, s, 0.0,
      -s, c, 0.0,
      0.0, 0.0, 1.0);
  }

  static function resolveJointFrame(parentOcc:ResolvedOccurrence, fromPortName:String, parentPose:BlueprintPose,
      childOcc:ResolvedOccurrence, toPortName:String, childPose:BlueprintPose,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):BlueprintPose {
    final localFrom = AssemblyPortReferences.resolvedLocalPortPose(parentOcc, fromPortName, extraPortFrames);
    if (localFrom != null) return parentPose.compose(localFrom);
    final localTo = AssemblyPortReferences.resolvedLocalPortPose(childOcc, toPortName, extraPortFrames);
    if (localTo != null) return childPose.compose(localTo);
    return BlueprintPose(childPose.ox, childPose.oy, childPose.oz,
      parentPose.xx, parentPose.xy, parentPose.xz,
      parentPose.yx, parentPose.yy, parentPose.yz,
      parentPose.zx, parentPose.zy, parentPose.zz);
  }

  static function collectDownstream(startOcc:String, parentOcc:String,
      childrenByOcc:Map<String, Array<String>>):Array<String> {
    final visited = Map<String, Bool>();
    final out:Array<String> = [];
    visited.set(parentOcc, true);
    if (!visited.exists(startOcc)) {
      visited.set(startOcc, true);
      out.push(startOcc);
    }
    var head = 0;
    while (head < out.length) {
      final cur = out[head++];
      final kids = childrenByOcc.get(cur);
      if (kids == null) continue;
      for (kid in kids) {
        if (!visited.exists(kid)) {
          visited.set(kid, true);
          out.push(kid);
        }
      }
    }
    return out;
  }
}

package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPattern;
import materia.component.ComponentDiagnostic;
import materia.kinematics.AssemblyConstraintSolver;
import materia.kinematics.AssemblyMateInference.InferredMateJoint;
import materia.kinematics.solve.ConstraintDiagnosis.DiagnosisReport;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** What one solve of an assembly's mates starts from. New findings go to `diagnostics`. */
internal typedef SolvePassParams = {
  final authoredResolved:ReadonlyArray<ResolvedOccurrence>;
  final mates:ReadonlyArray<AssemblyMate>;
  final lengthUnit:String;
  final occOffsets:Map<String, Int>;
  final extraPortFrames:Null<Map<String, Map<String, BlueprintPose>>>;
  final patterns:ReadonlyArray<BlueprintPattern>;
  final diagnostics:Array<ComponentDiagnostic>;
}

/** The occurrences an assembly has once its mates are solved and its patterns expanded. */
internal typedef SolvePassResult = {
  final resolved:Array<ResolvedOccurrence>;
  final resolvedById:Map<String, ResolvedOccurrence>;
  final restPoses:Map<String, BlueprintPose>;
  final rigidChildren:Map<String, Array<String>>;
  final constraintDiagnosis:Null<DiagnosisReport>;
  final freeDofs:Int;
  final movableOccurrences:Array<String>;
  final pendingTopologyMates:Array<String>;
  final inferredJoints:Array<InferredMateJoint>;
}

/** The authored mate behind one solver mate. */
internal typedef BuiltConstraintMateMeta = {
  final ownerId:String;
  final offset:Int;
  final mateKey:String;
  final explicitValue:Bool;
  final isKinematic:Bool;
  final isGeometric:Bool;
}

/** The bodies and mates the constraint solver takes, and the authored mate of each solver mate ID. */
internal typedef BuiltConstraintSystem = {
  final bodies:Array<ConstraintBody>;
  final mates:Array<ConstraintMate>;
  final metaBySolverId:Map<String, BuiltConstraintMateMeta>;
}

/**
 * Solves an assembly's mates by the open-tree fast path or the numerical constraint solver, then expands its
 * patterns.
 */
internal class AssemblyMateSolver {
  public static function solveAssemblyPass(params:SolvePassParams):SolvePassResult {
    final resolved = params.authoredResolved;
    final mates = params.mates;
    final extraPorts = params.extraPortFrames;
    final diagnostics = params.diagnostics;

    final resolvedById = Map<String, ResolvedOccurrence>();
    for (occ in resolved) resolvedById.set(occ.id, occ);

    final pendingTopologyMates = collectPendingTopologyMates(resolvedById, mates, extraPorts);
    final restPoses = Map<String, BlueprintPose>();
    var rigidChildren = Map<String, Array<String>>();
    var constraintDiagnosis:Null<DiagnosisReport> = null;
    var freeDofs = 0;
    var movableOccurrences:Array<String> = [];
    var inferredJoints:Array<InferredMateJoint> = [];
    var finalResolved:Array<ResolvedOccurrence> = [];

    if (needsGeneralSolver(resolved, mates, extraPorts)) {
      final generalResult = solveGeneralMates(resolved, mates, params.lengthUnit, diagnostics, extraPorts);
      constraintDiagnosis = generalResult.diagnosis;
      freeDofs = generalResult.freeDofs;
      movableOccurrences = generalResult.movableOccurrences;
      inferredJoints = generalResult.inferredJoints;
      for (occ in resolved) {
        final solvedPose = generalResult.poses.get(occ.id) ?? occ.pose;
        restPoses.set(occ.id, solvedPose);
        final updated = occ.withPose(solvedPose);
        finalResolved.push(updated);
        resolvedById.set(updated.id, updated);
      }
    } else {
      final rigidResult = AssemblyTreeMates.solveRigidMates(resolved, mates, params.occOffsets, diagnostics,
        extraPorts);
      rigidChildren = rigidResult.rigidChildren;
      final rigidResolved:Array<ResolvedOccurrence> = [];
      for (occ in resolved) {
        final solvedPose = rigidResult.poses.get(occ.id) ?? occ.pose;
        restPoses.set(occ.id, solvedPose);
        final updated = occ.withPose(solvedPose);
        rigidResolved.push(updated);
        resolvedById.set(updated.id, updated);
      }

      var hasActiveKinematic = false;
      for (m in mates) {
        if (m.isKinematic() && m.value != 0.0) {
          hasActiveKinematic = true;
          break;
        }
      }

      finalResolved = if (!hasActiveKinematic) {
        rigidResolved;
      } else {
        final shiftedPoses = AssemblyTreeMates.applyKinematicMates(rigidResolved, mates, restPoses, null,
          rigidResult.rigidChildren, extraPorts);
        final updatedList:Array<ResolvedOccurrence> = [];
        for (occ in rigidResolved) {
          final nextPose = shiftedPoses.get(occ.id) ?? occ.pose;
          final updatedOcc = occ.withPose(nextPose);
          updatedList.push(updatedOcc);
          resolvedById.set(updatedOcc.id, updatedOcc);
        }
        updatedList;
      };
    }

    final expanded = if (params.patterns.length > 0) {
      AssemblyPatternExpander.expandPatterns(finalResolved, params.patterns, diagnostics);
    } else {
      {resolved: finalResolved, byId: resolvedById};
    };

    return {
      resolved: expanded.resolved,
      resolvedById: expanded.byId,
      restPoses: restPoses,
      rigidChildren: rigidChildren,
      constraintDiagnosis: constraintDiagnosis,
      freeDofs: freeDofs,
      movableOccurrences: movableOccurrences,
      pendingTopologyMates: pendingTopologyMates,
      inferredJoints: inferredJoints
    };
  }

  static function collectPendingTopologyMates(resolvedById:Map<String, ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Array<String> {
    final pending:Array<String> = [];
    for (m in mates) {
      final f = AssemblyPortReferences.splitPortRef(m.from);
      final t = AssemblyPortReferences.splitPortRef(m.to);
      if (f == null || t == null) continue;
      final fromPort = resolvedById.get(f.occId)?.blueprint?.port(f.portName);
      final toPort = resolvedById.get(t.occId)?.blueprint?.port(t.portName);
      final fromPending = (AssemblyPortReferences.isFacePort(f.portName)
        || (fromPort != null && fromPort.anchor.match(TopologyAnchor(_))))
        && extraPortFrames?.get(f.occId)?.get(f.portName) == null;
      final toPending = (AssemblyPortReferences.isFacePort(t.portName)
        || (toPort != null && toPort.anchor.match(TopologyAnchor(_))))
        && extraPortFrames?.get(t.occId)?.get(t.portName) == null;
      if (fromPending || toPending) {
        final ownerId = AssemblyCouplings.mateOwnerId(m);
        if (!pending.contains(ownerId)) pending.push(ownerId);
      }
    }
    return pending;
  }

  public static function needsGeneralSolver(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Bool {
    if (mates.length == 0) return false;
    final occById = Map<String, ResolvedOccurrence>();
    final groundedNode = Map<String, Bool>();
    var hasExplicitGrounded = false;
    for (occ in resolved) {
      occById.set(occ.id, occ);
      if (occ.grounded != null) hasExplicitGrounded = true;
      if (occ.grounded == true) groundedNode.set(occ.id, true);
    }

    // Collect valid resolved-frame mates; any geometric mate immediately activates the numerical solver.
    final edges:Array<{u:String, v:String, kinematic:Bool}> = [];
    for (m in mates) {
      final kind = ConstraintMateKind.parse(m.kind);
      if (kind == null) continue;
      final f = AssemblyPortReferences.splitPortRef(m.from);
      final t = AssemblyPortReferences.splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      final fromOcc = occById.get(f.occId);
      final toOcc = occById.get(t.occId);
      if (fromOcc == null || toOcc == null) continue;
      if (AssemblyPortReferences.resolvedLocalPortPose(fromOcc, f.portName, extraPortFrames) == null
        || AssemblyPortReferences.resolvedLocalPortPose(toOcc, t.portName, extraPortFrames) == null) {
        continue;
      }

      if (m.isGeometric()) return true;
      final u = groundedNode.exists(f.occId) ? "__WORLD__" : f.occId;
      final v = groundedNode.exists(t.occId) ? "__WORLD__" : t.occId;
      edges.push({u: u, v: v, kinematic: m.isKinematic()});
    }

    if (edges.length == 0) return false;

    // Contract all grounded occurrences into __WORLD__: an edge belongs to a closed loop (either a body cycle
    // or a dual-grounded bridge) iff removing it leaves its endpoints still connected (it is not a bridge).
    function isNonBridge(skipIndex:Int):Bool {
      final target = edges[skipIndex];
      if (target.u == target.v) return true;
      final visited = Map<String, Bool>();
      final queue = [target.u];
      visited.set(target.u, true);
      var head = 0;
      while (head < queue.length) {
        final cur = queue[head++];
        for (i in 0...edges.length) {
          if (i == skipIndex) continue;
          final e = edges[i];
          final nb:Null<String> = if (e.u == cur) e.v else if (e.v == cur) e.u else null;
          if (nb == null) continue;
          if (nb == target.v) return true;
          if (!visited.exists(nb)) {
            visited.set(nb, true);
            queue.push(nb);
          }
        }
      }
      return false;
    }

    for (i in 0...edges.length) {
      if ((edges[i].kinematic || hasExplicitGrounded) && isNonBridge(i)) return true;
    }
    return false;
  }

  public static function buildConstraintSystem(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, extraPortFrames:Null<Map<String, Map<String, BlueprintPose>>>,
      useCurrentPoses:Bool):BuiltConstraintSystem {
    final occById = Map<String, ResolvedOccurrence>();
    for (occ in resolved) occById.set(occ.id, occ);

    final seedPoses:Null<Map<String, BlueprintPose>> = if (useCurrentPoses) {
      null;
    } else {
      final seedDiag:Array<ComponentDiagnostic> = [];
      final seedOffsets = Map<String, Int>();
      AssemblyTreeMates.solveRigidMates(resolved, mates, seedOffsets, seedDiag, extraPortFrames).poses;
    };

    // Determine grounding per occurrence: explicit `grounded` wins; otherwise explicit pose acts as grounded seed.
    final isGrounded = Map<String, Bool>();
    for (occ in resolved) {
      final g = if (occ.grounded == true) true
        else if (occ.grounded == false) false
        else occ.hasExplicitPose;
      isGrounded.set(occ.id, g);
    }

    // Collect valid resolved-port mates and assign unique solver IDs.
    final constraintMates:Array<ConstraintMate> = [];
    final metaBySolverId = Map<String, BuiltConstraintMateMeta>();
    final usedIds = Map<String, Bool>();
    final adj = Map<String, Array<String>>();
    final inDeg = Map<String, Int>();

    function pushAdj(u:String, v:String):Void {
      var list = adj.get(u);
      if (list == null) {
        list = [];
        adj.set(u, list);
      }
      if (!list.contains(v)) list.push(v);
    }

    for (i in 0...mates.length) {
      final m = mates[i];
      final kind = ConstraintMateKind.parse(m.kind);
      if (kind == null) continue;
      final f = AssemblyPortReferences.splitPortRef(m.from);
      final t = AssemblyPortReferences.splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      final fromOcc = occById.get(f.occId);
      final toOcc = occById.get(t.occId);
      if (fromOcc == null || toOcc == null) continue;
      if (AssemblyPortReferences.resolvedLocalPortPose(fromOcc, f.portName, extraPortFrames) == null
        || AssemblyPortReferences.resolvedLocalPortPose(toOcc, t.portName, extraPortFrames) == null) {
        continue;
      }

      final ownerId = AssemblyCouplings.mateOwnerId(m);
      final solverId = usedIds.exists(ownerId) ? '${ownerId}#${i}' : ownerId;
      usedIds.set(solverId, true);
      metaBySolverId.set(solverId, {
        ownerId: ownerId,
        offset: m.offset,
        mateKey: AssemblyCouplings.mateCanonicalKey(m),
        explicitValue: m.explicitValue,
        isKinematic: m.isKinematic(),
        isGeometric: m.isGeometric()
      });

      pushAdj(f.occId, t.occId);
      pushAdj(t.occId, f.occId);
      inDeg.set(t.occId, (inDeg.get(t.occId) ?? 0) + 1);

      final alignForSolver:Null<String> = if (kind == ConstraintMateKind.Planar || kind == ConstraintMateKind.Coaxial
        || kind == ConstraintMateKind.Parallel) {
          m.explicitAlign ? m.align : null;
        } else {
        m.align;
      };

      constraintMates.push({
        id: solverId,
        fromBody: f.occId,
        fromPort: f.portName,
        toBody: t.occId,
        toPort: t.portName,
        kind: kind,
        align: alignForSolver,
        rollDeg: m.roll,
        offsetX: m.offsetX,
        offsetY: m.offsetY,
        offsetZ: m.offsetZ,
        distance: m.distance,
        angleDeg: m.angle,
        axis: Vec3(m.axisX, m.axisY, m.axisZ),
        min: m.min,
        max: m.max,
        value: m.value,
        driven: m.explicitValue
      });
    }

    // Fallback grounding for connected mated components where no occurrence is grounded and at least one
    // left `grounded` unspecified (matching `solveRigidMates` Wave 2).
    final visited = Map<String, Bool>();
    for (occ in resolved) {
      if (visited.exists(occ.id) || !adj.exists(occ.id)) continue;
      final comp:Array<String> = [];
      final queue = [occ.id];
      visited.set(occ.id, true);
      var head = 0;
      while (head < queue.length) {
        final cur = queue[head++];
        comp.push(cur);
        final neighbors = adj.get(cur);
        if (neighbors == null) continue;
        for (nb in neighbors) {
          if (!visited.exists(nb)) {
            visited.set(nb, true);
            queue.push(nb);
          }
        }
      }
      var hasGroundedInComp = false;
      for (id in comp) {
        if (isGrounded.get(id) == true) {
          hasGroundedInComp = true;
          break;
        }
      }
      if (!hasGroundedInComp) {
        var anchor:Null<String> = null;
        for (id in comp) {
          final cOcc = occById.get(id);
          if (cOcc != null && cOcc.grounded == null && (inDeg.get(id) ?? 0) == 0) {
            anchor = id;
            break;
          }
        }
        if (anchor == null) {
          for (id in comp) {
            final cOcc = occById.get(id);
            if (cOcc != null && cOcc.grounded == null) {
              anchor = id;
              break;
            }
          }
        }
        if (anchor != null) isGrounded.set(anchor, true);
      }
    }

    final bodies:Array<ConstraintBody> = [];
    for (occ in resolved) {
      if (occ.isPatternInstance) continue;
      final ports = Map<String, Transform3>();
      final extraOccPorts = extraPortFrames?.get(occ.id);
      if (extraOccPorts != null) {
        for (portName => localPose in extraOccPorts) {
          ports.set(portName, localPose.toTransform3());
        }
      }
      final bp = occ.blueprint;
      if (bp != null) {
        for (port in bp.ports) {
          if (port.anchor is DatumFrame(localPose)) {
            ports.set(port.name, localPose.toTransform3());
          }
        }
      }
      final seedPose = seedPoses?.get(occ.id) ?? occ.pose;
      bodies.push({
        id: occ.id,
        initialPose: seedPose.toTransform3(),
        grounded: isGrounded.get(occ.id) == true,
        ports: ports
      });
    }

    return {
      bodies: bodies,
      mates: constraintMates,
      metaBySolverId: metaBySolverId
    };
  }

  public static function solveGeneralMates(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>,
      lengthUnit:String, diagnostics:Array<ComponentDiagnostic>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):{
        poses:Map<String, BlueprintPose>,
        diagnosis:Null<DiagnosisReport>,
        freeDofs:Int,
        movableOccurrences:Array<String>,
        inferredJoints:Array<InferredMateJoint>
      } {
    final built = buildConstraintSystem(resolved, mates, extraPortFrames, false);
    final metaBySolverId = built.metaBySolverId;
    final solveResult = AssemblyConstraintSolver.solve(built.bodies, built.mates, {lengthUnit: lengthUnit});
    final solvedPoses = Map<String, BlueprintPose>();
    for (occ in resolved) {
      final t = solveResult.poses.get(occ.id);
      solvedPoses.set(occ.id, t != null ? BlueprintPose.fromTransform3(t) : occ.pose);
    }

    for (solverId in solveResult.impliedMates) {
      final meta = metaBySolverId.get(solverId);
      final ownerId = meta?.ownerId ?? solverId;
      diagnostics.push(ComponentDiagnostic("assembly.impliedMate", ownerId,
        'Mate "$ownerId" is redundant (fully implied by other assembly mates)', Warning, meta?.offset));
    }

    if (!solveResult.converged) {
      final emittedConflict = Map<String, Bool>();
      for (solverId in solveResult.conflictingMates) {
        final meta = metaBySolverId.get(solverId);
        final ownerId = meta?.ownerId ?? solverId;
        emittedConflict.set(solverId, true);
        diagnostics.push(ComponentDiagnostic("assembly.conflictingMate", ownerId,
          'Mate "$ownerId" conflicts with other assembly mates and cannot be satisfied', Error, meta?.offset));
      }
      for (solverId in solveResult.unsatisfiedMates) {
        if (emittedConflict.exists(solverId)) continue;
        final meta = metaBySolverId.get(solverId);
        final ownerId = meta?.ownerId ?? solverId;
        diagnostics.push(ComponentDiagnostic("assembly.unsatisfiedMate", ownerId,
          'Mate "$ownerId" could not be satisfied within tolerance (${solveResult.status})', Error, meta?.offset));
      }
    }

    return {
      poses: solvedPoses,
      diagnosis: solveResult.diagnosis,
      freeDofs: solveResult.freeDofs,
      movableOccurrences: solveResult.movableBodies,
      inferredJoints: [for (j in solveResult.inferredJoints) j]
    };
  }
}

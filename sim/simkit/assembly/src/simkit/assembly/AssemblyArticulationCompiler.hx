package simkit.assembly;

import cadkit.ir.FeatureGraphLowerer;
import cadkit.ir.FeatureGraphProgram;
import componentkit.Blueprint;
import componentkit.ComponentRegistry;
import kinematicskit.AssemblyMateInference.InferredJointKind;
import kinematicskit.AssemblyMateInference.InferredMateJoint;
import nativekit.sim.MotionType;
import projectkit.authoring.ComponentAssembly.AssemblyMate;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import simkit.assembly.AssemblySimModel.AssemblyBodySpec;
import simkit.assembly.AssemblySimModel.AssemblyCouplingSpec;
import simkit.assembly.AssemblySimModel.AssemblyCouplingTermSpec;
import simkit.assembly.AssemblySimModel.AssemblyJointKind;
import simkit.assembly.AssemblySimModel.AssemblyJointSpec;
import simkit.assembly.AssemblySimModel.AssemblyProxyBox;
import simkit.assembly.AssemblySimModel.AssemblySimOptions;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.expression.Value;
import std.units.Angle;
import std.units.Length;

/**
 * Pure-data compiler transforming an `EvaluatedAssembly` directly into an SI `AssemblySimModel`
 * (rigid body hierarchy, kinematic joints with SI limits & axes, expanded `SubAssembly` trees,
 * proxy boxes, and SPD inertia tensors) with zero MachineKit or CAD dependencies.
 */
class AssemblyArticulationCompiler {
  static inline final MAX_SUBASSEMBLY_DEPTH = 16;
  static inline final MIN_HALF_EXTENT_M = 0.005;
  static inline final MIN_OVERRIDE_HALF_EXTENT_M = 0.001;
  static inline final MIN_INERTIA_KG_M2 = 1e-4;

  public static function compile(assembly:EvaluatedAssembly, ?registry:ComponentRegistry,
      ?options:AssemblySimOptions,
      ?compiledBoundsByOccId:Map<String, AssemblyProxyBox>):Result<AssemblySimModel, String> {
    if (assembly.resolved.length == 0)
      return Err('Assembly "${assembly.name}" has no resolved occurrences to simulate');

    final expandSub = options?.expandSubAssemblies ?? true;
    final rootMotion = options?.rootMotionType ?? MotionType.Static;
    final density = positiveOr(options?.defaultDensityKgM3, 500.0);
    final minMassOpt = options?.minMass;
    final maxMassOpt = options?.maxMass;
    final defaultHalfOpt = options?.defaultHalfExtent;
    final minMass = positiveOr(minMassOpt != null ? minMassOpt.toKg() : options?.minMassKg, 0.25);
    final maxMass = Math.max(minMass, positiveOr(maxMassOpt != null ? maxMassOpt.toKg() : options?.maxMassKg, 500.0));
    final defaultHalf = Math.max(MIN_HALF_EXTENT_M,
      positiveOr(defaultHalfOpt != null ? defaultHalfOpt.toM() : options?.defaultHalfExtentM, 0.04));
    final jointDamping = nonNegOr(options?.defaultJointDamping, 0.05);
    final jointArmature = nonNegOr(options?.defaultJointArmature, 0.01);
    final maxForce = options?.defaultMaxForce ?? 0.0;
    final useHome = options?.useHomeAsInitial ?? false;
    final resolvedPortPoses = options?.resolvedPortPoses;

    final warnings:Array<String> = [];
    if (assembly.unresolved.length > 0) {
      warnings.push('Assembly "${assembly.name}" has ${assembly.unresolved.length} unresolved occurrence(s); simulating resolved occurrences only');
    }

    // Recover exact all-joints-zero rest poses so SimKit/MuJoCo q=0 matches EvaluatedAssembly rest poses.
    final restAssembly = try resolveRestAssembly(assembly, registry);
    final restOccById = Map<String, ResolvedOccurrence>();
    for (occ in restAssembly.resolved) restOccById.set(occ.id, occ);

    final occOrder:Array<String> = [for (occ in restAssembly.resolved) occ.id];

    final inferredMateIds = Map<String, Bool>();
    for (inf in restAssembly.inferredJoints) {
      for (mid in inf.mateIds) inferredMateIds.set(mid, true);
    }

    // Parse mates referencing two distinct resolved occurrences.
    final parsedMates:Array<{
      index:Int,
      mate:AssemblyMate,
      kind:AssemblyJointKind,
      fromOcc:String,
      fromPort:String,
      toOcc:String,
      toPort:String
    }> = [];
    for (i in 0...assembly.mates.length) {
      final m = assembly.mates[i];
      final f = splitPortRef(m.from);
      final t = splitPortRef(m.to);
      if (f == null || t == null) {
        warnings.push('Skipping mate "${mateDisplayName(m, i)}" with invalid port reference');
        continue;
      }
      if (f.occId == t.occId) {
        warnings.push('Skipping self-mate "${mateDisplayName(m, i)}" on #${f.occId}');
        continue;
      }
      if (!restOccById.exists(f.occId) || !restOccById.exists(t.occId)) {
        warnings.push('Skipping mate "${mateDisplayName(m, i)}" referencing unresolved occurrence');
        continue;
      }
      final kind = parseJointKind(m.kind);
      if (kind == null) {
        final ownerId = mateDisplayName(m, i);
        final coveredByInferred = (m.id != null && inferredMateIds.exists(m.id))
          || inferredMateIds.exists(ownerId) || inferredMateIds.exists(m.to);
        if (!coveredByInferred) {
          warnings.push('Skipping mate "$ownerId" with unsupported kind "${m.kind}"');
        }
        continue;
      }
      parsedMates.push({
        index: i,
        mate: m,
        kind: kind,
        fromOcc: f.occId,
        fromPort: f.portName,
        toOcc: t.occId,
        toPort: t.portName
      });
    }

    // Build an acyclic tree forest over top-level occurrences: explicit kinematic mates, then fixed mates,
    // then inferred 1-DOF geometric-mate joints (`planar + coaxial -> revolute`, `2x planar -> prismatic`).
    final parentEdgeByChild = Map<String, {
      index:Int,
      mate:Null<AssemblyMate>,
      inferred:Null<InferredMateJoint>,
      kind:AssemblyJointKind,
      parentId:String,
      parentPort:String,
      childId:String,
      childPort:String
    }>();
    final childrenByParent = Map<String, Array<String>>();

    function wouldCycle(parentId:String, childId:String):Bool {
      var cur:Null<String> = parentId;
      while (cur != null) {
        if (cur == childId) return true;
        cur = parentEdgeByChild.get(cur)?.parentId;
      }
      return false;
    }

    function addTreeEdge(parentId:String, parentPort:String, childId:String, childPort:String,
        kind:AssemblyJointKind, mate:Null<AssemblyMate>, index:Int, ?inferred:InferredMateJoint):Void {
      parentEdgeByChild.set(childId, {
        index: index,
        mate: mate,
        inferred: inferred,
        kind: kind,
        parentId: parentId,
        parentPort: parentPort,
        childId: childId,
        childPort: childPort
      });
      var kids = childrenByParent.get(parentId);
      if (kids == null) {
        kids = [];
        childrenByParent.set(parentId, kids);
      }
      kids.push(childId);
    }

    for (entry in parsedMates) {
      if (entry.kind == Fixed) continue;
      if (parentEdgeByChild.exists(entry.toOcc)) {
        return Err('Kinematic mate "${mateDisplayName(entry.mate, entry.index)}" gives occurrence #${entry.toOcc} a second parent joint');
      }
      if (wouldCycle(entry.fromOcc, entry.toOcc)) {
        return Err('Kinematic mate "${mateDisplayName(entry.mate, entry.index)}" closes a kinematic cycle between #${entry.fromOcc} and #${entry.toOcc}');
      }
      addTreeEdge(entry.fromOcc, entry.fromPort, entry.toOcc, entry.toPort, entry.kind, entry.mate, entry.index);
    }

    for (entry in parsedMates) {
      if (entry.kind != Fixed) continue;
      if (!parentEdgeByChild.exists(entry.toOcc) && !wouldCycle(entry.fromOcc, entry.toOcc)) {
        addTreeEdge(entry.fromOcc, entry.fromPort, entry.toOcc, entry.toPort, Fixed, entry.mate, entry.index);
      } else if (!parentEdgeByChild.exists(entry.fromOcc) && !wouldCycle(entry.toOcc, entry.fromOcc)) {
        addTreeEdge(entry.toOcc, entry.toPort, entry.fromOcc, entry.fromPort, Fixed, entry.mate, entry.index);
      } else {
        warnings.push('Skipping redundant fixed mate "${mateDisplayName(entry.mate, entry.index)}" between #${entry.fromOcc} and #${entry.toOcc} (loop closure)');
      }
    }

    for (inf in restAssembly.inferredJoints) {
      if (!restOccById.exists(inf.parentBody) || !restOccById.exists(inf.childBody)) continue;
      if (parentEdgeByChild.exists(inf.childBody)) continue;
      if (wouldCycle(inf.parentBody, inf.childBody)) continue;
      final inferredKind = inf.kind == InferredJointKind.Revolute
        ? AssemblyJointKind.Revolute
        : AssemblyJointKind.Prismatic;
      addTreeEdge(inf.parentBody, "", inf.childBody, "", inferredKind, null, -1, inf);
    }

    // Topological order (parents before children), preserving declaration order among siblings.
    final topoOrder:Array<String> = [];
    final visited = Map<String, Bool>();
    function visitTree(id:String):Void {
      if (visited.exists(id)) return;
      visited.set(id, true);
      topoOrder.push(id);
      final kids = childrenByParent.get(id);
      if (kids != null) {
        for (kid in kids) visitTree(kid);
      }
    }
    for (id in occOrder) {
      if (!parentEdgeByChild.exists(id)) visitTree(id);
    }
    for (id in occOrder) visitTree(id);

    // Emit body specs, tree joint specs, and expanded SubAssembly hierarchies.
    final bodySpecs:Array<AssemblyBodySpec> = [];
    final bodyPoseById = Map<String, Transform3>();
    final jointSpecs:Array<AssemblyJointSpec> = [];
    final usedBodyIds = Map<String, Bool>();
    final usedJointIds = Map<String, Bool>();

    function allocBodyId(preferred:String):String {
      final base = preferred.trim() != "" ? preferred.trim() : "body";
      if (!usedBodyIds.exists(base)) {
        usedBodyIds.set(base, true);
        return base;
      }
      var n = 2;
      while (usedBodyIds.exists('${base}_$n')) n++;
      final next = '${base}_$n';
      usedBodyIds.set(next, true);
      return next;
    }

    function allocJointId(preferred:String):String {
      final base = preferred.trim() != "" ? preferred.trim() : "joint";
      if (!usedJointIds.exists(base)) {
        usedJointIds.set(base, true);
        return base;
      }
      var n = 2;
      while (usedJointIds.exists('${base}_$n')) n++;
      final next = '${base}_$n';
      usedJointIds.set(next, true);
      return next;
    }

    function appendSubAssemblyChildren(parentId:String, parentWorldBpPose:BlueprintPose, parentWorldT:Transform3,
        children:std.collections.ReadonlyArray<BlueprintChild>, depth:Int,
        ?parentBp:Blueprint):Void {
      if (depth >= MAX_SUBASSEMBLY_DEPTH) {
        warnings.push('Sub-assembly expansion depth limit ($MAX_SUBASSEMBLY_DEPTH) reached under #$parentId');
        return;
      }
      final flexJointByChild = Map<String, BlueprintFacet>();
      if (parentBp != null) {
        for (facet in parentBp.facets) {
          if (facet.kind != "assembly.joint") continue;
          final toOcc = facetTextField(facet, "toOccurrence");
          if (toOcc != null && toOcc != "") flexJointByChild.set(toOcc, facet);
        }
      }
      for (child in children) {
        final childId = allocBodyId('$parentId/${child.id}');
        final childWorldBp = parentWorldBpPose.compose(child.pose);
        final childWorldT = AssemblyPoseMath.blueprintPoseToTransform3(childWorldBp);

        var childBp:Null<Blueprint> = null;
        if (registry != null) {
          if (registry.resolve(child.componentId, child.version) is Ok(desc)) {
            if (desc.build(child.inputs, Map()) is Ok(bp)) {
              childBp = bp;
            }
          }
        }

        final nestedChildren = extractSubAssemblyChildren(childBp);
        final isContainer = nestedChildren != null && nestedChildren.length > 0;
        final proxy:Null<AssemblyProxyBox> = isContainer
          ? null
          : (sanitizeProxyBox(compiledBoundsByOccId?.get(childId))
          ?? deriveProxyBox(childBp, child.inputs, defaultHalf));
        final inertial = deriveInertial(childBp, child.inputs, proxy, MotionType.Dynamic, density, minMass, maxMass);

        bodySpecs.push(AssemblyBodySpec(childId, child.id, child.componentId, parentId, isContainer,
          MotionType.Dynamic, childWorldT, inertial.massKg, inertial.centerOfMassM, inertial.inertiaTensorKgM2,
          proxy));
        bodyPoseById.set(childId, childWorldT);

        final frameA = parentWorldT.inverse().compose(childWorldT);
        final frameB = Transform3.identity();
        final flexFacet = flexJointByChild.get(child.id);
        final flexKind = flexFacet == null ? null : parseJointKind(facetTextField(flexFacet, "kind") ?? "");
        if (flexFacet != null && flexKind != null && flexKind != Fixed) {
          final axRaw = facetFloatField(flexFacet, "axisX") ?? 0.0;
          final ayRaw = facetFloatField(flexFacet, "axisY") ?? 0.0;
          final azRaw = facetFloatField(flexFacet, "axisZ") ?? 1.0;
          final aLen = Math.sqrt(axRaw * axRaw + ayRaw * ayRaw + azRaw * azRaw);
          final ax = aLen > 1e-12 ? axRaw / aLen : 0.0;
          final ay = aLen > 1e-12 ? ayRaw / aLen : 0.0;
          final az = aLen > 1e-12 ? azRaw / aLen : 1.0;
          final axisInParent = frameA.transformVector(ax, ay, az);
          final apLen = Math.sqrt(axisInParent.x * axisInParent.x + axisInParent.y * axisInParent.y
            + axisInParent.z * axisInParent.z);
          final apx = apLen > 1e-12 ? axisInParent.x / apLen : 0.0;
          final apy = apLen > 1e-12 ? axisInParent.y / apLen : 0.0;
          final apz = apLen > 1e-12 ? axisInParent.z / apLen : 1.0;
          final minRaw = facetFloatField(flexFacet, "min");
          final maxRaw = facetFloatField(flexFacet, "max");
          final hasLimits = (flexKind == Revolute || flexKind == Prismatic)
            && minRaw != null && maxRaw != null && maxRaw > minRaw;
          final lowerSi = hasLimits ? authoringValueToSi(flexKind, minRaw ?? 0.0) : 0.0;
          final upperSi = hasLimits ? authoringValueToSi(flexKind, maxRaw ?? 0.0) : 0.0;
          final initSi = authoringValueToSi(flexKind, facetFloatField(flexFacet, "value") ?? 0.0);
          final homeSi = authoringValueToSi(flexKind, facetFloatField(flexFacet, "home") ?? 0.0);
          final rawJId = facetTextField(flexFacet, "id") ?? child.id;
          final rawJLabel = facetTextField(flexFacet, "label") ?? rawJId;
          jointSpecs.push(AssemblyJointSpec(allocJointId('${parentId}_$rawJId'), null, rawJLabel, flexKind,
            parentId, childId, frameA, frameB, [ax, ay, az], [apx, apy, apz], hasLimits, lowerSi, upperSi, initSi,
            homeSi, maxForce, jointDamping, jointArmature));
        } else {
          final axisInParent = frameA.transformVector(0.0, 0.0, 1.0);
          final axisLen = Math.sqrt(axisInParent.x * axisInParent.x + axisInParent.y * axisInParent.y
            + axisInParent.z * axisInParent.z);
          final apx = axisLen > 1e-12 ? axisInParent.x / axisLen : 0.0;
          final apy = axisLen > 1e-12 ? axisInParent.y / axisLen : 0.0;
          final apz = axisLen > 1e-12 ? axisInParent.z / axisLen : 1.0;
          jointSpecs.push(AssemblyJointSpec(allocJointId('sub_$childId'), null, 'SubAssembly $childId', Fixed,
            parentId, childId, frameA, frameB, [0.0, 0.0, 1.0], [apx, apy, apz], false, 0.0, 0.0, 0.0, 0.0, 0.0,
            0.0, 0.0));
        }

        if (nestedChildren != null && nestedChildren.length > 0) {
          appendSubAssemblyChildren(childId, childWorldBp, childWorldT, nestedChildren, depth + 1, childBp);
        }
      }
    }

    for (occId in topoOrder) {
      final occ = restOccById.get(occId);
      if (occ == null) continue;
      final bodyId = allocBodyId(occ.id);
      final incoming = parentEdgeByChild.get(occId);
      final hasParent = incoming != null;
      final motion = hasParent ? MotionType.Dynamic : rootMotion;
      final worldT = AssemblyPoseMath.blueprintPoseToTransform3(occ.pose);
      if (!isFiniteTransform(worldT)) {
        return Err('Occurrence "#$bodyId" in "${assembly.name}" resolved to a non-finite world pose');
      }

      final subChildren = expandSub ? extractSubAssemblyChildren(occ.blueprint) : null;
      final isContainer = subChildren != null && subChildren.length > 0;
      final proxy:Null<AssemblyProxyBox> = isContainer
        ? null
        : (sanitizeProxyBox(compiledBoundsByOccId?.get(bodyId))
        ?? deriveProxyBox(occ.blueprint, occ.resolvedInputs, defaultHalf));
      final inertial = deriveInertial(occ.blueprint, occ.resolvedInputs, proxy, motion, density, minMass, maxMass);

      bodySpecs.push(AssemblyBodySpec(bodyId, occ.label, occ.componentId, incoming?.parentId, isContainer,
        motion, worldT, inertial.massKg, inertial.centerOfMassM, inertial.inertiaTensorKgM2, proxy));
      bodyPoseById.set(bodyId, worldT);

      if (incoming != null) {
        final parentOcc = restOccById.get(incoming.parentId);
        final parentT = bodyPoseById.get(incoming.parentId);
        final inferred = incoming.inferred;
        final explicitMate = incoming.mate;
        if (parentOcc != null && parentT != null && inferred != null) {
          final jointWorldBp = frameAlongAxis(inferred.pivot, inferred.axis);
          final jointWorldT = AssemblyPoseMath.blueprintPoseToTransform3(jointWorldBp);
          if (!isFiniteTransform(jointWorldT)) {
            return Err('Inferred joint "${inferred.id}" resolved to a non-finite joint frame');
          }
          final frameA = parentT.inverse().compose(jointWorldT);
          final frameB = worldT.inverse().compose(jointWorldT);
          final axisParentVec = frameA.transformVector(0.0, 0.0, 1.0);
          final axisParentLen = Math.sqrt(axisParentVec.x * axisParentVec.x + axisParentVec.y * axisParentVec.y
            + axisParentVec.z * axisParentVec.z);
          final apx = (Math.isFinite(axisParentLen) && axisParentLen > 1e-12) ? axisParentVec.x / axisParentLen : 0.0;
          final apy = (Math.isFinite(axisParentLen) && axisParentLen > 1e-12) ? axisParentVec.y / axisParentLen : 0.0;
          final apz = (Math.isFinite(axisParentLen) && axisParentLen > 1e-12) ? axisParentVec.z / axisParentLen : 1.0;

          jointSpecs.push(AssemblyJointSpec(allocJointId(inferred.id), null,
            'Inferred ${inferred.kind} (${inferred.childBody})', incoming.kind, incoming.parentId, bodyId, frameA,
            frameB, [0.0, 0.0, 1.0], [apx, apy, apz], false, 0.0, 0.0, 0.0, 0.0, maxForce, jointDamping,
            jointArmature));
        } else if (parentOcc != null && parentT != null && explicitMate != null) {
          final jointWorldBp = resolveJointFrame(assembly, parentOcc, incoming.parentPort, occ, incoming.childPort,
            resolvedPortPoses);
          final jointWorldT = AssemblyPoseMath.blueprintPoseToTransform3(jointWorldBp);
          if (!isFiniteTransform(jointWorldT)) {
            return Err('Mate "${mateDisplayName(explicitMate, incoming.index)}" resolved to a non-finite joint frame');
          }
          final frameA = parentT.inverse().compose(jointWorldT);
          final frameB = worldT.inverse().compose(jointWorldT);

          final axRaw = explicitMate.axisX;
          final ayRaw = explicitMate.axisY;
          final azRaw = explicitMate.axisZ;
          final aLen = Math.sqrt(axRaw * axRaw + ayRaw * ayRaw + azRaw * azRaw);
          final ax = (Math.isFinite(aLen) && aLen > 1e-12) ? axRaw / aLen : 0.0;
          final ay = (Math.isFinite(aLen) && aLen > 1e-12) ? ayRaw / aLen : 0.0;
          final az = (Math.isFinite(aLen) && aLen > 1e-12) ? azRaw / aLen : 1.0;
          final axisParentVec = frameA.transformVector(ax, ay, az);
          final axisParentLen = Math.sqrt(axisParentVec.x * axisParentVec.x + axisParentVec.y * axisParentVec.y
            + axisParentVec.z * axisParentVec.z);
          final apx = (Math.isFinite(axisParentLen) && axisParentLen > 1e-12) ? axisParentVec.x / axisParentLen : 0.0;
          final apy = (Math.isFinite(axisParentLen) && axisParentLen > 1e-12) ? axisParentVec.y / axisParentLen : 0.0;
          final apz = (Math.isFinite(axisParentLen) && axisParentLen > 1e-12) ? axisParentVec.z / axisParentLen : 1.0;

          final suppliedLimits = (incoming.kind == Revolute || incoming.kind == Prismatic)
            && (explicitMate.min != null || explicitMate.max != null);
          final hasValidLimits = (incoming.kind == Revolute || incoming.kind == Prismatic)
            && explicitMate.min != null && explicitMate.max != null
            && Math.isFinite(explicitMate.min) && Math.isFinite(explicitMate.max)
            && explicitMate.max > explicitMate.min;
          if (suppliedLimits && !hasValidLimits) {
            warnings.push('Mate "${mateDisplayName(explicitMate, incoming.index)}" has invalid limits; treating joint as unlimited');
          }
          final lowerSi = hasValidLimits ? authoringValueToSi(incoming.kind, explicitMate.min ?? 0.0) : 0.0;
          final upperSi = hasValidLimits ? authoringValueToSi(incoming.kind, explicitMate.max ?? 0.0) : 0.0;
          final rawInit = useHome ? explicitMate.home : explicitMate.value;
          var initSi = authoringValueToSi(incoming.kind, Math.isFinite(rawInit) ? rawInit : 0.0);
          var homeSi = authoringValueToSi(incoming.kind, Math.isFinite(explicitMate.home) ? explicitMate.home : 0.0);
          if (hasValidLimits) {
            if (homeSi < lowerSi || homeSi > upperSi) {
              warnings.push('Clamping out-of-range home value on mate "${mateDisplayName(explicitMate, incoming.index)}" into [$lowerSi, $upperSi]');
              homeSi = clamp(homeSi, lowerSi, upperSi);
            }
            if (initSi < lowerSi || initSi > upperSi) {
              warnings.push('Clamping out-of-range initial value on mate "${mateDisplayName(explicitMate, incoming.index)}" into [$lowerSi, $upperSi]');
              initSi = clamp(initSi, lowerSi, upperSi);
            }
          }

          final mateId = explicitMate.id;
          final preferredId = if (mateId != null && mateId.trim() != "") mateId.trim() else if (incoming.kind == Fixed)
            'fixed_${incoming.parentId}_$bodyId' else bodyId;

          jointSpecs.push(AssemblyJointSpec(allocJointId(preferredId), explicitMate.id,
            mateDisplayName(explicitMate, incoming.index), incoming.kind, incoming.parentId, bodyId, frameA, frameB,
            [ax, ay, az], [apx, apy, apz], hasValidLimits, lowerSi, upperSi, initSi, homeSi,
            incoming.kind == Fixed ? 0.0 : maxForce, incoming.kind == Fixed ? 0.0 : jointDamping,
            incoming.kind == Fixed ? 0.0 : jointArmature));
        }
      }

      if (subChildren != null && subChildren.length > 0) {
        appendSubAssemblyChildren(bodyId, occ.pose, worldT, subChildren, 1, occ.blueprint);
      }
    }

    final couplingSpecs = compileCouplings(assembly, jointSpecs, warnings);
    return Ok(AssemblySimModel(assembly.name, bodySpecs, jointSpecs, warnings, couplingSpecs));
  }

  static function compileCouplings(assembly:EvaluatedAssembly, jointSpecs:Array<AssemblyJointSpec>,
      warnings:Array<String>):Array<AssemblyCouplingSpec> {
    if (assembly.couples.length == 0) return [];
    final jointByKey = Map<String, AssemblyJointSpec>();
    for (j in jointSpecs) {
      jointByKey.set(j.id, j);
      if (j.mateId != null && !jointByKey.exists(j.mateId)) jointByKey.set(j.mateId, j);
      if (!jointByKey.exists(j.childBodyId)) jointByKey.set(j.childBodyId, j);
      if (j.label.trim() != "" && !jointByKey.exists(j.label)) jointByKey.set(j.label, j);
    }

    final out:Array<AssemblyCouplingSpec> = [];
    final usedIds = Map<String, Bool>();
    for (i in 0...assembly.couples.length) {
      final c = assembly.couples[i];
      final drivenSpec = jointByKey.get(c.driven);
      if (drivenSpec == null || !drivenSpec.isActuated()) {
        warnings.push('Skipping coupling "${c.label}" for unresolved or non-actuated driven joint "${c.driven}"');
        continue;
      }
      final drivenScale = authoringSiScale(drivenSpec.kind);
      final terms:Array<AssemblyCouplingTermSpec> = [];
      var allValid = true;
      for (t in c.terms) {
        final driverSpec = jointByKey.get(t.joint);
        if (driverSpec == null || !driverSpec.isActuated()) {
          warnings.push('Skipping coupling "${c.label}" for unresolved or non-actuated driver joint "${t.joint}"');
          allValid = false;
          break;
        }
        final driverScale = authoringSiScale(driverSpec.kind);
        final ratioSi = t.ratio * drivenScale / driverScale;
        if (!Math.isFinite(ratioSi) || ratioSi == 0.0) {
          allValid = false;
          break;
        }
        terms.push(AssemblyCouplingTermSpec(driverSpec.id, ratioSi));
      }
      if (!allValid || terms.length == 0) continue;
      final baseId = if (c.id != null && c.id.trim() != "") c.id.trim() else 'couple_${i}_${drivenSpec.id}';
      var cId = baseId;
      var suffix = 2;
      while (usedIds.exists(cId)) {
        cId = '${baseId}_$suffix';
        suffix++;
      }
      usedIds.set(cId, true);
      final offsetSi = c.offset * drivenScale;
      out.push(AssemblyCouplingSpec(cId, c.label, drivenSpec.id, terms, offsetSi));
    }
    return out;
  }

  static function authoringSiScale(kind:AssemblyJointKind):Float {
    return switch kind {
      case Revolute, Continuous: Math.PI / 180.0;
      case Prismatic: 0.001;
      case Fixed: 1.0;
    };
  }

  static function resolveRestAssembly(assembly:EvaluatedAssembly,
      registry:Null<ComponentRegistry>):Result<EvaluatedAssembly, String> {
    if (assembly.couples.length > 0) return Ok(assembly.atRestPoses());
    var hasNonZero = false;
    final zeroOverrides = Map<String, Float>();
    for (m in assembly.mates) {
      if (!m.isKinematic()) continue;
      if (m.value != 0.0) hasNonZero = true;
      final key = mateOverrideKey(m);
      if (key != null && !zeroOverrides.exists(key)) zeroOverrides.set(key, 0.0);
    }
    if (!hasNonZero) return Ok(assembly);
    return assembly.withJointValues(zeroOverrides, registry ?? ComponentRegistry());
  }

  static function mateOverrideKey(mate:AssemblyMate):Null<String> {
    if (mate.id != null && mate.id.trim() != "") return mate.id;
    final to = splitPortRef(mate.to);
    if (to != null) return to.occId;
    if (mate.label.trim() != "") return mate.label;
    return null;
  }

  static function parseJointKind(rawKind:String):Null<AssemblyJointKind> {
    return switch rawKind.trim().toLowerCase() {
      case "fixed": Fixed;
      case "revolute": Revolute;
      case "continuous": Continuous;
      case "prismatic": Prismatic;
      default: null;
    };
  }

  static function mateDisplayName(mate:AssemblyMate, index:Int):String {
    if (mate.id != null && mate.id.trim() != "") return mate.id.trim();
    if (mate.label.trim() != "") return mate.label.trim();
    return 'mate_$index';
  }

  static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final dot = ref.find(".");
    if (dot == null || dot.equals(ref.startIndex())) return null;
    final afterDot = ref.indexAfter(dot);
    if (afterDot.equals(ref.endIndex())) return null;
    final occId = ref.slice(ref.startIndex(), dot).trim();
    final portName = ref.slice(afterDot).trim();
    if (occId == "" || portName == "" || portName.contains(".")) return null;
    return {occId: occId, portName: portName};
  }

  static function frameAlongAxis(pivot:Vec3, rawAxis:Vec3):BlueprintPose {
    final axis = rawAxis.length() > 1e-12 ? rawAxis : Vec3.unitZ();
    return BlueprintPose.fromTransform3(Transform3.fromAxisZ(pivot, axis));
  }

  static function resolveJointFrame(assembly:EvaluatedAssembly, parentOcc:ResolvedOccurrence, fromPortName:String,
      childOcc:ResolvedOccurrence, toPortName:String,
      ?resolvedPortPoses:Map<String, BlueprintPose>):BlueprintPose {
    final parentPose = parentOcc.pose;
    final childPose = childOcc.pose;
    final fromPort = parentOcc.blueprint?.port(fromPortName);
    if (fromPort != null) {
      if (fromPort.anchor is DatumFrame(localFrom))
        return parentPose.compose(localFrom);
    }
    final resolvedFrom = resolvedPortPoses?.get('${parentOcc.id}.$fromPortName')
      ?? assembly.resolvedPortPose(parentOcc.id, fromPortName);
    if (resolvedFrom != null) return parentPose.compose(resolvedFrom);
    final toPort = childOcc.blueprint?.port(toPortName);
    if (toPort != null) {
      if (toPort.anchor is DatumFrame(localTo))
        return childPose.compose(localTo);
    }
    final resolvedTo = resolvedPortPoses?.get('${childOcc.id}.$toPortName')
      ?? assembly.resolvedPortPose(childOcc.id, toPortName);
    if (resolvedTo != null) return childPose.compose(resolvedTo);
    return BlueprintPose(childPose.ox, childPose.oy, childPose.oz, parentPose.xx, parentPose.xy, parentPose.xz,
      parentPose.yx, parentPose.yy, parentPose.yz, parentPose.zx, parentPose.zy, parentPose.zz);
  }

  static function sanitizeProxyBox(box:Null<AssemblyProxyBox>):Null<AssemblyProxyBox> {
    if (box == null) return null;
    if (!Math.isFinite(box.centerX) || !Math.isFinite(box.centerY) || !Math.isFinite(box.centerZ)
      || !Math.isFinite(box.halfX) || !Math.isFinite(box.halfY) || !Math.isFinite(box.halfZ)) {
      return null;
    }
    final hx = Math.max(MIN_OVERRIDE_HALF_EXTENT_M, Math.abs(box.halfX));
    final hy = Math.max(MIN_OVERRIDE_HALF_EXTENT_M, Math.abs(box.halfY));
    final hz = Math.max(MIN_OVERRIDE_HALF_EXTENT_M, Math.abs(box.halfZ));
    return AssemblyProxyBox(box.centerX, box.centerY, box.centerZ, hx, hy, hz);
  }

  static function extractSubAssemblyChildren(bp:Null<Blueprint>):Null<std.collections.ReadonlyArray<BlueprintChild>> {
    if (bp == null) return null;
    if (bp.body is SubAssembly(children)) return children;
    return null;
  }

  static function facetTextField(facet:BlueprintFacet, key:String):Null<String> {
    return switch facet.fields.get(key) {
      case Text(s): s;
      default: null;
    };
  }

  static function facetFloatField(facet:BlueprintFacet, key:String):Null<Float> {
    return switch facet.fields.get(key) {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  static function deriveProxyBox(bp:Null<Blueprint>, inputs:Map<String, Value>,
      defaultHalfM:Float):AssemblyProxyBox {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    var hasBounds = false;

    function expand(x0:Float, y0:Float, z0:Float, x1:Float, y1:Float, z1:Float):Void {
      if (!Math.isFinite(x0) || !Math.isFinite(y0) || !Math.isFinite(z0)
        || !Math.isFinite(x1) || !Math.isFinite(y1) || !Math.isFinite(z1)) {
        return;
      }
      final lx = Math.min(x0, x1);
      final hx = Math.max(x0, x1);
      final ly = Math.min(y0, y1);
      final hy = Math.max(y0, y1);
      final lz = Math.min(z0, z1);
      final hz = Math.max(z0, z1);
      if (!hasBounds) {
        minX = lx;
        maxX = hx;
        minY = ly;
        maxY = hy;
        minZ = lz;
        maxZ = hz;
        hasBounds = true;
      } else {
        if (lx < minX) minX = lx;
        if (hx > maxX) maxX = hx;
        if (ly < minY) minY = ly;
        if (hy > maxY) maxY = hy;
        if (lz < minZ) minZ = lz;
        if (hz > maxZ) maxZ = hz;
      }
    }

    // 1. Unified single-part bounds via Layer-1 cadkit.ir (in millimetres).
    final partSource = bp?.partSource();
    if (partSource != null) {
      if (FeatureGraphLowerer.lowerPartProgram(partSource) is Ok(program)) {
        if (program != null) {
          final b = FeatureGraphProgram.estimateBounds(program);
          if (b != null) expand(b.minX, b.minY, b.minZ, b.maxX, b.maxY, b.maxZ);
        }
      }
      final hxon = !hasBounds ? bp?.hxonSource() : null;
      if (hxon != null) {
        final params = hxon.params;
        final sx = readDimensionHintMm(params, inputs, [
          "width",
          "widthMm",
          "length",
          "plate_width",
          "panel_width",
          "tote_length",
          "tray_width",
          "bed_width",
          "base_size",
          "finger_width",
          "x"
        ]);
        final sy = readDimensionHintMm(params, inputs, [
          "depth",
          "depthMm",
          "plate_depth",
          "panel_thickness",
          "tote_width",
          "tray_depth",
          "bed_depth",
          "base_size",
          "reach_length",
          "y"
        ]);
        final sz = readDimensionHintMm(params, inputs, [
          "height",
          "heightMm",
          "plate_thickness",
          "panel_height",
          "tote_height",
          "tray_height",
          "bed_height",
          "pedestal_height",
          "bowl_height",
          "barrel_length",
          "thickness",
          "step_height",
          "z"
        ]);
        if (sx != null && sy != null && sz != null) {
          expand(-sx * 0.5, -sy * 0.5, 0.0, sx * 0.5, sy * 0.5, sz);
        }
      }
    }

    // 2. Fallback: datum port bounding box + origin.
    if (!hasBounds && bp != null && bp.ports.length > 0) {
      expand(0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
      for (port in bp.ports) {
        if (port.anchor is DatumFrame(p)) {
          expand(p.ox, p.oy, p.oz, p.ox, p.oy, p.oz);
        }
      }
    }

    if (!hasBounds) {
      return AssemblyProxyBox(0.0, 0.0, 0.0, defaultHalfM, defaultHalfM, defaultHalfM);
    }

    final cxM = Length.mm((minX + maxX) * 0.5).toM();
    final cyM = Length.mm((minY + maxY) * 0.5).toM();
    final czM = Length.mm((minZ + maxZ) * 0.5).toM();
    final hxM = Math.max(MIN_HALF_EXTENT_M, Length.mm((maxX - minX) * 0.5).toM());
    final hyM = Math.max(MIN_HALF_EXTENT_M, Length.mm((maxY - minY) * 0.5).toM());
    final hzM = Math.max(MIN_HALF_EXTENT_M, Length.mm((maxZ - minZ) * 0.5).toM());
    return AssemblyProxyBox(cxM, cyM, czM, hxM, hyM, hzM);
  }

  static function deriveInertial(bp:Null<Blueprint>, inputs:Map<String, Value>, proxy:Null<AssemblyProxyBox>,
      motion:MotionType, densityKgM3:Float, minMassKg:Float, maxMassKg:Float):{
        massKg:Float,
        centerOfMassM:Array<Float>,
        inertiaTensorKgM2:Array<Float>
      } {
    if (motion == MotionType.Static) {
      return {
        massKg: 0.0,
        centerOfMassM: [0.0, 0.0, 0.0],
        inertiaTensorKgM2: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
      };
    }

    var mass:Null<Float> = null;
    if (bp != null) {
      for (facet in bp.facets) {
        for (key in ["mass", "massKg"]) {
          final v = readFinitePositive(facet.fields.get(key));
          if (v != null) {
            mass = v;
            break;
          }
        }
        if (mass != null) break;
      }
    }
    if (mass == null) {
      for (key in ["mass", "massKg"]) {
        final v = readFinitePositive(inputs.get(key));
        if (v != null) {
          mass = v;
          break;
        }
      }
    }

    final hx = proxy != null ? proxy.halfX : 0.02;
    final hy = proxy != null ? proxy.halfY : 0.02;
    final hz = proxy != null ? proxy.halfZ : 0.02;
    if (mass == null) {
      final volumeM3 = (2.0 * hx) * (2.0 * hy) * (2.0 * hz);
      mass = clamp(volumeM3 * densityKgM3, minMassKg, maxMassKg);
    }
    final finalMass = Math.max(1e-3, mass);

    final sx = 2.0 * hx;
    final sy = 2.0 * hy;
    final sz = 2.0 * hz;
    final ixx = Math.max(MIN_INERTIA_KG_M2, (finalMass / 12.0) * (sy * sy + sz * sz));
    final iyy = Math.max(MIN_INERTIA_KG_M2, (finalMass / 12.0) * (sx * sx + sz * sz));
    final izz = Math.max(MIN_INERTIA_KG_M2, (finalMass / 12.0) * (sx * sx + sy * sy));
    final com = proxy != null ? [proxy.centerX, proxy.centerY, proxy.centerZ] : [0.0, 0.0, 0.0];
    return {
      massKg: finalMass,
      centerOfMassM: com,
      inertiaTensorKgM2: [ixx, 0.0, 0.0, 0.0, iyy, 0.0, 0.0, 0.0, izz]
    };
  }

  static function readDimensionHintMm(primary:Map<String, Value>, secondary:Map<String, Value>,
      keys:Array<String>):Null<Float> {
    for (k in keys) {
      final v = readFinitePositive(primary.get(k)) ?? readFinitePositive(secondary.get(k));
      if (v != null) return v;
    }
    return null;
  }

  static function readFinitePositive(val:Null<Value>):Null<Float> {
    if (val == null) return null;
    if (val is Number(n, _)) return (Math.isFinite(n) && n > 0.0) ? n : null;
    return null;
  }

  static function authoringValueToSi(kind:AssemblyJointKind, value:Float):Float {
    return switch kind {
      case Revolute, Continuous: Angle.deg(value).toRad();
      case Prismatic: Length.mm(value).toM();
      case Fixed: 0.0;
    };
  }

  static function positiveOr(v:Null<Float>, fallback:Float):Float {
    return (v != null && Math.isFinite(v) && v > 0.0) ? v : fallback;
  }

  static function nonNegOr(v:Null<Float>, fallback:Float):Float {
    return (v != null && Math.isFinite(v) && v >= 0.0) ? v : fallback;
  }

  static function isFiniteTransform(t:Transform3):Bool {
    if (!Math.isFinite(t.x) || !Math.isFinite(t.y) || !Math.isFinite(t.z)
      || !Math.isFinite(t.qx) || !Math.isFinite(t.qy) || !Math.isFinite(t.qz) || !Math.isFinite(t.qw)) {
      return false;
    }
    final norm = Math.sqrt(t.qx * t.qx + t.qy * t.qy + t.qz * t.qz + t.qw * t.qw);
    return Math.isFinite(norm) && Math.abs(norm - 1.0) <= 1e-2;
  }

  static function clamp(v:Float, lo:Float, hi:Float):Float {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
  }
}

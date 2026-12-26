package simkit.assembly;

import componentkit.Blueprint;
import componentkit.ComponentRegistry;
import nativekit.sim.MotionType;
import projectkit.authoring.ComponentAssembly.AssemblyMate;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import simkit.assembly.AssemblySimModel.AssemblyBodySpec;
import simkit.assembly.AssemblySimModel.AssemblyJointKind;
import simkit.assembly.AssemblySimModel.AssemblyJointSpec;
import simkit.assembly.AssemblySimModel.AssemblyProxyBox;
import simkit.assembly.AssemblySimModel.AssemblySimOptions;
import spatialkit.Transform3;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.schema.HxonPath;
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
    final restOccById = new Map<String, ResolvedOccurrence>();
    for (occ in restAssembly.resolved) restOccById.set(occ.id, occ);

    final occOrder:Array<String> = [for (occ in restAssembly.resolved) occ.id];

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
        warnings.push('Skipping mate "${mateDisplayName(m, i)}" with unsupported kind "${m.kind}"');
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

    // Build an acyclic tree forest over top-level occurrences: kinematic mates first, then fixed mates.
    final parentEdgeByChild = new Map<String, {
      index:Int,
      mate:AssemblyMate,
      kind:AssemblyJointKind,
      parentId:String,
      parentPort:String,
      childId:String,
      childPort:String
    }>();
    final childrenByParent = new Map<String, Array<String>>();

    function wouldCycle(parentId:String, childId:String):Bool {
      var cur:Null<String> = parentId;
      while (cur != null) {
        if (cur == childId) return true;
        cur = parentEdgeByChild.get(cur)?.parentId;
      }
      return false;
    }

    function addTreeEdge(parentId:String, parentPort:String, childId:String, childPort:String,
        kind:AssemblyJointKind, mate:AssemblyMate, index:Int):Void {
      parentEdgeByChild.set(childId, {
        index: index,
        mate: mate,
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

    // Topological order (parents before children), preserving declaration order among siblings.
    final topoOrder:Array<String> = [];
    final visited = new Map<String, Bool>();
    function visitTree(id:String):Void {
      if (visited.exists(id)) return;
      visited.set(id, true);
      topoOrder.push(id);
      final kids = childrenByParent.get(id);
      if (kids != null) for (kid in kids) visitTree(kid);
    }
    for (id in occOrder) if (!parentEdgeByChild.exists(id)) visitTree(id);
    for (id in occOrder) visitTree(id);

    // Emit body specs, tree joint specs, and expanded SubAssembly hierarchies.
    final bodySpecs:Array<AssemblyBodySpec> = [];
    final bodyPoseById = new Map<String, Transform3>();
    final jointSpecs:Array<AssemblyJointSpec> = [];
    final usedBodyIds = new Map<String, Bool>();
    final usedJointIds = new Map<String, Bool>();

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
        children:std.collections.ReadonlyArray<BlueprintChild>, depth:Int):Void {
      if (depth >= MAX_SUBASSEMBLY_DEPTH) {
        warnings.push('Sub-assembly expansion depth limit ($MAX_SUBASSEMBLY_DEPTH) reached under #$parentId');
        return;
      }
      for (child in children) {
        final childId = allocBodyId('$parentId/${child.id}');
        final childWorldBp = parentWorldBpPose.compose(child.pose);
        final childWorldT = AssemblyPoseMath.blueprintPoseToTransform3(childWorldBp);

        var childBp:Null<Blueprint> = null;
        if (registry != null) {
          if (registry.resolve(child.componentId, child.version) is Ok(desc)) {
            if (desc.build(child.inputs, new Map()) is Ok(bp)) {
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

        bodySpecs.push(new AssemblyBodySpec(childId, child.id, child.componentId, parentId, isContainer,
          MotionType.Dynamic, childWorldT, inertial.massKg, inertial.centerOfMassM, inertial.inertiaTensorKgM2,
          proxy));
        bodyPoseById.set(childId, childWorldT);

        // Fixed weld at child origin: frameA = parentWorld^-1 * childWorld, frameB = identity.
        final frameA = parentWorldT.inverse().compose(childWorldT);
        final frameB = Transform3.identity();
        final axisInParent = frameA.transformVector(0.0, 0.0, 1.0);
        final axisLen = Math.sqrt(axisInParent.x * axisInParent.x + axisInParent.y * axisInParent.y
          + axisInParent.z * axisInParent.z);
        final apx = axisLen > 1e-12 ? axisInParent.x / axisLen : 0.0;
        final apy = axisLen > 1e-12 ? axisInParent.y / axisLen : 0.0;
        final apz = axisLen > 1e-12 ? axisInParent.z / axisLen : 1.0;
        jointSpecs.push(new AssemblyJointSpec(allocJointId('sub_$childId'), null, 'SubAssembly $childId', Fixed,
          parentId, childId, frameA, frameB, [0.0, 0.0, 1.0], [apx, apy, apz], false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
          0.0));

        if (nestedChildren != null && nestedChildren.length > 0) {
          appendSubAssemblyChildren(childId, childWorldBp, childWorldT, nestedChildren, depth + 1);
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

      bodySpecs.push(new AssemblyBodySpec(bodyId, occ.label, occ.componentId, incoming?.parentId, isContainer,
        motion, worldT, inertial.massKg, inertial.centerOfMassM, inertial.inertiaTensorKgM2, proxy));
      bodyPoseById.set(bodyId, worldT);

      if (incoming != null) {
        final parentOcc = restOccById.get(incoming.parentId);
        final parentT = bodyPoseById.get(incoming.parentId);
        if (parentOcc != null && parentT != null) {
          final jointWorldBp = resolveJointFrame(parentOcc, incoming.parentPort, parentOcc.pose, occ,
            incoming.childPort, occ.pose, resolvedPortPoses);
          final jointWorldT = AssemblyPoseMath.blueprintPoseToTransform3(jointWorldBp);
          if (!isFiniteTransform(jointWorldT)) {
            return Err('Mate "${mateDisplayName(incoming.mate, incoming.index)}" resolved to a non-finite joint frame');
          }
          final frameA = parentT.inverse().compose(jointWorldT);
          final frameB = worldT.inverse().compose(jointWorldT);

          final axRaw = incoming.mate.axisX;
          final ayRaw = incoming.mate.axisY;
          final azRaw = incoming.mate.axisZ;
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
            && (incoming.mate.min != null || incoming.mate.max != null);
          final hasValidLimits = (incoming.kind == Revolute || incoming.kind == Prismatic)
            && incoming.mate.min != null && incoming.mate.max != null
            && Math.isFinite(incoming.mate.min) && Math.isFinite(incoming.mate.max)
            && incoming.mate.max > incoming.mate.min;
          if (suppliedLimits && !hasValidLimits) {
            warnings.push('Mate "${mateDisplayName(incoming.mate, incoming.index)}" has invalid limits; treating joint as unlimited');
          }
          final lowerSi = hasValidLimits ? authoringValueToSi(incoming.kind, incoming.mate.min ?? 0.0) : 0.0;
          final upperSi = hasValidLimits ? authoringValueToSi(incoming.kind, incoming.mate.max ?? 0.0) : 0.0;
          final rawInit = useHome ? incoming.mate.home : incoming.mate.value;
          var initSi = authoringValueToSi(incoming.kind, Math.isFinite(rawInit) ? rawInit : 0.0);
          var homeSi = authoringValueToSi(incoming.kind, Math.isFinite(incoming.mate.home) ? incoming.mate.home : 0.0);
          if (hasValidLimits) {
            if (homeSi < lowerSi || homeSi > upperSi) {
              warnings.push('Clamping out-of-range home value on mate "${mateDisplayName(incoming.mate, incoming.index)}" into [$lowerSi, $upperSi]');
              homeSi = clamp(homeSi, lowerSi, upperSi);
            }
            if (initSi < lowerSi || initSi > upperSi) {
              warnings.push('Clamping out-of-range initial value on mate "${mateDisplayName(incoming.mate, incoming.index)}" into [$lowerSi, $upperSi]');
              initSi = clamp(initSi, lowerSi, upperSi);
            }
          }

          final mateId = incoming.mate.id;
          final preferredId = mateId != null && mateId.trim() != ""
            ? mateId.trim()
            : (incoming.kind == Fixed ? 'fixed_${incoming.parentId}_$bodyId' : bodyId);

          jointSpecs.push(new AssemblyJointSpec(allocJointId(preferredId), incoming.mate.id,
            mateDisplayName(incoming.mate, incoming.index), incoming.kind, incoming.parentId, bodyId, frameA, frameB,
            [ax, ay, az], [apx, apy, apz], hasValidLimits, lowerSi, upperSi, initSi, homeSi,
            incoming.kind == Fixed ? 0.0 : maxForce, incoming.kind == Fixed ? 0.0 : jointDamping,
            incoming.kind == Fixed ? 0.0 : jointArmature));
        }
      }

      if (subChildren != null && subChildren.length > 0) {
        appendSubAssemblyChildren(bodyId, occ.pose, worldT, subChildren, 1);
      }
    }

    return Ok(new AssemblySimModel(assembly.name, bodySpecs, jointSpecs, warnings));
  }

  static function resolveRestAssembly(assembly:EvaluatedAssembly,
      registry:Null<ComponentRegistry>):Result<EvaluatedAssembly, String> {
    var hasNonZero = false;
    final zeroOverrides = new Map<String, Float>();
    for (m in assembly.mates) {
      if (!m.isKinematic()) continue;
      if (m.value != 0.0) hasNonZero = true;
      final key = mateOverrideKey(m);
      if (key != null && !zeroOverrides.exists(key)) zeroOverrides.set(key, 0.0);
    }
    if (!hasNonZero) return Ok(assembly);
    return assembly.withJointValues(zeroOverrides, registry ?? new ComponentRegistry());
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

  static function resolveJointFrame(parentOcc:ResolvedOccurrence, fromPortName:String, parentPose:BlueprintPose,
      childOcc:ResolvedOccurrence, toPortName:String, childPose:BlueprintPose,
      ?resolvedPortPoses:Map<String, BlueprintPose>):BlueprintPose {
    final fromPort = parentOcc.blueprint?.port(fromPortName);
    if (fromPort != null) {
      if (fromPort.anchor is DatumFrame(localFrom))
        return parentPose.compose(localFrom);
    }
    final resolvedFrom = resolvedPortPoses?.get('${parentOcc.id}.$fromPortName');
    if (resolvedFrom != null) return parentPose.compose(resolvedFrom);
    final toPort = childOcc.blueprint?.port(toPortName);
    if (toPort != null) {
      if (toPort.anchor is DatumFrame(localTo))
        return childPose.compose(localTo);
    }
    final resolvedTo = resolvedPortPoses?.get('${childOcc.id}.$toPortName');
    if (resolvedTo != null) return childPose.compose(resolvedTo);
    return new BlueprintPose(childPose.ox, childPose.oy, childPose.oz, parentPose.xx, parentPose.xy, parentPose.xz,
      parentPose.yx, parentPose.yy, parentPose.yz, parentPose.zx, parentPose.zy, parentPose.zz);
  }

  static function sanitizeProxyBox(box:Null<AssemblyProxyBox>):Null<AssemblyProxyBox> {
    if (box == null) return null;
    if (!Math.isFinite(box.centerX) || !Math.isFinite(box.centerY) || !Math.isFinite(box.centerZ)
      || !Math.isFinite(box.halfX) || !Math.isFinite(box.halfY) || !Math.isFinite(box.halfZ)) return null;
    final hx = Math.max(MIN_OVERRIDE_HALF_EXTENT_M, Math.abs(box.halfX));
    final hy = Math.max(MIN_OVERRIDE_HALF_EXTENT_M, Math.abs(box.halfY));
    final hz = Math.max(MIN_OVERRIDE_HALF_EXTENT_M, Math.abs(box.halfZ));
    return new AssemblyProxyBox(box.centerX, box.centerY, box.centerZ, hx, hy, hz);
  }

  static function extractSubAssemblyChildren(bp:Null<Blueprint>):Null<std.collections.ReadonlyArray<BlueprintChild>> {
    if (bp == null) return null;
    if (bp.body is SubAssembly(children)) return children;
    return null;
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
        || !Math.isFinite(x1) || !Math.isFinite(y1) || !Math.isFinite(z1)) return;
      final lx = Math.min(x0, x1), hx = Math.max(x0, x1);
      final ly = Math.min(y0, y1), hy = Math.max(y0, y1);
      final lz = Math.min(z0, z1), hz = Math.max(z0, z1);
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

    // 1. FeatureGraph primitives (in millimetres).
    if (bp != null) {
      switch bp.body {
        case FeatureGraph(features):
          for (feat in features) {
            switch feat.kind.trim().toLowerCase() {
              case "box":
                final sx = readPositiveMm(feat.fields, ["x", "width", "length"]);
                final sy = readPositiveMm(feat.fields, ["y", "depth", "width"]);
                final sz = readPositiveMm(feat.fields, ["z", "height", "thickness"]);
                if (sx != null && sy != null && sz != null) {
                  final ox = readMm(feat.fields, "ox") ?? 0.0;
                  final oy = readMm(feat.fields, "oy") ?? 0.0;
                  final oz = readMm(feat.fields, "oz") ?? readMm(feat.fields, "zMin") ?? 0.0;
                  expand(ox - sx * 0.5, oy - sy * 0.5, oz, ox + sx * 0.5, oy + sy * 0.5, oz + sz);
                }
              case "cylinder":
                final diam = readPositiveMm(feat.fields, ["diameter"]);
                final rad = readPositiveMm(feat.fields, ["radius"]) ?? (diam != null ? diam * 0.5 : null);
                if (rad != null) {
                  final ox = readMm(feat.fields, "ox") ?? 0.0;
                  final oy = readMm(feat.fields, "oy") ?? 0.0;
                  final oz = readMm(feat.fields, "oz") ?? 0.0;
                  final from = readMm(feat.fields, "from") ?? readMm(feat.fields, "zMin") ?? 0.0;
                  final toOpt = readMm(feat.fields, "to");
                  final lenOpt = readPositiveMm(feat.fields, ["length", "height"]);
                  final endStation = toOpt ?? (lenOpt != null ? from + lenOpt : null);
                  if (endStation != null && Math.abs(endStation - from) > 1e-6) {
                    final axis = readVector3(feat.fields.get("axis")) ?? [0.0, 0.0, 1.0];
                    final ax = axis[0], ay = axis[1], az = axis[2];
                    final p0x = ox + ax * from, p0y = oy + ay * from, p0z = oz + az * from;
                    final p1x = ox + ax * endStation, p1y = oy + ay * endStation, p1z = oz + az * endStation;
                    final rx = rad * Math.sqrt(Math.max(0.0, 1.0 - ax * ax));
                    final ry = rad * Math.sqrt(Math.max(0.0, 1.0 - ay * ay));
                    final rz = rad * Math.sqrt(Math.max(0.0, 1.0 - az * az));
                    expand(Math.min(p0x, p1x) - rx, Math.min(p0y, p1y) - ry, Math.min(p0z, p1z) - rz,
                      Math.max(p0x, p1x) + rx, Math.max(p0y, p1y) + ry, Math.max(p0z, p1z) + rz);
                  }
                }
              case "sphere":
                final diam = readPositiveMm(feat.fields, ["diameter"]);
                final rad = readPositiveMm(feat.fields, ["radius"]) ?? (diam != null ? diam * 0.5 : null);
                if (rad != null) {
                  final ox = readMm(feat.fields, "ox") ?? 0.0;
                  final oy = readMm(feat.fields, "oy") ?? 0.0;
                  final oz = readMm(feat.fields, "oz") ?? 0.0;
                  expand(ox - rad, oy - rad, oz - rad, ox + rad, oy + rad, oz + rad);
                }
              default:
            }
          }
        case HxonPart(_, source, params):
          expandHxonPartBounds(source, params, inputs, expand);
          if (!hasBounds) {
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
        case PinnedAsset(_, _, _), SubAssembly(_):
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
      return new AssemblyProxyBox(0.0, 0.0, 0.0, defaultHalfM, defaultHalfM, defaultHalfM);
    }

    final cxM = Length.mm((minX + maxX) * 0.5).toM();
    final cyM = Length.mm((minY + maxY) * 0.5).toM();
    final czM = Length.mm((minZ + maxZ) * 0.5).toM();
    final hxM = Math.max(MIN_HALF_EXTENT_M, Length.mm((maxX - minX) * 0.5).toM());
    final hyM = Math.max(MIN_HALF_EXTENT_M, Length.mm((maxY - minY) * 0.5).toM());
    final hzM = Math.max(MIN_HALF_EXTENT_M, Length.mm((maxZ - minZ) * 0.5).toM());
    return new AssemblyProxyBox(cxM, cyM, czM, hxM, hyM, hzM);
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

  static function readPositiveMm(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (k in keys) {
      final v = readFinitePositive(fields.get(k));
      if (v != null) return v;
    }
    return null;
  }

  static function readMm(fields:Map<String, Value>, key:String):Null<Float> {
    final val = fields.get(key);
    if (val == null) return null;
    if (val is Number(n, _)) return Math.isFinite(n) ? n : null;
    return null;
  }

  static function readFinitePositive(val:Null<Value>):Null<Float> {
    if (val == null) return null;
    if (val is Number(n, _)) return (Math.isFinite(n) && n > 0.0) ? n : null;
    return null;
  }

  static function readVector3(val:Null<Value>):Null<Array<Float>> {
    if (val == null) return null;
    if (val is List(items)) {
      if (items.length != 3) return null;
      final out:Array<Float> = [];
      for (item in items) {
        if (item is Number(n, _)) {
          if (!Math.isFinite(n)) return null;
          out.push(n);
        } else {
          return null;
        }
      }
      final len = Math.sqrt(out[0] * out[0] + out[1] * out[1] + out[2] * out[2]);
      if (len <= 1e-12) return null;
      return [out[0] / len, out[1] / len, out[2] / len];
    }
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

  static function expandHxonPartBounds(source:String, _params:Map<String, Value>, _inputs:Map<String, Value>,
      expand:(Float, Float, Float, Float, Float, Float) -> Void):Void {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(_): return;
    };
    if (doc.roots.length != 1 || doc.roots[0].kind != "part") return;
    final root = doc.roots[0];

    final bindings = new Map<String, Expression>();
    final aliases = new Map<String, String>();
    final sketchesById = new Map<String, String>();
    final cutTargets = new Map<String, Bool>();
    final prefixOf = new Map<Block, String>();
    final counts = new Map<String, Int>();

    for (child in root.children) {
      final base = HxonPath.blockPath(child);
      counts.set(base, (counts.get(base) ?? 0) + 1);
    }
    final seen = new Map<String, Int>();
    for (child in root.children) {
      final base = HxonPath.blockPath(child);
      final total = counts.get(base) ?? 1;
      final prefix = if (total == 1) {
        base;
      } else {
        final idx = (seen.get(base) ?? 0) + 1;
        seen.set(base, idx);
        '$base~$idx';
      };
      prefixOf.set(child, prefix);
      if (child.id != null) aliases.set(child.id, prefix);
      for (field in child.fields) {
        bindings.set('$prefix.${field.name}', field.expression);
      }
      if (child.kind == "sketch" && child.id != null) {
        sketchesById.set(child.id, prefix);
      }
    }

    final eval = new Evaluator(Units.metricMm(), bindings, aliases);

    // Skip secondary solids subtracted by `boolean { operation = "cut" second = #id }`.
    for (child in root.children) {
      if (child.kind != "boolean") continue;
      final prefix = prefixOf.get(child) ?? "";
      final op = resolveEvalText(eval, '$prefix.operation', "");
      if (op != "cut") continue;
      final secondField = child.field("second");
      if (secondField != null) {
        final refId = extractBlockRefId(secondField.expression);
        if (refId != null) cutTargets.set(refId, true);
      }
    }

    for (child in root.children) {
      if (child.id != null && cutTargets.exists(child.id)) continue;
      final prefix = prefixOf.get(child) ?? "";
      switch child.kind {
        case "block":
          final sx = resolveEvalNum(eval, '$prefix.x', 0.0);
          final sy = resolveEvalNum(eval, '$prefix.y', 0.0);
          final sz = resolveEvalNum(eval, '$prefix.z', 0.0);
          if (sx > 0.0 && sy > 0.0 && sz > 0.0) {
            final ox = resolveEvalNum(eval, '$prefix.x0', resolveEvalNum(eval, '$prefix.ox', 0.0));
            final oy = resolveEvalNum(eval, '$prefix.y0', resolveEvalNum(eval, '$prefix.oy', 0.0));
            final oz = resolveEvalNum(eval, '$prefix.z0', resolveEvalNum(eval, '$prefix.oz', 0.0));
            final align = resolveEvalAlign(eval, '$prefix.align');
            final xRange = alignedRange(ox, sx, align[0]);
            final yRange = alignedRange(oy, sy, align[1]);
            final zRange = alignedRange(oz, sz, align[2]);
            expand(xRange.lo, yRange.lo, zRange.lo, xRange.hi, yRange.hi, zRange.hi);
          }

        case "cylinder":
          final rad = eval.hasBinding('$prefix.radius')
            ? resolveEvalNum(eval, '$prefix.radius', 0.0)
            : resolveEvalNum(eval, '$prefix.diameter', 0.0) * 0.5;
          final fromVal = resolveEvalNum(eval, '$prefix.from', 0.0);
          final toVal = eval.hasBinding('$prefix.to')
            ? resolveEvalNum(eval, '$prefix.to', 0.0)
            : fromVal + resolveEvalNum(eval, '$prefix.length', 0.0);
          if (rad > 0.0 && Math.abs(toVal - fromVal) > 1e-6) {
            final ox = resolveEvalNum(eval, '$prefix.origin_x',
              resolveEvalNum(eval, '$prefix.ox', resolveEvalNum(eval, '$prefix.x', 0.0)));
            final oy = resolveEvalNum(eval, '$prefix.origin_y',
              resolveEvalNum(eval, '$prefix.oy', resolveEvalNum(eval, '$prefix.y', 0.0)));
            final oz = resolveEvalNum(eval, '$prefix.origin_z',
              resolveEvalNum(eval, '$prefix.oz', resolveEvalNum(eval, '$prefix.z', 0.0)));
            final axis = resolveEvalVec3(eval, '$prefix.axis', 0.0, 0.0, 1.0);
            final p0x = ox + axis[0] * fromVal, p0y = oy + axis[1] * fromVal, p0z = oz + axis[2] * fromVal;
            final p1x = ox + axis[0] * toVal, p1y = oy + axis[1] * toVal, p1z = oz + axis[2] * toVal;
            final rx = rad * Math.sqrt(Math.max(0.0, 1.0 - axis[0] * axis[0]));
            final ry = rad * Math.sqrt(Math.max(0.0, 1.0 - axis[1] * axis[1]));
            final rz = rad * Math.sqrt(Math.max(0.0, 1.0 - axis[2] * axis[2]));
            expand(Math.min(p0x, p1x) - rx, Math.min(p0y, p1y) - ry, Math.min(p0z, p1z) - rz,
              Math.max(p0x, p1x) + rx, Math.max(p0y, p1y) + ry, Math.max(p0z, p1z) + rz);
          }

        case "extrude":
          final sourceField = child.field("source");
          final sketchId = sourceField != null ? extractBlockRefId(sourceField.expression) : null;
          final sketchPrefix = sketchId != null ? sketchesById.get(sketchId) : null;
          if (sketchPrefix != null) {
            final amount = resolveEvalNum(eval, '$prefix.amount', 0.0);
            if (Math.abs(amount) > 1e-6) {
              final w = resolveEvalNum(eval, '$sketchPrefix.width', 0.0);
              final h = resolveEvalNum(eval, '$sketchPrefix.height', 0.0);
              final sx = resolveEvalNum(eval, '$sketchPrefix.x', 0.0);
              final sy = resolveEvalNum(eval, '$sketchPrefix.y', 0.0);
              final sz = resolveEvalNum(eval, '$sketchPrefix.z', 0.0);
              final plane = resolveEvalText(eval, '$sketchPrefix.plane', "XY").toUpperCase();
              final dir = resolveEvalVec3(eval, '$prefix.direction', 0.0, 0.0, 1.0);
              if (w > 0.0 && h > 0.0) {
                final absAmt = Math.abs(amount);
                final halfStep = amount * 0.5;
                final cx = sx + dir[0] * halfStep;
                final cy = sy + dir[1] * halfStep;
                final cz = sz + dir[2] * halfStep;
                if (plane == "XZ") {
                  expand(cx - w * 0.5, cy - absAmt * 0.5, cz - h * 0.5, cx + w * 0.5, cy + absAmt * 0.5,
                    cz + h * 0.5);
                } else if (plane == "YZ") {
                  expand(cx - absAmt * 0.5, cy - w * 0.5, cz - h * 0.5, cx + absAmt * 0.5, cy + w * 0.5,
                    cz + h * 0.5);
                } else {
                  expand(cx - w * 0.5, cy - h * 0.5, cz - absAmt * 0.5, cx + w * 0.5, cy + h * 0.5,
                    cz + absAmt * 0.5);
                }
              }
            }
          }

        default:
      }
    }
  }

  static function alignedRange(origin:Float, size:Float, mode:String):{lo:Float, hi:Float} {
    return switch mode {
      case "min": {lo: origin, hi: origin + size};
      case "max": {lo: origin - size, hi: origin};
      default: {lo: origin - size * 0.5, hi: origin + size * 0.5};
    };
  }

  static function resolveEvalAlign(eval:Evaluator, key:String):Array<String> {
    if (!eval.hasBinding(key)) return ["centre", "centre", "min"];
    final resolved = eval.resolve(key);
    if (resolved is Ok(val)) {
      if (val is List(items)) {
        if (items.length == 3) {
          final out = ["centre", "centre", "min"];
          for (i in 0...3) {
            if (items[i] is Text(s)) out[i] = s.trim().toLowerCase();
          }
          return out;
        }
      }
    }
    return ["centre", "centre", "min"];
  }

  static function resolveEvalNum(eval:Evaluator, key:String, fallback:Float):Float {
    if (!eval.hasBinding(key)) return fallback;
    final resolved = eval.resolve(key);
    if (resolved is Ok(val)) {
      if (val is Number(n, _)) return Math.isFinite(n) ? n : fallback;
    }
    return fallback;
  }

  static function resolveEvalText(eval:Evaluator, key:String, fallback:String):String {
    if (!eval.hasBinding(key)) return fallback;
    final resolved = eval.resolve(key);
    if (resolved is Ok(val)) {
      if (val is Text(s)) return s;
    }
    return fallback;
  }

  static function resolveEvalVec3(eval:Evaluator, key:String, dx:Float, dy:Float, dz:Float):Array<Float> {
    if (!eval.hasBinding(key)) return [dx, dy, dz];
    final resolved = eval.resolve(key);
    if (resolved is Ok(val)) {
      if (val is List(items)) {
        if (items.length == 3) {
          final out:Array<Float> = [];
          for (item in items) {
            if (item is Number(n, _)) {
              if (!Math.isFinite(n)) return [dx, dy, dz];
              out.push(n);
            } else {
              return [dx, dy, dz];
            }
          }
          final len = Math.sqrt(out[0] * out[0] + out[1] * out[1] + out[2] * out[2]);
          if (len > 1e-12) return [out[0] / len, out[1] / len, out[2] / len];
        }
      }
    }
    return [dx, dy, dz];
  }

  static function extractBlockRefId(expr:Expression):Null<String> {
    return switch expr {
      case Reference(id): id;
      case ReferencePath(id, _): id;
      default: null;
    };
  }

  static function isFiniteTransform(t:Transform3):Bool {
    if (!Math.isFinite(t.x) || !Math.isFinite(t.y) || !Math.isFinite(t.z)
      || !Math.isFinite(t.qx) || !Math.isFinite(t.qy) || !Math.isFinite(t.qz) || !Math.isFinite(t.qw))
      return false;
    final norm = Math.sqrt(t.qx * t.qx + t.qy * t.qy + t.qz * t.qz + t.qw * t.qw);
    return Math.isFinite(norm) && Math.abs(norm - 1.0) <= 1e-2;
  }

  static function clamp(v:Float, lo:Float, hi:Float):Float {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
  }
}

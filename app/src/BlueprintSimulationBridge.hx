package app;

import cadkit.ConvexHullVertices;
import cadkit.Shape;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointCoordinate;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.assembly.AssemblyRecord.AssemblyConnector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import nativekit.scene.GeometryData;
import projectkit.authoring.ComponentAssembly.AssemblyMate;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;

typedef PreparedBlueprintScene = {
  final records:Array<SceneObjectData>;
  final meshes:Map<String, GeometryData>;
  final assemblyDefinition:Null<AssemblyDefinition>;
  final assemblyState:Null<AssemblyStateRecord>;
  final localCentersByDefinition:Map<String, Array<Float>>;
  final physical:Null<AssemblyPhysicalData>;
  final metresPerUnit:Float;
}

private typedef CachedPartGeometry = {
  final localCenter:Array<Float>;
  final size:CadModelDimensions;
  final geometry:GeometryData;
  final volume:Float;
  final centerOfMass:Array<Float>;
  final inertia:Array<Float>;
  final collisionHull:Array<Float>;
  final collisionWarning:Null<String>;
  final collisionErrorRatio:Float;
}

/**
 * Projects a live ADR-006 `BlueprintAssemblySession` into local-frame `EditorScene` geometry,
 * `AssemblyDefinition` kinematics (tree joints from `mate` blocks), `AssemblyStateRecord`, and
 * `AssemblyPhysicalData` so ADR-006 machines drive Machine Control and enter MuJoCo Play directly.
 */
class BlueprintSimulationBridge {
  static inline final DEFAULT_MATERIAL_ID = "neutral";
  /** Nominal aluminum 6061-T6 density (kg/m³) when a blueprint part declares no material density. */
  static inline final DEFAULT_DENSITY = 2700.0;
  static inline final MIN_HULL_THICKNESS_MM = 1.0;

  public static function prepare(session:BlueprintAssemblySession, generation:Int):PreparedBlueprintScene {
    final records:Array<SceneObjectData> = [];
    final meshes = new Map<String, GeometryData>();
    final localCenters = new Map<String, Array<Float>>();
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final assembly = session.assembly;
    if (assembly == null) {
      return {
        records: records,
        meshes: meshes,
        assemblyDefinition: null,
        assemblyState: null,
        localCentersByDefinition: localCenters,
        physical: null,
        metresPerUnit: scale
      };
    }

    final compiledOccurrences:Array<{occ:ResolvedOccurrence, compiled:CompiledBlueprint}> = [];
    for (occ in assembly.resolved) {
      final compiled = session.compiled(occ.id);
      if (compiled != null) compiledOccurrences.push({occ: occ, compiled: compiled});
    }
    if (compiledOccurrences.length == 0) {
      return {
        records: records,
        meshes: meshes,
        assemblyDefinition: null,
        assemblyState: null,
        localCentersByDefinition: localCenters,
        physical: null,
        metresPerUnit: scale
      };
    }

    final restFrames = computeRestFrames(session, assembly, compiledOccurrences);
    final geometryCache = new Map<String, CachedPartGeometry>();
    final componentDefs = new Map<String, AssemblyComponentDefinition>();
    final orderedDefs:Array<AssemblyComponentDefinition> = [];
    final occurrences:Array<AssemblyComponentOccurrence> = [];
    final physicalParts:Array<AssemblyPhysicalPart> = [];
    final compiledById = new Map<String, CompiledBlueprint>();

    for (entry in compiledOccurrences) {
      final occ = entry.occ;
      final compiled = entry.compiled;
      compiledById.set(occ.id, compiled);

      var cached = geometryCache.get(compiled.blueprintHash);
      if (cached == null) {
        cached = buildPartGeometry(compiled.part.shape);
        geometryCache.set(compiled.blueprintHash, cached);
      }

      final meshKey = BlueprintScene.OBJECT_PREFIX + generation + ":" + occ.id + ":" + compiled.blueprintHash;
      meshes.set(meshKey, cached.geometry);

      final currentFrame = BlueprintCompiler.poseToFrame(occ.pose);
      final worldCenter = AssemblyFrames.transformPoint(currentFrame, cached.localCenter[0], cached.localCenter[1],
        cached.localCenter[2]);
      final massKg = cached.volume * DEFAULT_DENSITY * scale * scale * scale;
      final record = new SceneObjectData {
        id = BlueprintScene.objectId(occ.id),
        label = occ.label,
        type = "cad-preview",
        meshSnapshot = meshKey,
        x = worldCenter.x * scale,
        y = worldCenter.y * scale,
        z = worldCenter.z * scale,
        width = cached.size.width,
        height = cached.size.height,
        depth = cached.size.depth,
        rotation = [currentFrame.qx, currentFrame.qy, currentFrame.qz, currentFrame.qw],
        red = 0.54,
        green = 0.62,
        blue = 0.71,
        visible = true,
        mass = massKg,
        dynamicBody = false,
        collisionEnabled = true
      };
      records.push(record);

      final restFrame = restFrames.get(occ.id) ?? currentFrame;
      final def:AssemblyComponentDefinition = {
        id: occ.id,
        connectors: []
      };
      componentDefs.set(occ.id, def);
      orderedDefs.push(def);
      occurrences.push({
        id: occ.id,
        definition: occ.id,
        initialPose: restFrame
      });
      localCenters.set(occ.id, cached.localCenter.copy());
      final part:AssemblyPhysicalPart = {
        id: occ.id,
        materialId: DEFAULT_MATERIAL_ID,
        volume: cached.volume,
        centerOfMass: cached.centerOfMass.copy(),
        inertia: cached.inertia.copy(),
        density: DEFAULT_DENSITY,
        collisionHull: cached.collisionHull.copy(),
        collisionWarning: cached.collisionWarning,
        collisionErrorRatio: cached.collisionErrorRatio
      };
      physicalParts.push(part);
    }

    final projected = buildKinematics(assembly, compiledById, componentDefs, restFrames, orderedDefs, occurrences);
    final physical:AssemblyPhysicalData = {
      metresPerUnit: scale,
      parts: physicalParts
    };
    return {
      records: records,
      meshes: meshes,
      assemblyDefinition: projected.definition,
      assemblyState: projected.state,
      localCentersByDefinition: localCenters,
      physical: projected.definition == null ? null : physical,
      metresPerUnit: scale
    };
  }

  static function computeRestFrames(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      compiledOccurrences:Array<{occ:ResolvedOccurrence, compiled:CompiledBlueprint}>):Map<String, AssemblyFrame> {
    final rest = new Map<String, AssemblyFrame>();
    var hasNonZeroKinematic = false;
    final zeroOverrides = new Map<String, Float>();
    for (mate in assembly.mates) {
      if (!mate.isKinematic()) continue;
      if (mate.id != null) zeroOverrides.set(mate.id, 0.0);
      final toRef = splitPortRef(mate.to);
      if (toRef != null) zeroOverrides.set(toRef.occId, 0.0);
      if (mate.value != 0.0) hasNonZeroKinematic = true;
    }
    var sourceAssembly = assembly;
    if (hasNonZeroKinematic) {
      switch assembly.withJointValues(zeroOverrides, session.registry) {
        case Ok(zeroed): sourceAssembly = zeroed;
        case Err(_):
      }
    }
    for (entry in compiledOccurrences) {
      final sourceOcc = sourceAssembly.occurrence(entry.occ.id) ?? entry.occ;
      rest.set(entry.occ.id, BlueprintCompiler.poseToFrame(sourceOcc.pose));
    }
    return rest;
  }

  static function buildPartGeometry(shape:Shape):CachedPartGeometry {
    final bounds = shape.bounds();
    final low = bounds.get_min(), high = bounds.get_max();
    final localCenter = [
      (low.get_x() + high.get_x()) / 2.0,
      (low.get_y() + high.get_y()) / 2.0,
      (low.get_z() + high.get_z()) / 2.0
    ];
    final size = CadSceneGeometry.dimensionsOf(shape);
    final mesh = shape.tessellate(0.08, 0.4);
    final geometry = CadSceneGeometry.fromMesh(mesh, shape, localCenter);
    final hull = ConvexHullVertices.safeFromMesh(mesh.vertices, mesh.vertexCount, MIN_HULL_THICKNESS_MM);

    final dx = Math.max(MIN_HULL_THICKNESS_MM, high.get_x() - low.get_x());
    final dy = Math.max(MIN_HULL_THICKNESS_MM, high.get_y() - low.get_y());
    final dz = Math.max(MIN_HULL_THICKNESS_MM, high.get_z() - low.get_z());
    var volume = dx * dy * dz;
    var com = localCenter.copy();
    var inertia = [
      volume * (dy * dy + dz * dz) / 12.0, 0.0, 0.0,
      0.0, volume * (dx * dx + dz * dz) / 12.0, 0.0,
      0.0, 0.0, volume * (dx * dx + dy * dy) / 12.0
    ];

    try {
      final props = shape.massProperties();
      final v = props.volume;
      final t = props.inertia;
      final c = props.centerOfMass;
      final valid = Math.isFinite(v) && v > 1e-6
        && Math.isFinite(c.x) && Math.isFinite(c.y) && Math.isFinite(c.z)
        && Math.isFinite(t.xx) && Math.isFinite(t.yy) && Math.isFinite(t.zz)
        && Math.isFinite(t.xy) && Math.isFinite(t.xz) && Math.isFinite(t.yz)
        && t.xx > 0.0 && t.yy > 0.0 && t.zz > 0.0;
      if (valid) {
        volume = v;
        com = [c.x, c.y, c.z];
        inertia = [t.xx, t.xy, t.xz, t.xy, t.yy, t.yz, t.xz, t.yz, t.zz];
      }
    } catch (_:Exception) {
      // Fallback to bounding-box mass properties for shell/compound shapes without closed volume.
    }

    return {
      localCenter: localCenter,
      size: size,
      geometry: geometry,
      volume: volume,
      centerOfMass: com,
      inertia: inertia,
      collisionHull: hull.vertices,
      collisionWarning: hull.warning,
      collisionErrorRatio: hull.errorRatio
    };
  }

  static function buildKinematics(assembly:EvaluatedAssembly, compiledById:Map<String, CompiledBlueprint>,
      componentDefs:Map<String, AssemblyComponentDefinition>, restFrames:Map<String, AssemblyFrame>,
      orderedDefs:Array<AssemblyComponentDefinition>,
      occurrences:Array<AssemblyComponentOccurrence>):{
        definition:Null<AssemblyDefinition>,
        state:Null<AssemblyStateRecord>
      } {
    final joints:Array<KinematicJoint> = [];
    final coordinates:Array<AssemblyJointCoordinate> = [];
    final parentOf = new Map<String, String>();
    final usedJointIds = new Map<String, Bool>();

    // Prefer kinematic mates over fixed mates so movable joints always win tree ownership.
    final orderedMates:Array<{mate:AssemblyMate, index:Int}> = [];
    for (i in 0...assembly.mates.length) {
      if (assembly.mates[i].isKinematic()) orderedMates.push({mate: assembly.mates[i], index: i});
    }
    for (i in 0...assembly.mates.length) {
      if (!assembly.mates[i].isKinematic()) orderedMates.push({mate: assembly.mates[i], index: i});
    }

    function isAncestor(possibleAncestor:String, node:String):Bool {
      var cursor:Null<String> = node;
      while (cursor != null) {
        if (cursor == possibleAncestor) return true;
        cursor = parentOf.get(cursor);
      }
      return false;
    }

    function uniqueJointId(mate:AssemblyMate, index:Int):String {
      final base = (mate.id != null && mate.id.trim() != "") ? mate.id.trim() : ("mate_" + index);
      if (!usedJointIds.exists(base)) {
        usedJointIds.set(base, true);
        return base;
      }
      var suffix = 2;
      while (usedJointIds.exists(base + "_" + suffix)) suffix++;
      final chosen = base + "_" + suffix;
      usedJointIds.set(chosen, true);
      return chosen;
    }

    for (entry in orderedMates) {
      final mate = entry.mate;
      final normKind = mate.kind.trim().toLowerCase();
      final jointType:Null<AssemblyJointType> = switch normKind {
        case "fixed": AssemblyJointType.Fixed;
        case "prismatic": AssemblyJointType.Prismatic;
        case "revolute": AssemblyJointType.Revolute;
        case "continuous": AssemblyJointType.Continuous;
        default: null;
      };
      if (jointType == null) continue;

      final fromRef = splitPortRef(mate.from);
      final toRef = splitPortRef(mate.to);
      if (fromRef == null || toRef == null || fromRef.occId == toRef.occId) continue;

      final parentId = fromRef.occId;
      final childId = toRef.occId;
      final parentDef = componentDefs.get(parentId);
      final childDef = componentDefs.get(childId);
      final parentRest = restFrames.get(parentId);
      final childRest = restFrames.get(childId);
      if (parentDef == null || childDef == null || parentRest == null || childRest == null) continue;

      // Enforce forest/tree invariant: at most one incoming tree joint per child and no cycles.
      if (parentOf.exists(childId) || isAncestor(childId, parentId)) continue;

      final jointId = uniqueJointId(mate, entry.index);
      final jointWorld = resolveJointWorldFrame(compiledById.get(parentId), fromRef.portName, parentRest,
        compiledById.get(childId), toRef.portName, childRest);

      // Express the exact shared world joint frame in each side's rest local frame so q = 0 reproduces
      // the authored rest pose even when occurrences carry explicit offsets from their mate ports.
      final parentConnFrame = AssemblyFrames.compose(AssemblyFrames.inverse(parentRest), jointWorld);
      final childConnFrame = AssemblyFrames.compose(AssemblyFrames.inverse(childRest), jointWorld);
      final parentConnName = "__bp_" + jointId + "_parent";
      final childConnName = "__bp_" + jointId + "_child";
      final parentConn:AssemblyConnector = {name: parentConnName, frame: parentConnFrame};
      final childConn:AssemblyConnector = {name: childConnName, frame: childConnFrame};
      parentDef.connectors.push(parentConn);
      childDef.connectors.push(childConn);

      final axisVec = normalizeAxis(mate.axisX, mate.axisY, mate.axisZ);
      final degToRad = Math.PI / 180.0;
      var lower:Null<Float> = null;
      var upper:Null<Float> = null;
      var defaultValue = 0.0;
      switch jointType {
        case Prismatic:
          lower = mate.min;
          upper = mate.max;
          defaultValue = clampFinite(mate.value, lower, upper);
        case Revolute:
          lower = mate.min == null ? null : mate.min * degToRad;
          upper = mate.max == null ? null : mate.max * degToRad;
          defaultValue = clampFinite(mate.value * degToRad, lower, upper);
        case Continuous:
          defaultValue = Math.isFinite(mate.value) ? mate.value * degToRad : 0.0;
        default:
      }

      final limits:AssemblyJointLimits = {
        lower: lower,
        upper: upper,
        velocity: null,
        effort: null
      };
      final joint:KinematicJoint = {
        id: jointId,
        type: jointType,
        role: AssemblyJointRole.Tree,
        parent: parentId,
        parentConnector: parentConnName,
        child: childId,
        childConnector: childConnName,
        axis: axisVec,
        limits: limits,
        defaultValue: defaultValue,
        driven: jointType == AssemblyJointType.Fixed ? null : true
      };
      joints.push(joint);
      parentOf.set(childId, parentId);
      if (AssemblyDefinitionCodec.hasCoordinate(jointType)) {
        coordinates.push({joint: jointId, value: defaultValue});
      }
    }

    final definitionId = sanitizeAssemblyId(assembly.name);
    final definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: definitionId,
      lengthUnit: "mm",
      definitions: orderedDefs,
      occurrences: occurrences,
      joints: joints
    };
    final state:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: definitionId,
      jointCoordinates: coordinates,
      rootPoses: []
    };

    try {
      AssemblyDefinitionCodec.validate(definition);
      AssemblyDefinitionCodec.validateState(definition, state);
      return {definition: definition, state: state};
    } catch (_:Exception) {
      return {definition: null, state: null};
    }
  }

  static function resolveJointWorldFrame(parentCompiled:Null<CompiledBlueprint>, fromPort:String,
      parentRest:AssemblyFrame, childCompiled:Null<CompiledBlueprint>, toPort:String,
      childRest:AssemblyFrame):AssemblyFrame {
    final parentPort = parentCompiled?.frame(fromPort);
    if (parentPort != null) return AssemblyFrames.compose(parentRest, parentPort);
    final childPort = childCompiled?.frame(toPort);
    if (childPort != null) return AssemblyFrames.compose(childRest, childPort);
    return childRest;
  }

  static function normalizeAxis(x:Float, y:Float, z:Float):AssemblyVector {
    final len = Math.sqrt(x * x + y * y + z * z);
    if (!Math.isFinite(len) || len <= 1e-9) return new AssemblyVector(0.0, 0.0, 1.0);
    return new AssemblyVector(x / len, y / len, z / len);
  }

  static function clampFinite(value:Float, lower:Null<Float>, upper:Null<Float>):Float {
    var clamped = Math.isFinite(value) ? value : 0.0;
    if (lower != null && clamped < lower) clamped = lower;
    if (upper != null && clamped > upper) clamped = upper;
    return clamped;
  }

  static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final trimmed = ref.trim();
    final pair = trimmed.splitOnce(".");
    if (pair == null || pair.before.trim() == "" || pair.after.trim() == "") return null;
    return {occId: pair.before.trim(), portName: pair.after.trim()};
  }

  static function sanitizeAssemblyId(name:String):String {
    final trimmed = name.trim();
    return trimmed == "" ? "blueprint-assembly" : trimmed;
  }
}

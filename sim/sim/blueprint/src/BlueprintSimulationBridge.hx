package materia.sim.blueprint;

import materia.cad.Shape;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.FastPreviewMesh;
import materia.cad.scene.CadModelDimensions;
import materia.cad.scene.CadSceneGeometry;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.MassBudget.BodyMassProps;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointCoordinate;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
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
import materia.scene.GeometryData;
import materia.sim.MotionType;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.scene.SceneObjectData;
import materia.sim.assembly.AssemblySimModel;
import materia.sim.assembly.AssemblySimModel.AssemblyJointKind;
import materia.sim.assembly.AssemblySimModel.AssemblyJointSpec;
import materia.sim.assembly.AssemblySimModel.AssemblyProxyBox;
import materia.spatial.ConvexHullVertices;
import materia.spatial.LengthUnit;
import materia.spatial.Transform3;
import std.units.Length;

typedef PreparedBlueprintScene = {
  final records:Array<SceneObjectData>;
  final meshes:Map<String, GeometryData>;
  final assemblyDefinition:Null<AssemblyDefinition>;
  final assemblyState:Null<AssemblyStateRecord>;
  final localCentersByDefinition:Map<String, Array<Float>>;
  final physical:Null<AssemblyPhysicalData>;
  final simModel:Null<AssemblySimModel>;
  final metresPerUnit:Float;
}

private typedef CachedPartGeometry = {
  final localCenter:Array<Float>;
  final size:CadModelDimensions;
  final proxyBox:AssemblyProxyBox;
  final geometry:GeometryData;
  final volume:Float;
  final centerOfMass:Array<Float>;
  final inertia:Array<Float>;
  final collisionHull:Array<Float>;
  final collisionWarning:Null<String>;
  final collisionErrorRatio:Float;
}

/**
 * Content-hash cache of tessellated `GeometryData`, bounding boxes, mass properties, and
 * convex collision hulls reused across `BlueprintSimulationBridge.prepare(...)` calls.
 *
 * Holds only managed geometry buffers (zero native OCCT handles), so live Manifold parameter
 * drags, kinematic joint drags, and single-part edits skip OCCT re-tessellation, convex-hull
 * recomputation, and mass-property queries for every unchanged occurrence.
 */
class BlueprintGeometryCache {
  var entries:Map<String, CachedPartGeometry> = Map();
  public final solidMass:BlueprintSolidMass = BlueprintSolidMass();
  public private(set) var hits:Int = 0;
  public private(set) var occtTessellations:Int = 0;
  public private(set) var previewBuilds:Int = 0;
  public private(set) var articulationCompiles:Int = 0;
  public private(set) var poseOnlySyncs:Int = 0;

  public function new() {}

  public function size():Int {
    var count = 0;
    for (_ in entries.keys()) count++;
    return count;
  }

  public function resetStats():Void {
    hits = 0;
    occtTessellations = 0;
    previewBuilds = 0;
    articulationCompiles = 0;
    poseOnlySyncs = 0;
  }

  public function clear():Void entries = Map();

  internal function get(key:String):Null<CachedPartGeometry> {
    final existing = entries.get(key);
    if (existing != null) hits++;
    return existing;
  }

  internal function put(key:String, entry:CachedPartGeometry, isPreview:Bool):Void {
    entries.set(key, entry);
    if (isPreview) previewBuilds++;
    else occtTessellations++;
  }

  internal function recordArticulationCompile():Void articulationCompiles++;

  public function recordPoseOnlySync():Void poseOnlySyncs++;

  internal function prune(activeKeys:Map<String, Bool>, keepCommittedOcct:Bool):Void {
    final stale:Array<String> = [];
    for (key in entries.keys()) {
      if (activeKeys.exists(key)) continue;
      if (keepCommittedOcct && key.startsWith("occt:")) continue;
      stale.push(key);
    }
    for (key in stale) entries.remove(key);
  }
}

/** Headless read-only contract implemented by live blueprint assembly sessions for scene/sim projection. */
interface BlueprintSceneSource {
  public private(set) var assembly:Null<EvaluatedAssembly>;
  public private(set) var registry:ComponentRegistry;
  public private(set) var fastPreviewActive:Bool;
  function previewMesh(occurrenceId:String):Null<FastPreviewMesh>;
  function compiled(occurrenceId:String):Null<CompiledBlueprint>;
  function displayPose(occ:ResolvedOccurrence):BlueprintPose;
  function resolvePortPosesForOccurrence(occ:ResolvedOccurrence):Map<String, BlueprintPose>;
}

/**
 * Projects a live ADR-006 `BlueprintAssemblySession` into local-frame `EditorScene` geometry,
 * Layer 3 `materia.sim.assembly.AssemblySimModel` (compiled via `AssemblyArticulationCompiler` with
 * real OCCT-measured collision bounds and resolved port frames), `AssemblyDefinition`,
 * `AssemblyStateRecord`, and `AssemblyPhysicalData` for Machine Control and MuJoCo Play.
 */
class BlueprintSimulationBridge {
  public static inline final OBJECT_PREFIX = "blueprint:";
  public static function objectId(occurrenceId:String):String return OBJECT_PREFIX + occurrenceId;

  static inline final DEFAULT_MATERIAL_ID = "neutral";
  /** Nominal aluminum 6061-T6 density (kg/m³) when a blueprint part declares no material density. */
  static inline final DEFAULT_DENSITY = 2700.0;
  static inline final MIN_HULL_THICKNESS_MM = 1.0;

  /**
   * Compile rigid-body rest poses, masses, OCCT-measured proxy bounds, and kinematic tree joints
   * through Layer 3 `materia-sim-assembly` (`AssemblyArticulationCompiler`) using Materia's canonical
   * physical defaults (`DEFAULT_DENSITY`, `minMassKg`, `maxMassKg`).
   */
  public static function compileArticulation(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledBoundsByOccId:Map<String, AssemblyProxyBox>,
      resolvedPortPoses:Map<String, BlueprintPose>,
      exactSolids:Map<String, BodyMassProps>):Result<AssemblySimModel, String> {
    return BlueprintMjcfExport.compileArticulation(assembly, registry, compiledBoundsByOccId, resolvedPortPoses,
      exactSolids);
  }

  public static function prepare(session:BlueprintSceneSource, generation:Int,
      ?geometryCache:BlueprintGeometryCache, skipSimulationCompile:Bool = false):PreparedBlueprintScene {
    final records:Array<SceneObjectData> = [];
    final meshes = Map<String, GeometryData>();
    final localCenters = Map<String, Array<Float>>();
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
        simModel: null,
        metresPerUnit: scale
      };
    }

    final sceneOccurrences:Array<{
      occ:ResolvedOccurrence,
      compiled:Null<CompiledBlueprint>,
      preview:Null<FastPreviewMesh>
    }> = [];
    for (occ in assembly.resolved) {
      final preview = session.previewMesh(occ.id);
      if (preview != null) {
        sceneOccurrences.push({occ: occ, compiled: null, preview: preview});
        continue;
      }
      final compiled = session.compiled(occ.id);
      if (compiled != null) sceneOccurrences.push({occ: occ, compiled: compiled, preview: null});
    }
    if (sceneOccurrences.length == 0) {
      return {
        records: records,
        meshes: meshes,
        assemblyDefinition: null,
        assemblyState: null,
        localCentersByDefinition: localCenters,
        physical: null,
        simModel: null,
        metresPerUnit: scale
      };
    }

    // Measure exact OCCT CAD geometry or direct Manifold fast-preview meshes, bounding boxes (SI metres),
    // and resolved port frames, reusing cached managed geometry across unchanged hashes.
    final cache = geometryCache ?? BlueprintGeometryCache();
    final activeCacheKeys = Map<String, Bool>();
    final cachedByOccId = Map<String, CachedPartGeometry>();
    final compiledBoundsByOccId = Map<String, AssemblyProxyBox>();
    final resolvedPortPoses = Map<String, BlueprintPose>();
    for (entry in sceneOccurrences) {
      final occ = entry.occ;
      final preview = entry.preview;
      final compiled = entry.compiled;
      if (preview != null) {
        final cacheKey = "preview:" + preview.blueprintHash;
        activeCacheKeys.set(cacheKey, true);
        var cached = cache.get(cacheKey);
        if (cached == null) {
          cached = buildPreviewPartGeometry(preview, !skipSimulationCompile);
          cache.put(cacheKey, cached, true);
        }
        cachedByOccId.set(occ.id, cached);
        compiledBoundsByOccId.set(occ.id, cached.proxyBox);
        for (portName => portPose in session.resolvePortPosesForOccurrence(occ)) {
          resolvedPortPoses.set('${occ.id}.$portName', portPose);
        }
      } else if (compiled != null) {
        final cacheKey = "occt:" + compiled.blueprintHash;
        activeCacheKeys.set(cacheKey, true);
        var cached = cache.get(cacheKey);
        if (cached == null) {
          cached = buildPartGeometry(compiled.part.shape);
          cache.put(cacheKey, cached, false);
        }
        cachedByOccId.set(occ.id, cached);
        compiledBoundsByOccId.set(occ.id, cached.proxyBox);
        for (portName => portPose in session.resolvePortPosesForOccurrence(occ)) {
          resolvedPortPoses.set('${occ.id}.$portName', portPose);
        }
      }
    }
    cache.prune(activeCacheKeys, session.fastPreviewActive);

    // Compile rigid-body rest poses, masses, OCCT-measured proxy bounds, and kinematic tree joints
    // through Layer 3 `materia-sim-assembly` (`AssemblyArticulationCompiler`). Skipped during live
    // Manifold parameter drag (`skipSimulationCompile == true`) and rebuilt once on commit/cancel.
    final compiledByOccId = Map<String, CompiledBlueprint>();
    for (entry in sceneOccurrences) {
      if (entry.compiled != null) compiledByOccId.set(entry.occ.id, entry.compiled);
    }
    final exactSolids = skipSimulationCompile
      ? Map<String, BodyMassProps>():cache.solidMass.collect(assembly, id -> compiledByOccId.get(id));
    final simModel:Null<AssemblySimModel> = if (skipSimulationCompile) {
      null;
    } else {
      cache.recordArticulationCompile();
      switch compileArticulation(assembly, session.registry, compiledBoundsByOccId, resolvedPortPoses,
        exactSolids) {
        case Ok(model): model;
        case Err(_): null;
      }
    };

    final componentDefs = Map<String, AssemblyComponentDefinition>();
    final orderedDefs:Array<AssemblyComponentDefinition> = [];
    final occurrences:Array<AssemblyComponentOccurrence> = [];
    final physicalParts:Array<AssemblyPhysicalPart> = [];

    for (entry in sceneOccurrences) {
      final occ = entry.occ;
      final preview = entry.preview;
      final compiled = entry.compiled;
      final cached = cachedByOccId.get(occ.id);
      if (cached == null) continue;

      final meshKey = if (preview != null) {
        OBJECT_PREFIX + generation + ":" + occ.id + ":preview:" + preview.blueprintHash;
      } else if (compiled != null) {
        OBJECT_PREFIX + generation + ":" + occ.id + ":" + compiled.blueprintHash;
      } else {
        continue;
      };
      meshes.set(meshKey, cached.geometry);

      final currentFrame = BlueprintCompiler.poseToFrame(session.displayPose(occ));
      final worldCenter = AssemblyFrames.transformPoint(currentFrame, cached.localCenter[0], cached.localCenter[1],
        cached.localCenter[2]);
      final bodySpec = simModel?.body(occ.id);
      final volumeM3 = cached.volume * scale * scale * scale;
      final ownMassKg = skipSimulationCompile ? 0.0
        : AssemblyMassEvaluator.evaluateOccurrence(occ, session.registry, {
          exact: exactSolids,
          defaultDensityKgM3: DEFAULT_DENSITY
        }).totalMassKg;
      final density = ownMassKg > 0.0 && volumeM3 > 0.0 ? ownMassKg / volumeM3 : DEFAULT_DENSITY;
      final massKg = (bodySpec != null && bodySpec.motionType == MotionType.Dynamic && bodySpec.massKg > 0.0)
        ? bodySpec.massKg : volumeM3 * density;

      final record = SceneObjectData {
        id = objectId(occ.id),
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

      final restFrame = bodySpec != null ? transform3ToMmFrame(bodySpec.restWorldPose) : currentFrame;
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
        density: density,
        collisionHull: cached.collisionHull.copy(),
        collisionWarning: cached.collisionWarning,
        collisionErrorRatio: cached.collisionErrorRatio
      };
      physicalParts.push(part);
    }

    final projected = simModel == null
      ? {definition: null, state: null}
      : projectSimModel(assembly, simModel, componentDefs, orderedDefs, occurrences);
    if (projected.definition != null && projected.state != null) {
      final liveState = AssemblyState(projected.definition, projected.state);
      for (record in records) {
        final occId = record.id.removePrefix(OBJECT_PREFIX);
        final cached = cachedByOccId.get(occId);
        if (cached == null) continue;
        final poseFrame = liveState.worldPose(occId);
        final worldCenter = AssemblyFrames.transformPoint(poseFrame, cached.localCenter[0], cached.localCenter[1],
          cached.localCenter[2]);
        record.x = worldCenter.x * scale;
        record.y = worldCenter.y * scale;
        record.z = worldCenter.z * scale;
        record.rotation = [poseFrame.qx, poseFrame.qy, poseFrame.qz, poseFrame.qw];
      }
    }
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
      simModel: simModel,
      metresPerUnit: scale
    };
  }

  static function buildPreviewPartGeometry(preview:FastPreviewMesh,
      computeCollisionHull:Bool = true):CachedPartGeometry {
    final bounds = preview.bounds;
    final low = bounds.get_min();
    final high = bounds.get_max();
    final localCenter = [
      (low.get_x() + high.get_x()) / 2.0,
      (low.get_y() + high.get_y()) / 2.0,
      (low.get_z() + high.get_z()) / 2.0
    ];
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final minSize = CadSceneGeometry.MIN_SCENE_SIZE;
    final size:CadModelDimensions = {
      width: Math.max((high.get_x() - low.get_x()) * scale, minSize),
      height: Math.max((high.get_y() - low.get_y()) * scale, minSize),
      depth: Math.max((high.get_z() - low.get_z()) * scale, minSize)
    };
    final geometry = CadSceneGeometry.fromFastPreviewMesh(preview.mesh, bounds, preview.watertight, localCenter);
    final hull = computeCollisionHull
      ? ConvexHullVertices.safeFromMesh(preview.mesh.vertices, preview.mesh.vertexCount, MIN_HULL_THICKNESS_MM)
      : {vertices: [], warning: null, errorRatio: 0.0};

    final dx = Math.max(MIN_HULL_THICKNESS_MM, high.get_x() - low.get_x());
    final dy = Math.max(MIN_HULL_THICKNESS_MM, high.get_y() - low.get_y());
    final dz = Math.max(MIN_HULL_THICKNESS_MM, high.get_z() - low.get_z());
    final proxyBox = AssemblyProxyBox(Length.mm(localCenter[0]).toM(), Length.mm(localCenter[1]).toM(),
      Length.mm(localCenter[2]).toM(), Length.mm(dx * 0.5).toM(), Length.mm(dy * 0.5).toM(),
      Length.mm(dz * 0.5).toM());
    final volume = (Math.isFinite(preview.volume) && preview.volume > 1e-6) ? preview.volume : (dx * dy * dz);
    final com = localCenter.copy();
    final inertia = [
      volume * (dy * dy + dz * dz) / 12.0, 0.0, 0.0,
      0.0, volume * (dx * dx + dz * dz) / 12.0, 0.0,
      0.0, 0.0, volume * (dx * dx + dy * dy) / 12.0
    ];

    return {
      localCenter: localCenter,
      size: size,
      proxyBox: proxyBox,
      geometry: geometry,
      volume: volume,
      centerOfMass: com,
      inertia: inertia,
      collisionHull: hull.vertices,
      collisionWarning: hull.warning,
      collisionErrorRatio: hull.errorRatio
    };
  }

  static function buildPartGeometry(shape:Shape):CachedPartGeometry {
    final bounds = shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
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
    final proxyBox = AssemblyProxyBox(Length.mm(localCenter[0]).toM(), Length.mm(localCenter[1]).toM(),
      Length.mm(localCenter[2]).toM(), Length.mm(dx * 0.5).toM(), Length.mm(dy * 0.5).toM(),
      Length.mm(dz * 0.5).toM());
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
      proxyBox: proxyBox,
      geometry: geometry,
      volume: volume,
      centerOfMass: com,
      inertia: inertia,
      collisionHull: hull.vertices,
      collisionWarning: hull.warning,
      collisionErrorRatio: hull.errorRatio
    };
  }

  /** Projects a compiled `AssemblySimModel` into `AssemblyDefinition` + `AssemblyStateRecord` for Machine Control & Play. */
  static function projectSimModel(assembly:EvaluatedAssembly, simModel:AssemblySimModel,
      componentDefs:Map<String, AssemblyComponentDefinition>, orderedDefs:Array<AssemblyComponentDefinition>,
      occurrences:Array<AssemblyComponentOccurrence>):{
        definition:Null<AssemblyDefinition>,
        state:Null<AssemblyStateRecord>
      } {
    final joints:Array<KinematicJoint> = [];
    final coordinates:Array<AssemblyJointCoordinate> = [];
    final jointSpecById = Map<String, AssemblyJointSpec>();
    for (j in simModel.joints) jointSpecById.set(j.id, j);

    final coupledTargets = Map<String, Bool>();
    for (c in simModel.couplings) coupledTargets.set(c.drivenJointId, true);

    final coordByJointId = Map<String, Float>();
    for (jointSpec in simModel.joints) {
      final parentDef = componentDefs.get(jointSpec.parentBodyId);
      final childDef = componentDefs.get(jointSpec.childBodyId);
      if (parentDef == null || childDef == null) continue;

      final jointType:AssemblyJointType = switch jointSpec.kind {
        case AssemblyJointKind.Fixed: AssemblyJointType.Fixed;
        case AssemblyJointKind.Prismatic: AssemblyJointType.Prismatic;
        case AssemblyJointKind.Revolute: AssemblyJointType.Revolute;
        case AssemblyJointKind.Continuous: AssemblyJointType.Continuous;
      };

      final parentConnName = "__bp_" + jointSpec.id + "_parent";
      final childConnName = "__bp_" + jointSpec.id + "_child";
      final parentConn:AssemblyConnector = {name: parentConnName, frame: transform3ToMmFrame(jointSpec.frameA)};
      final childConn:AssemblyConnector = {name: childConnName, frame: transform3ToMmFrame(jointSpec.frameB)};
      parentDef.connectors.push(parentConn);
      childDef.connectors.push(childConn);

      final axisVec = AssemblyVector(jointSpec.axisLocal[0], jointSpec.axisLocal[1], jointSpec.axisLocal[2]);
      var lower:Null<Float> = null;
      var upper:Null<Float> = null;
      var defaultValue = 0.0;
      switch jointSpec.kind {
        case AssemblyJointKind.Prismatic:
          lower = jointSpec.lowerLimitLength()?.toMm();
          upper = jointSpec.upperLimitLength()?.toMm();
          defaultValue = clampFinite(jointSpec.initialLength()?.toMm() ?? 0.0, lower, upper);
        case AssemblyJointKind.Revolute:
          lower = jointSpec.lowerLimitAngle()?.toRad();
          upper = jointSpec.upperLimitAngle()?.toRad();
          defaultValue = clampFinite(jointSpec.initialAngle()?.toRad() ?? 0.0, lower, upper);
        case AssemblyJointKind.Continuous:
          defaultValue = Math.isFinite(jointSpec.initialValueSi) ? jointSpec.initialValueSi : 0.0;
        case AssemblyJointKind.Fixed:
      }

      final limits:AssemblyJointLimits = {
        lower: lower,
        upper: upper,
        velocity: null,
        effort: null
      };
      final isDrivenInput = jointType != AssemblyJointType.Fixed && !coupledTargets.exists(jointSpec.id);
      final joint:KinematicJoint = {
        id: jointSpec.id,
        type: jointType,
        role: AssemblyJointRole.Tree,
        parent: jointSpec.parentBodyId,
        parentConnector: parentConnName,
        child: jointSpec.childBodyId,
        childConnector: childConnName,
        axis: axisVec,
        limits: limits,
        defaultValue: defaultValue,
        driven: isDrivenInput ? true : null
      };
      joints.push(joint);
      if (AssemblyDefinitionCodec.hasCoordinate(jointType)) {
        coordByJointId.set(jointSpec.id, defaultValue);
      }
    }

    final couplings:Array<AssemblyJointCoupling> = [];
    final usedCouplingIds = Map<String, Bool>();
    for (c in simModel.couplings) {
      final drivenSpec = jointSpecById.get(c.drivenJointId);
      if (drivenSpec == null || !coordByJointId.exists(c.drivenJointId)) continue;
      final drivenScale = drivenSpec.kind == AssemblyJointKind.Prismatic ? 1000.0 : 1.0;
      var coupledSum = 0.0;
      var allTermsValid = true;
      final termEntries:Array<AssemblyJointCoupling> = [];
      for (i in 0...c.terms.length) {
        final term = c.terms[i];
        final driverSpec = jointSpecById.get(term.driverJointId);
        final driverCoord = coordByJointId.get(term.driverJointId);
        if (driverSpec == null || driverCoord == null) {
          allTermsValid = false;
          break;
        }
        final driverScale = driverSpec.kind == AssemblyJointKind.Prismatic ? 1000.0 : 1.0;
        final ratioDef = term.ratioSi * drivenScale / driverScale;
        final offsetDef = (i == 0 ? c.offsetSi : 0.0) * drivenScale;
        final baseId = c.terms.length == 1 ? c.id : '${c.id}_t$i';
        var cId = baseId;
        var suffix = 2;
        while (usedCouplingIds.exists(cId)) {
          cId = '${baseId}_$suffix';
          suffix++;
        }
        usedCouplingIds.set(cId, true);
        termEntries.push({
          id: cId,
          source: term.driverJointId,
          target: c.drivenJointId,
          ratio: ratioDef,
          offset: offsetDef
        });
        coupledSum += driverCoord * ratioDef + offsetDef;
      }
      if (!allTermsValid || termEntries.length == 0) continue;
      for (entry in termEntries) couplings.push(entry);
      coordByJointId.set(c.drivenJointId, coupledSum);
    }

    for (i in 0...joints.length) {
      final joint = joints[i];
      if (!AssemblyDefinitionCodec.hasCoordinate(joint.type)) continue;
      final val = coordByJointId.get(joint.id) ?? joint.defaultValue;
      joints[i] = {
        id: joint.id,
        type: joint.type,
        role: joint.role,
        parent: joint.parent,
        parentConnector: joint.parentConnector,
        child: joint.child,
        childConnector: joint.childConnector,
        axis: joint.axis,
        limits: joint.limits,
        defaultValue: val,
        closureTolerance: joint.closureTolerance,
        driven: joint.driven,
        includePath: joint.includePath,
        passive: joint.passive,
        stop: joint.stop,
        biasForce: joint.biasForce
      };
      coordinates.push({joint: joint.id, value: val});
    }

    final definitionId = sanitizeAssemblyId(assembly.name);
    final definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: definitionId,
      lengthUnit: "mm",
      definitions: orderedDefs,
      occurrences: occurrences,
      joints: joints,
      couplings: couplings.length > 0 ? couplings : null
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

  static function transform3ToMmFrame(t:Transform3):AssemblyFrame {
    return AssemblyFrames.fromTransform(t, LengthUnit.MM_PER_METRE);
  }

  static function clampFinite(value:Float, lower:Null<Float>, upper:Null<Float>):Float {
    var clamped = Math.isFinite(value) ? value : 0.0;
    if (lower != null && clamped < lower) clamped = lower;
    if (upper != null && clamped > upper) clamped = upper;
    return clamped;
  }

  static function sanitizeAssemblyId(name:String):String {
    final trimmed = name.trim();
    return trimmed == "" ? "blueprint-assembly" : trimmed;
  }
}

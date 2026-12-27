package app.editor.blueprint;

import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.blueprint.ui.BlueprintScene;

import app.project.DesignProject;
import app.project.ProjectAssemblyController;
import app.project.ProjectDocumentSession;
import app.simulation.SensorConfiguration;
import app.ui.EditorScene;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.BlueprintCompiler;
import cadkit.scene.CadSceneGeometry;
import componentkit.ComponentRegistry;
import materia.assembly.AssemblyFrames;
import materia.extensions.MateriaExtensions;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentProjectDiscovery;
import simkit.blueprint.BlueprintSimulationBridge;
import simkit.blueprint.BlueprintSimulationBridge.BlueprintGeometryCache;

/**
 * Blueprint assembly session lifecycle, registry/asset setup, and live 3D scene projection
 * extracted from `ProjectDocumentSession`.
 */
class ProjectBlueprintController {
  public static function openBlueprintAssembly(session:ProjectDocumentSession, absolute:Null<String>, source:String,
      ?owner:DesignProject):Void {
    final built = switch buildBlueprintRegistry(absolute, owner, source) {
      case Ok(v): v;
      case Err(reason): throw Exception(reason);
    };
    final ownerDoc = ProjectDocumentSession.createDocument();
    final bpSession = BlueprintAssemblySession(null, null, ownerDoc.history, session.sharedBlueprintCache);
    var next:Null<EditorScene> = null;
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      if (bpSession.open(source, built.registry, built.resolver) is Err(reason)) {
        throw Exception(reason);
      }
      if (absolute != null) bpSession.attachPath(absolute, owner == null ? null : [owner.path]);
      session.blueprintSceneRevision = session.generation + 1;
      final geomCache = BlueprintGeometryCache();
      final prepared = BlueprintSimulationBridge.prepare(bpSession, session.blueprintSceneRevision, geomCache);
      next = EditorScene(prepared.records, ownerDoc, null, prepared.meshes, viewOnly: true);
      next.prepareCadDetails();
      nextSensors = SensorConfiguration(null, ownerDoc);
      handedOff = true;
      session.replace(next, nextSensors, absolute, null, ownerDoc);
      session.setBlueprintAssembly(bpSession);
      session.setBlueprintGeometryCache(geomCache);
      session.blueprintSyncedRevision = bpSession.revision;
      session.blueprintSyncedParameterPreviewRevision = bpSession.parameterPreviewRevision;
      installBlueprintAssembly(session, prepared, next);
      final targetScene = next;
      bpSession.onChanged = () -> syncBlueprintScene(session, bpSession, targetScene);
      bpSession.onIntegrityOverlayChanged = () -> {
        if (session.blueprintAssembly == bpSession && !bpSession.closed) {
          BlueprintScene.applyIntegrityHighlights(targetScene, bpSession.integrityOverlay);
        }
      };
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      bpSession.close();
      throw error;
    }
  }

  public static function installBlueprintAssembly(session:ProjectDocumentSession,
      prepared:BlueprintSimulationBridge.PreparedBlueprintScene, target:EditorScene):Void {
    session.setBlueprintSimModel(prepared.simModel);
    final definition = prepared.assemblyDefinition;
    final physical = prepared.physical;
    if (definition != null && physical != null) {
      session.setProjectPhysical(physical);
      ProjectAssemblyController.configureAssembly(session, target, definition);
      ProjectAssemblyController.installAssemblyRuntime(session, definition,
        AssemblyState(definition, prepared.assemblyState), prepared.localCentersByDefinition,
        prepared.metresPerUnit);
    } else {
      session.setProjectPhysical(null);
      ProjectAssemblyController.configureAssembly(session, target, null);
      ProjectAssemblyController.installAssemblyRuntime(session, null, null, null, prepared.metresPerUnit);
    }
  }

  public static function syncBlueprintScene(session:ProjectDocumentSession, bpSession:BlueprintAssemblySession,
      target:EditorScene):Void {
    if (session.blueprintAssembly != bpSession || bpSession.closed) return;
    final geomCache = session.blueprintGeometryCache;

    // Fast path for live kinematic joint preview (`setJointPreview` / `resetJointsToHome`):
    // geometry and topology are unchanged, so update occurrence transforms in-place without
    // rebuilding meshes or recompiling `AssemblyArticulationCompiler`.
    if (!bpSession.fastPreviewActive && bpSession.revision == session.blueprintSyncedRevision
      && bpSession.parameterPreviewRevision == session.blueprintSyncedParameterPreviewRevision
      && tryApplyJointPreviewTransforms(session, bpSession, target)) {
      geomCache?.recordPoseOnlySync();
      BlueprintScene.applyIntegrityHighlights(target, bpSession.integrityOverlay);
      return;
    }

    final livePreview = bpSession.fastPreviewActive;
    final prepared = BlueprintSimulationBridge.prepare(bpSession, ++session.blueprintSceneRevision, geomCache,
      livePreview);
    for (record in prepared.records) {
      final previous = target.object(record.id);
      if (previous != null) {
        record.visible = previous.visible;
        record.hiddenBy = previous.hiddenBy.copy();
      }
    }
    target.replaceGeneratedGeometry(prepared.records, prepared.meshes);
    session.blueprintSyncedRevision = bpSession.revision;
    session.blueprintSyncedParameterPreviewRevision = bpSession.parameterPreviewRevision;
    if (!livePreview) installBlueprintAssembly(session, prepared, target);
    BlueprintScene.applyIntegrityHighlights(target, bpSession.integrityOverlay);
  }

  static function tryApplyJointPreviewTransforms(session:ProjectDocumentSession, bpSession:BlueprintAssemblySession,
      target:EditorScene):Bool {
    final assembly = bpSession.assembly;
    final centers = session.assemblyLocalCentersByDefinition;
    if (assembly == null || centers == null || assembly.resolved.length == 0) return false;
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final transforms:Array<{id:String, x:Float, y:Float, z:Float, rotation:Array<Float>}> = [];
    for (occ in assembly.resolved) {
      if (bpSession.compiled(occ.id) == null) continue;
      final sceneId = BlueprintScene.objectId(occ.id);
      final center = centers.get(occ.id);
      if (center == null || center.length != 3 || target.object(sceneId) == null) return false;
      final frame = BlueprintCompiler.poseToFrame(occ.pose);
      final world = AssemblyFrames.transformPoint(frame, center[0], center[1], center[2]);
      transforms.push({
        id: sceneId,
        x: world.x * scale,
        y: world.y * scale,
        z: world.z * scale,
        rotation: [frame.qx, frame.qy, frame.qz, frame.qw]
      });
    }
    if (transforms.length == 0) return false;
    target.setAssemblyOccurrenceTransforms(transforms);
    return true;
  }

  public static function retryBlueprintRegistry(session:ProjectDocumentSession):Result<EvaluatedAssembly, String> {
    final bp = session.blueprintAssembly;
    if (bp == null) return Err("No open blueprint assembly");
    final built = try buildBlueprintRegistry(session.path, session.designProject, bp.source);
    return bp.retryWithRegistry(built.registry, built.resolver);
  }

  public static function selectedBlueprintTarget(session:ProjectDocumentSession):Null<String> {
    final bp = session.blueprintAssembly;
    if (bp == null) return null;
    return BlueprintScene.targetId(bp, session.scene.selectedId);
  }

  public static function inspectSelected(session:ProjectDocumentSession):Null<Result<Array<AssemblyParameterState>, String>> {
    final bp = session.blueprintAssembly;
    final target = selectedBlueprintTarget(session);
    return (bp == null || target == null) ? null : bp.inspect(target);
  }

  public static function buildBlueprintRegistry(absolute:Null<String>, owner:Null<DesignProject>,
      ?assemblySource:String):Result<{
        registry:ComponentRegistry,
        resolver:(String) -> Result<String, String>
      }, String> {
    final registry = ComponentRegistry();
    _ = try MateriaExtensions.builtin().registerBlueprints(registry);
    final projectDir = owner == null ? null : std.fs.Path.of(owner.path).parent()?.toString();
    final assemblyDir = absolute == null ? null : std.fs.Path.of(absolute).parent()?.toString();
    final scanDir = projectDir ?? assemblyDir;
    if (scanDir != null) {
      _ = try ComponentProjectDiscovery.registerProjectContext(registry, scanDir, assemblySource, absolute);
    }
    return Ok({registry: registry, resolver: blueprintAssetResolver(scanDir, assemblyDir)});
  }

  static function blueprintAssetResolver(baseDir:Null<String>,
      assemblyDir:Null<String>):(String) -> Result<String, String> {
    return asset -> {
      if (std.fs.Path.of(asset).isAbsolute() && std.fs.Files.metadata(asset).isOk()) return Ok(asset);
      if (baseDir != null) {
        final candidate = std.fs.Path.of(baseDir).join(asset).toString();
        if (std.fs.Files.metadata(candidate).isOk()) return Ok(candidate);
      }
      if (assemblyDir != null && assemblyDir != baseDir) {
        final candidate = std.fs.Path.of(assemblyDir).join(asset).toString();
        if (std.fs.Files.metadata(candidate).isOk()) return Ok(candidate);
      }
      return Err('Asset "$asset" not found');
    };
  }
}

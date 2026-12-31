package materia.sim.blueprint.ui;

import materia.cad.authoring.CadPartFormatProvider;
import materia.project.scene.SceneObjectData;
import app.core.ui.SceneEditSurface;
import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.scene.CadSceneGeometry;
import materia.component.ComponentRegistry;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.assembly.AssemblyFrames;
import materia.project.authoring.ComponentAssembly.AssemblyParameterState;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentProjectDiscovery;
import materia.sim.assembly.AssemblySimModel;
import materia.sim.blueprint.BlueprintSimulationBridge;
import materia.sim.blueprint.BlueprintSimulationBridge.BlueprintGeometryCache;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import std.Disposable;
import std.fs.Path;

/** Per-document blueprint runtime resources owned via `DocumentSessionSurface.extensions`. */
class BlueprintSessionResources implements Disposable {
  public static final DOC_KEY = ExtensionKey<BlueprintSessionResources>("blueprint.session-resources",
    raw -> raw as? BlueprintSessionResources);

  @:unobservable public private(set) var assetStore:Null<AssetStore> = null;
  @:unobservable public var geometryCache:Null<BlueprintGeometryCache> = null;
  public var simModel:Null<AssemblySimModel> = null;
  @:unobservable public var sceneRevision:Int = 0;
  @:unobservable public var syncedRevision:Int = -1;
  @:unobservable public var syncedParameterPreviewRevision:Int = -1;

  public function new() {}

  public function setAssetStore(value:Null<AssetStore>):Void {
    if (assetStore != null && assetStore != value) assetStore.close();
    assetStore = value;
  }

  public function reset():Void {
    setAssetStore(null);
    geometryCache?.clear();
    geometryCache = null;
    simModel = null;
    sceneRevision = 0;
    syncedRevision = -1;
    syncedParameterPreviewRevision = -1;
  }

  public function dispose():Void reset();
}

/**
 * Blueprint assembly session lifecycle, registry/asset setup, and live 3D scene projection
 * owned by `materia.sim.blueprint.ui`.
 */
class BlueprintAssemblyController {
  @:borrowed public static function resourcesOf(session:DocumentSessionSurface):Null<BlueprintSessionResources>
    return session.extensions.get(BlueprintSessionResources.DOC_KEY);

  public static function simModelOf(session:DocumentSessionSurface):Null<AssemblySimModel>
    return session.extensions.get(BlueprintSessionResources.DOC_KEY)?.simModel;

  @:borrowed public static function geometryCacheOf(session:DocumentSessionSurface):Null<BlueprintGeometryCache>
    return session.extensions.get(BlueprintSessionResources.DOC_KEY)?.geometryCache;

  public static function setAssetStore(session:DocumentSessionSurface, value:Null<AssetStore>):Void {
    final resources = session.extensions.get(BlueprintSessionResources.DOC_KEY);
    if (resources != null) {
      resources.setAssetStore(value);
      return;
    }
    value?.close();
  }

  public static function openBlueprintAssembly(host:BlueprintOpenHost, absolute:Null<String>, source:String,
      ?projectPath:String):Void {
    final built = switch buildBlueprintRegistry(BlueprintCatalogSlots.of(host.session), absolute,
      projectPath, source) {
        case Ok(v): v;
        case Err(reason): throw Exception(reason);
      };
    // Edits go into the history of the document this opens, not of the one it replaces.
    final document = host.createBlueprintDocument();
    final bpSession = BlueprintAssemblySession(null, null, document.history, host.blueprintCache());
    final resources = BlueprintSessionResources();
    final geomCache = BlueprintGeometryCache();
    var handedOff = false;
    try {
      if (bpSession.open(source, built.registry, built.assetStore) is Err(reason)) {
        throw Exception(reason);
      }
      if (absolute != null) bpSession.attachPath(absolute, projectPath == null ? null : [projectPath]);
      resources.sceneRevision = host.session.generation + 1;
      final prepared = BlueprintSimulationBridge.prepare(bpSession, resources.sceneRevision, geomCache);
      final target = host.installBlueprintScene({
        document: document,
        records: prepared.records,
        meshes: prepared.meshes,
        absolute: absolute
      });
      handedOff = true;
      resources.setAssetStore(built.assetStore);
      resources.geometryCache = geomCache;
      resources.simModel = prepared.simModel;
      resources.syncedRevision = bpSession.revision;
      resources.syncedParameterPreviewRevision = bpSession.parameterPreviewRevision;
      host.session.extensions.set(BlueprintAssemblySession.DOC_KEY, bpSession);
      host.session.extensions.set(BlueprintSessionResources.DOC_KEY, resources);
      _ = bpSession.bindViewportTools(target);
      // After the session is set, which is what makes the host name the occurrences as blueprint objects.
      applyAssembly(host, prepared);
      bpSession.onChanged = () -> syncBlueprintScene(host, bpSession, target);
      bpSession.onIntegrityOverlayChanged = () -> {
        if (host.session.extensions.get(BlueprintAssemblySession.DOC_KEY) == bpSession && !bpSession.closed) {
          BlueprintScene.applySessionHighlights(target, bpSession);
        }
      };
    } catch (error:Exception) {
      if (!handedOff) {
        built.assetStore.close();
        geomCache.clear();
        resources.dispose();
        bpSession.close();
      } else {
        resources.dispose();
        bpSession.close();
      }
      throw error;
    }
  }

  public static function syncBlueprintScene(host:BlueprintOpenHost, bpSession:BlueprintAssemblySession,
      target:SceneEditSurface):Void {
    if (host.session.extensions.get(BlueprintAssemblySession.DOC_KEY) != bpSession || bpSession.closed) return;
    final resources = host.session.extensions.get(BlueprintSessionResources.DOC_KEY);
    if (resources == null) return;
    final geomCache = resources.geometryCache;

    // Fast path for live kinematic joint preview (`setJointPreview` / `resetJointsToHome`):
    // geometry and topology are unchanged, so update occurrence transforms in-place without
    // rebuilding meshes or recompiling `AssemblyArticulationCompiler`.
    if (!bpSession.fastPreviewActive && bpSession.revision == resources.syncedRevision
      && bpSession.parameterPreviewRevision == resources.syncedParameterPreviewRevision
      && tryApplyJointPreviewTransforms(host, bpSession, target)) {
      geomCache?.recordPoseOnlySync();
      BlueprintScene.applySessionHighlights(target, bpSession);
      return;
    }

    final livePreview = bpSession.fastPreviewActive;
    final prepared = BlueprintSimulationBridge.prepare(bpSession, ++resources.sceneRevision, geomCache,
      livePreview);
    copyVisibility(target, prepared.records);
    target.replaceGeneratedGeometry(prepared.records, prepared.meshes);
    resources.syncedRevision = bpSession.revision;
    resources.syncedParameterPreviewRevision = bpSession.parameterPreviewRevision;
    if (!livePreview) {
      resources.simModel = prepared.simModel;
      applyAssembly(host, prepared);
    }
    BlueprintScene.applySessionHighlights(target, bpSession);
  }

  /** Keeps what the user hid in `scene` hidden in the records that replace it. */
  static function copyVisibility(scene:SceneEditSurface, records:Array<SceneObjectData>):Void {
    for (record in records) {
      final previous = scene.sceneObject(record.id);
      if (previous != null) {
        record.visible = previous.visible;
        record.hiddenBy = previous.hiddenBy.copy();
      }
    }
  }

  /** Gives the host the kinematic assembly of a prepared scene, or none when the blueprint has no such assembly. */
  static function applyAssembly(host:BlueprintOpenHost,
      prepared:BlueprintSimulationBridge.PreparedBlueprintScene):Void {
    final definition = prepared.assemblyDefinition;
    final physical = prepared.physical;
    if (definition != null && physical != null) {
      host.applyBlueprintAssembly(definition, AssemblyState(definition, prepared.assemblyState),
        prepared.localCentersByDefinition, prepared.metresPerUnit, physical);
    } else {
      host.applyBlueprintAssembly(null, null, null, prepared.metresPerUnit, null);
    }
  }

  static function tryApplyJointPreviewTransforms(host:BlueprintOpenHost, bpSession:BlueprintAssemblySession,
      target:SceneEditSurface):Bool {
    final assembly = bpSession.assembly;
    final centers = host.assemblyLocalCenters();
    if (assembly == null || centers == null || assembly.resolved.length == 0) return false;
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final transforms:Array<{id:String, x:Float, y:Float, z:Float, rotation:Array<Float>}> = [];
    for (occ in assembly.resolved) {
      if (bpSession.compiled(occ.id) == null) continue;
      final sceneId = BlueprintScene.objectId(occ.id);
      final center = centers.get(occ.id);
      if (center == null || center.length != 3 || target.sceneObject(sceneId) == null) return false;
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

  public static function retryBlueprintRegistry(host:BlueprintOpenHost):Result<EvaluatedAssembly, String> {
    final bp = host.session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    if (bp == null) return Err("No open blueprint assembly");
    final built = try buildBlueprintRegistry(BlueprintCatalogSlots.of(host.session), host.session.path,
      host.openProjectPath(), bp.source);
    final res = bp.retryWithRegistry(built.registry, built.assetStore);
    if (res.isOk()) setAssetStore(host.session, built.assetStore)
    else built.assetStore.close();
    return res;
  }

  public static function selectedBlueprintTarget(session:DocumentSessionSurface):Null<String> {
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    if (bp == null) return null;
    return BlueprintScene.targetId(bp, session.sceneSurface.selectedId);
  }

  public static function inspectSelected(session:DocumentSessionSurface):Null<Result<Array<AssemblyParameterState>, String>> {
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    final target = selectedBlueprintTarget(session);
    return (bp == null || target == null) ? null : bp.inspect(target);
  }

  public static function buildBlueprintRegistry(catalog:ExtensionCatalog, absolute:Null<String>,
      projectPath:Null<String>,
      ?assemblySource:String):Result<{
        registry:ComponentRegistry,
        assetStore:AssetStore
      }, String> {
    final registry = ComponentRegistry(CadPartFormatProvider());
    _ = try catalog.registerBlueprints(registry);
    final projectDir = projectPath == null ? null : Path.of(projectPath).parent()?.toString();
    final assemblyDir = absolute == null ? null : Path.of(absolute).parent()?.toString();
    final scanDir = projectDir ?? assemblyDir;
    if (scanDir != null) {
      _ = try ComponentProjectDiscovery.registerProjectContext(registry, scanDir, assemblySource, absolute);
    }
    return Ok({registry: registry, assetStore: blueprintAssetStore(scanDir, assemblyDir)});
  }

  static function blueprintAssetStore(baseDir:Null<String>, assemblyDir:Null<String>):AssetStore {
    final dirs:Array<String> = [];
    if (baseDir != null) dirs.push(baseDir);
    if (assemblyDir != null && assemblyDir != baseDir) dirs.push(assemblyDir);
    return AssetStore.fromDirectories(dirs, true);
  }
}

package app;

import app.BlueprintSimulationBridge.BlueprintGeometryCache;
import cadkit.modeling.AssemblyState;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;

/**
 * Blueprint assembly session lifecycle, registry/asset setup, and live 3D scene projection
 * extracted from `ProjectDocumentSession`.
 */
class ProjectBlueprintController {
  public static function openBlueprintAssembly(session:ProjectDocumentSession, absolute:Null<String>, source:String,
      ?owner:DesignProject):Void {
    final built = switch buildBlueprintRegistry(absolute, owner, source) {
      case Ok(v): v;
      case Err(reason): throw new Exception(reason);
    };
    final ownerDoc = ProjectDocumentSession.createDocument();
    final bpSession = new BlueprintAssemblySession(null, null, ownerDoc.history);
    var next:Null<EditorScene> = null;
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      if (bpSession.open(source, built.registry, built.resolver) is Err(reason)) {
        throw new Exception(reason);
      }
      if (absolute != null) bpSession.attachPath(absolute, owner == null ? null : [owner.path]);
      session.blueprintSceneRevision = session.generation + 1;
      final geomCache = new BlueprintGeometryCache();
      final prepared = BlueprintSimulationBridge.prepare(bpSession, session.blueprintSceneRevision, geomCache);
      next = new EditorScene(prepared.records, ownerDoc, null, prepared.meshes, viewOnly: true);
      next.prepareCadDetails();
      nextSensors = new SensorConfiguration(null, ownerDoc);
      handedOff = true;
      session.replace(next, nextSensors, absolute, null, ownerDoc);
      session.setBlueprintAssembly(bpSession);
      session.setBlueprintGeometryCache(geomCache);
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
        if (next != null) next.dispose();
        if (nextSensors != null) nextSensors.dispose();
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
        new AssemblyState(definition, prepared.assemblyState), prepared.localCentersByDefinition,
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
    final prepared = BlueprintSimulationBridge.prepare(bpSession, ++session.blueprintSceneRevision,
      session.blueprintGeometryCache);
    for (record in prepared.records) {
      final previous = target.object(record.id);
      if (previous != null) {
        record.visible = previous.visible;
        record.hiddenBy = previous.hiddenBy.copy();
      }
    }
    target.replaceGeneratedGeometry(prepared.records, prepared.meshes);
    installBlueprintAssembly(session, prepared, target);
    BlueprintScene.applyIntegrityHighlights(target, bpSession.integrityOverlay);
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
        resolver:String->Result<String, String>
      }, String> {
    final registry = new ComponentRegistry();
    _ = try BlueprintAssemblySession.registerBuiltinBlueprints(registry);
    final projectDir = owner == null ? null : std.fs.Path.of(owner.path).parent()?.toString();
    final assemblyDir = absolute == null ? null : std.fs.Path.of(absolute).parent()?.toString();
    final scanDir = projectDir ?? assemblyDir;
    if (scanDir != null) {
      _ = try BlueprintAssemblySession.registerProjectTree(registry, scanDir, absolute);
      if (assemblySource != null) {
        _ = try BlueprintAssemblySession.registerReferencedSiblings(registry, scanDir, assemblySource);
      }
    }
    return Ok({registry: registry, resolver: blueprintAssetResolver(scanDir, assemblyDir)});
  }

  static function blueprintAssetResolver(baseDir:Null<String>,
      assemblyDir:Null<String>):String->Result<String, String> {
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

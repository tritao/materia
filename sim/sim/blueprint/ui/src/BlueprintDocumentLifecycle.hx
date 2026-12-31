package materia.sim.blueprint.ui;

import app.core.project.SceneFileDialogs;
import app.core.workbench.DocumentLifecycleContributor;
import app.core.workbench.DocumentLifecycleContributor.DocumentLifecycleSession;
import app.core.workbench.DocumentLifecycleContributor.ExternalChanges;
import app.core.workbench.DocumentLifecycleContributor.OpenDocument;
import app.core.workbench.DocumentLifecycleContributor.VariantDocumentSpec;
import app.core.workbench.Workbench.WorkbenchContext;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHosts;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;

/** Saving and reloading `.assembly.hxon` documents, and attaching the overlay documents of design variants. */
class BlueprintDocumentLifecycle implements DocumentLifecycleContributor {
  public function new() {}

  public function openDocument(session:DocumentLifecycleSession):Null<OpenDocument> {
    final assembly = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    return assembly == null ? null : OpenAssemblyDocument(session, assembly);
  }

  public function attachVariantDocuments(session:DocumentLifecycleSession, documents:Array<VariantDocumentSpec>):Void
    ProjectSessionVariants.attachOverlayDocuments(session, SessionContributors(session),
      [for (document in documents) {path: document.path, kind: document.kind}]);
}

private class OpenAssemblyDocument implements OpenDocument {
  public function new(final session:DocumentLifecycleSession, final assembly:BlueprintAssemblySession) {}

  public function source():String return assembly.source;
  public function hasUnsavedChanges():Bool return assembly.isDirty;
  public function detachPath():Void assembly.attachPath(null);

  public function save(destination:String, write:(String) -> Void):Void {
    checkExtension(destination);
    // First, since the assembly can refer to ports that were added to its parts.
    if (assembly.savePartEdits() is Err(reason)) throw Exception(reason);
    write(assembly.source);
    assembly.markSaved(destination);
  }

  public function resolvedSource(destination:String):String {
    checkExtension(destination);
    return assembly.source;
  }

  function checkExtension(destination:String):Void {
    if (!destination.endsWith(".assembly.hxon") && !destination.endsWith(".hxon"))
      throw "Save a blueprint assembly with the .assembly.hxon extension";
  }

  public function assemblySceneId(occurrenceId:String):String return BlueprintScene.objectId(occurrenceId);

  public function assemblyOccurrenceId(sceneId:String):Null<String>
    return sceneId.startsWith(BlueprintScene.OBJECT_PREFIX) ? sceneId.removePrefix(BlueprintScene.OBJECT_PREFIX) : null;

  public function workbenchContext(files:Null<SceneFileDialogs>):Null<WorkbenchContext>
    return WorkbenchContext(Assembly, session.sceneSurface, null, files);

  public function watchedDirectories(path:String):Array<String> {
    final projectPath = session.designProjectPath();
    final projectDir = projectPath == null ? null : std.fs.Path.of(projectPath).parent()?.toString();
    final scanDir = projectDir ?? std.fs.Path.of(path).parent()?.toString();
    if (scanDir == null) return [];
    final result:Array<String> = [scanDir];
    for (sibling in BlueprintAssemblySession.referencedSiblingDirs(scanDir, assembly.source)) {
      if (!result.contains(sibling)) result.push(sibling);
    }
    return result;
  }

  public function reloadFromDisk(path:String):Bool {
    final diskText = switch std.fs.Files.readText(path) {
      case Ok(content): content;
      case Err(_): return false;
    };
    if (!reload(path, diskText)) return false;
    session.markSaved();
    session.reportExternalChange(null);
    return true;
  }

  /** Rebuilds the assembly from `diskText`, keeping the current one when it does not build. */
  function reload(path:String, diskText:String):Bool {
    final built = switch BlueprintAssemblyController.buildBlueprintRegistry(BlueprintCatalogSlots.of(session), path,
      session.designProjectPath(), diskText) {
        case Ok(found): found;
        case Err(_): return false;
      };
    if (assembly.reloadExternal(diskText, built.registry, built.assetStore).isOk()) {
      BlueprintAssemblyController.setAssetStore(session, built.assetStore);
      return true;
    }
    built.assetStore.close();
    return false;
  }

  public function applyExternalChanges(changes:ExternalChanges):Bool {
    final lockPath = assembly.lockfilePath;
    var updated = false;
    if (changes.mayHaveChanged(lockPath) && lockPath != null && !assembly.isLockfileDirty) {
      switch std.fs.Files.readText(lockPath) {
        case Ok(content) if (content != assembly.lockfileSource):
          assembly.attachLockfile(content, lockPath, true);
          updated = true;
        default:
      }
    }
    if (changes.rootChanged()) {
      switch std.fs.Files.readText(changes.path) {
        case Ok(diskText) if (diskText != assembly.source):
          if (!session.isDirty()) {
            if (reload(changes.path, diskText)) {
              session.reportExternalChange(null);
              return true;
            }
          } else {
            final notice = changes.keptLocalNotice();
            if (session.externalChangeNotice != notice) {
              session.reportExternalChange(notice);
              updated = true;
            }
          }
        default:
      }
    }
    if (changes.dependencyChanged(lockPath)) {
      final host = BlueprintOpenHosts.of(session);
      if (host != null && BlueprintAssemblyController.retryBlueprintRegistry(host).isOk()) updated = true;
    }
    return updated;
  }

  public function defaultSaveFilename():Null<String> return "Untitled.assembly.hxon";
}

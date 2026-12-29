package materia.bim.ui;

import app.core.project.SceneFileDialogs;
import app.core.workbench.DocumentLifecycleContributor;
import app.core.workbench.DocumentLifecycleContributor.DocumentLifecycleSession;
import app.core.workbench.DocumentLifecycleContributor.ExternalChanges;
import app.core.workbench.DocumentLifecycleContributor.OpenDocument;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchRegistry;
import materia.project.authoring.BlueprintLockfileController;

/** Saving, reloading, and creating building and site documents. */
class BimDocumentLifecycle implements DocumentLifecycleContributor {
  public function new() {}

  public function openDocument(session:DocumentLifecycleSession):Null<OpenDocument> {
    final building = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (building != null) return OpenBuildingDocument(session, building);
    final site = session.extensions.get(SiteSession.DOC_KEY);
    return site == null ? null : OpenSiteDocument(session, site);
  }

  public function documentTemplate(kind:String, name:Null<String>):Null<String>
    return kind == "building" && name != null ? BimDocumentOpeners.buildingTemplate(name) : null;

  public function onDocumentCreated(session:DocumentLifecycleSession, kind:String):Void {
    if (kind != "building") return;
    // A new building starts with the basic tools; the ribbon's All tools button shows the rest.
    final created = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (created != null) created.simpleMode = true;
  }
}

private class DesignDestination {
  public static function check(destination:String, kind:String):Void {
    if (!destination.endsWith(".hxon") || destination.endsWith(".part.hxon") || destination.endsWith(".project.hxon"))
      throw 'Choose a $kind .hxon file';
  }
}

private class OpenBuildingDocument implements OpenDocument {
  public function new(final session:DocumentLifecycleSession, final building:ArchitectureSession) {}

  public function source():String return building.accepted;
  public function draft():Null<String> return building.draft;
  public function restoreDraft(draft:String):Void building.input(draft);
  public function hasUnsavedChanges():Bool return building.draft != building.accepted;

  public function save(destination:String, write:(String) -> Void):Void write(resolvedSource(destination));

  public function resolvedSource(destination:String):String {
    DesignDestination.check(destination, "building");
    building.submit();
    if (building.draft != building.accepted) throw building.message;
    return building.accepted;
  }

  public function workbenchContext(files:Null<SceneFileDialogs>):Null<WorkbenchContext>
    return building.workbenchContext(files);
  public function workbenches():Null<WorkbenchRegistry> return building.workbenches;
  public function owner():Null<WorkbenchDocumentOwner> return building;

  public function watchedDirectories(path:String):Array<String> {
    final files = [path];
    for (layer in session.variant?.layers ?? []) files.push(layer.path);
    for (imported in building.importedFilePaths()) files.push(imported);
    return ExternalChanges.directoriesOf(files);
  }

  public function reloadFromDisk(path:String):Bool {
    final next = read(path);
    if (next == null || !accept(path, next)) return false;
    _ = session.syncFileWatch();
    return true;
  }

  /** The design as the files on disk make it now, or null when they cannot be read. */
  function read(path:String):Null<{variant:Null<std.document.DocumentVariant>, source:String}> {
    final variant = switch session.readVariant(path) {
      case Ok(found): found;
      case Err(_): return null;
    };
    if (variant != null) return {variant: variant, source: variant.source};
    return switch std.fs.Files.readText(path) {
      case Ok(content): {variant: null, source: content};
      case Err(_): null;
    };
  }

  function accept(path:String, next:{variant:Null<std.document.DocumentVariant>, source:String}):Bool {
    final variant = next.variant;
    final importBase = variant != null && variant.layers.length > 0 ? variant.layers[0].path : path;
    if (building.reloadExternal(next.source, importBase).isErr()) return false;
    session.adoptVariant(variant);
    session.adoptSavedSource(variant == null ? next.source : null);
    session.markSaved();
    session.reportExternalChange(null);
    return true;
  }

  public function applyExternalChanges(changes:ExternalChanges):Bool {
    final path = changes.path;
    final lockChanged = changes.mayHaveChanged(BlueprintLockfileController.siblingLockfilePath(path));
    var relevant = changes.rootChanged();
    for (layer in session.variant?.layers ?? []) {
      if (changes.touches(layer.path)) relevant = true;
    }
    if (building.importedFilePaths().any(imported -> changes.touches(imported))) relevant = true;
    if (!relevant) return lockChanged && refreshReport(path);

    final next = read(path);
    if (next == null) return false;
    if (next.source == building.accepted && !building.hasExternalImportChanges())
      return lockChanged && refreshReport(path);

    if (session.isDirty() || building.hasUnappliedDraft()) {
      final notice = changes.keptLocalNotice();
      if (session.externalChangeNotice != notice) {
        session.reportExternalChange(notice);
        return true;
      }
      return false;
    }
    return accept(path, next);
  }

  function refreshReport(path:String):Bool {
    if (!building.buildingState.hasBuildingReport) return false;
    building.buildingState.refreshFromPlan(building.plan, path);
    return true;
  }

  public function saveDialogTitle():Null<String> return "Save building";
  public function defaultSaveFilename():Null<String> return "Untitled.hxon";

  public function draftSaveProblem():Null<String> {
    if (building.draft == building.accepted) return null;
    return switch building.resolveDraft() {
      case Err(problem): problem;
      // Text that parses can still have failed to build. Restored text only waits for Apply, which saving does.
      case Ok(_): building.restored || building.draftError == "" ? null : building.draftError;
    };
  }

  public function saveLastValid(write:() -> Void):Void {
    if (building.draft == building.accepted) {
      write();
      return;
    }
    final undone = building.revertDraft();
    var failure:Null<Exception> = null;
    try write() catch (error:Exception) failure = error;
    _ = undone ? session.document.redo() : session.document.undo();
    if (failure != null) throw failure;
  }
}

private class OpenSiteDocument implements OpenDocument {
  public function new(final session:DocumentLifecycleSession, final site:SiteSession) {}

  public function source():String return site.source;

  public function save(destination:String, write:(String) -> Void):Void {
    DesignDestination.check(destination, "site");
    write(site.source);
  }

  public function watchedDirectories(path:String):Array<String> {
    final files = [path];
    for (building in site.referencedBuildingPaths) files.push(building);
    return ExternalChanges.directoriesOf(files);
  }

  public function reloadFromDisk(path:String):Bool {
    if (!reload(path)) return false;
    _ = session.syncFileWatch();
    return true;
  }

  function reload(path:String):Bool {
    final diskText = switch std.fs.Files.readText(path) {
      case Ok(content): content;
      case Err(_): return false;
    };
    return switch site.reloadExternal(diskText, path) {
      case Ok(prepared):
        session.sceneSurface.replaceGeneratedGeometry(prepared.records, prepared.meshes);
        session.adoptSavedSource(diskText);
        session.markSaved();
        session.reportExternalChange(null);
        true;
      case Err(_):
        false;
    };
  }

  public function applyExternalChanges(changes:ExternalChanges):Bool {
    final relevant = changes.rootChanged() || site.referencedBuildingPaths.any(building -> changes.touches(building));
    if (!relevant || !site.hasExternalDiskChanges(changes.path)) return false;
    if (!session.isDirty()) return reload(changes.path);
    final notice = changes.keptLocalNotice();
    if (session.externalChangeNotice != notice) {
      session.reportExternalChange(notice);
      return true;
    }
    return false;
  }
}

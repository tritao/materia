package materia.cad.ui;

import app.core.workbench.DocumentLifecycleContributor;
import app.core.workbench.DocumentLifecycleContributor.DocumentLifecycleSession;
import app.core.workbench.DocumentLifecycleContributor.ExternalChanges;
import app.core.workbench.DocumentLifecycleContributor.OpenDocument;
import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;

/** Saving, reloading, and creating `.part.hxon` documents. */
class CadDocumentLifecycle implements DocumentLifecycleContributor {
  public function new() {}

  public function openDocument(session:DocumentLifecycleSession):Null<OpenDocument> {
    final part = CadSceneSurfaces.of(session.sceneSurface)?.activePart();
    return part == null ? null : OpenPartDocument(session, part);
  }

  public function documentTemplate(kind:String, _name:Null<String>):Null<String>
    return kind == "part" ? HxonPartProject.EMPTY_SOURCE : null;

  public function onDocumentCreated(session:DocumentLifecycleSession, kind:String):Void {
    // A new part opens with its first sketch ready for drawing.
    if (kind == "part") CadSceneSurfaces.of(session.sceneSurface)?.activePart()?.beginProfile("XY");
  }
}

private class OpenPartDocument implements OpenDocument {
  public function new(final session:DocumentLifecycleSession, final part:HxonPartProject) {}

  public function source():String return part.current.source;
  public function isPart():Bool return true;

  public function save(destination:String, write:(String) -> Void):Void {
    checkSavable(destination);
    // A draft that changed nothing has nothing to lose.
    if (part.editingFeature) part.cancelFeature();
    write(part.current.source);
  }

  public function resolvedSource(destination:String):String {
    checkSavable(destination);
    return part.current.source;
  }

  function checkSavable(destination:String):Void {
    if (!destination.endsWith(".part.hxon")) throw "Save a part with the .part.hxon extension";
    if (part.recovering) throw Exception("Repair the unresolved references and apply the rebuilt part before saving");
    if (part.hasDraftChanges) throw Exception("Apply or cancel feature edits before saving");
  }

  public function watchedDirectories(path:String):Array<String> {
    final files = [path];
    for (layer in session.variant?.layers ?? []) files.push(layer.path);
    return ExternalChanges.directoriesOf(files);
  }

  public function reloadFromDisk(path:String):Bool {
    session.open(path);
    session.reportExternalChange(null);
    return true;
  }

  public function applyExternalChanges(changes:ExternalChanges):Bool {
    if (!changes.rootChanged()) return false;
    switch std.fs.Files.readText(changes.path) {
      case Ok(diskText) if (diskText != part.current.source):
        if (!session.isDirty()) {
          try {
            session.open(changes.path);
            session.reportExternalChange(null);
            return true;
          } catch (_:Exception) {
            return false;
          }
        }
        final notice = changes.keptLocalNotice();
        if (session.externalChangeNotice != notice) {
          session.reportExternalChange(notice);
          return true;
        }
      default:
    }
    return false;
  }

  public function saveDialogTitle():Null<String> return "Save part";
  public function defaultSaveFilename():Null<String> return "Untitled.part.hxon";
}

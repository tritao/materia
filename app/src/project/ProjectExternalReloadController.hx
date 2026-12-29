package app.project;

import app.core.workbench.DocumentLifecycleContributor.ExternalChanges;
import materia.project.scene.HxonFileWatcher;
/**
 * External `.hxon` OS file-watcher management and disk hot-reload orchestration extracted from
 * `ProjectDocumentSession`.
 */
class ProjectExternalReloadController {
  public static function startFileWatch(session:ProjectDocumentSession, ?onWake:() -> Void):Bool {
    if (session.fileWatcher == null) session.fileWatcher = HxonFileWatcher(onWake);
    return session.fileWatcher.watch(watchedHxonDirectories(session));
  }

  public static function syncFileWatch(session:ProjectDocumentSession):Bool {
    final active = session.fileWatcher;
    return active?.watch(watchedHxonDirectories(session)) ?? false;
  }

  public static function pollFileWatch(session:ProjectDocumentSession):Bool {
    final active = session.fileWatcher;
    if (active == null || !active.isWatching()) return false;
    final pending = active.takePending();
    if (pending.paths.length == 0 && !pending.rescan) return false;
    final changed = applyExternalHxonChanges(session, pending.paths, pending.rescan);
    if (changed) _ = syncFileWatch(session);
    return changed;
  }

  public static function watchedHxonDirectories(session:ProjectDocumentSession):Array<String> {
    final currentPath = session.path;
    if (currentPath == null || !currentPath.endsWith(".hxon")) return [];
    return session.openDocument()?.watchedDirectories(currentPath) ?? [];
  }

  public static function reloadFromDisk(session:ProjectDocumentSession):Bool {
    final currentPath = session.path;
    if (currentPath == null || !currentPath.endsWith(".hxon")) return false;
    return session.openDocument()?.reloadFromDisk(currentPath) ?? false;
  }

  public static function applyExternalHxonChanges(session:ProjectDocumentSession, changedPaths:Array<String>,
      rescan:Bool = false):Bool {
    final currentPath = session.path;
    if (currentPath == null || !currentPath.endsWith(".hxon")) return false;
    if (!rescan && changedPaths.length == 0) return false;
    return session.openDocument()?.applyExternalChanges(ExternalChanges(currentPath, changedPaths, rescan)) ?? false;
  }
}

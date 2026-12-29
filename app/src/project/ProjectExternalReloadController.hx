package app.project;

import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.SiteSession;
import materia.project.scene.HxonFileWatcher;
import materia.sim.blueprint.ui.BlueprintAssemblyController;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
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
    final dirs:Array<String> = [];
    function addParent(filePath:String):Void {
      final parent = std.fs.Path.of(filePath).parent()?.toString();
      if (parent != null && parent != "" && !dirs.contains(parent)) dirs.push(parent);
    }
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    if (bp != null) {
      final project = session.designProject;
      final projectDir = project == null ? null : std.fs.Path.of(project.path).parent()?.toString();
      final assemblyDir = std.fs.Path.of(currentPath).parent()?.toString();
      final scanDir = projectDir ?? assemblyDir;
      if (scanDir != null) {
        dirs.push(scanDir);
        for (sibling in BlueprintAssemblySession.referencedSiblingDirs(scanDir, bp.source)) {
          if (!dirs.contains(sibling)) dirs.push(sibling);
        }
      }
      return dirs;
    }
    final openSite = session.extensions.get(SiteSession.DOC_KEY);
    if (openSite != null) {
      addParent(currentPath);
      for (dep in openSite.referencedBuildingPaths) addParent(dep);
      return dirs;
    }
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing != null) {
      addParent(currentPath);
      final layers = session.variant;
      if (layers != null) {
        for (layer in layers.layers) addParent(layer.path);
      }
      for (imp in editing.importedFilePaths()) addParent(imp);
      return dirs;
    }
    if (session.scene.cad.part != null) {
      addParent(currentPath);
      final layers = session.variant;
      if (layers != null) {
        for (layer in layers.layers) addParent(layer.path);
      }
    }
    return dirs;
  }

  public static function reloadFromDisk(session:ProjectDocumentSession):Bool {
    final currentPath = session.path;
    if (currentPath == null || !currentPath.endsWith(".hxon")) return false;
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    if (bp != null) {
      final diskText = switch std.fs.Files.readText(currentPath) {
        case Ok(content): content;
        case Err(_): return false;
      };
      final built = switch BlueprintAssemblyController.buildBlueprintRegistry(currentPath,
        session.designProject?.path, diskText) {
          case Ok(v): v;
          case Err(_): return false;
        };
      if (bp.reloadExternal(diskText, built.registry, built.assetStore).isOk()) {
        BlueprintAssemblyController.setAssetStore(session, built.assetStore);
        session.document.markSaved();
        session.scene.cad.markSaved();
        session.setExternalChangeNotice(null);
        return true;
      }
      built.assetStore.close();
      return false;
    }
    final openSite = session.extensions.get(SiteSession.DOC_KEY);
    if (openSite != null) {
      final diskText = switch std.fs.Files.readText(currentPath) {
        case Ok(content): content;
        case Err(_): return false;
      };
      switch openSite.reloadExternal(diskText, currentPath) {
        case Ok(prepared):
          session.scene.replaceGeneratedGeometry(prepared.records, prepared.meshes);
          session.savedSource = diskText;
          session.document.markSaved();
          session.scene.cad.markSaved();
          session.setExternalChangeNotice(null);
          _ = syncFileWatch(session);
          return true;
        case Err(_):
          return false;
      }
    }
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing != null) {
      if (reloadBuildingFromDisk(session, editing, currentPath)) {
        _ = syncFileWatch(session);
        return true;
      }
      return false;
    }
    if (session.scene.cad.part != null) {
      session.open(currentPath);
      session.setExternalChangeNotice(null);
      return true;
    }
    return false;
  }

  static function reloadBuildingFromDisk(session:ProjectDocumentSession, editing:ArchitectureSession,
      currentPath:String):Bool {
    final nextVariant = switch ProjectDocumentSession.loadVariantSafe(currentPath) {
      case Ok(v): v;
      case Err(_): return false;
    };
    final nextSource = if (nextVariant != null) nextVariant.source else switch std.fs.Files.readText(currentPath) {
      case Ok(content): content;
      case Err(_): return false;
    };
    final nextImportBase = nextVariant != null && nextVariant.layers.length > 0 ? nextVariant.layers[0].path
      : currentPath;
    if (editing.reloadExternal(nextSource, nextImportBase).isErr()) return false;
    session.setVariant(nextVariant);
    session.savedSource = nextVariant == null ? nextSource : null;
    session.document.markSaved();
    session.scene.cad.markSaved();
    session.setExternalChangeNotice(null);
    return true;
  }

  public static function applyExternalHxonChanges(session:ProjectDocumentSession, changedPaths:Array<String>,
      rescan:Bool = false):Bool {
    final currentPath = session.path;
    if (currentPath == null || !currentPath.endsWith(".hxon")) return false;
    if (!rescan && changedPaths.length == 0) return false;

    final rootCanonical = canonicalPathOrRaw(currentPath);
    var rootChanged = rescan;
    var dependencyChanged = rescan;
    var lockChanged = rescan;
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
    final lockPath = if (bp != null) bp.lockfilePath
      else if (session.extensions.get(ArchitectureSession.DOC_KEY) != null)
      BlueprintAssemblySession.siblingLockfilePath(currentPath) else null;
    final lockCanonical = lockPath == null ? null : canonicalPathOrRaw(lockPath);
    final canonicalChanges:Array<String> = [];

    for (changed in changedPaths) {
      final canon = canonicalPathOrRaw(changed);
      canonicalChanges.push(canon);
      if (canon == rootCanonical) rootChanged = true;
      else if (lockCanonical != null && canon == lockCanonical) lockChanged = true;
      else dependencyChanged = true;
    }

    if (bp != null) {
      var updated = false;
      if (lockChanged && lockPath != null && !bp.isLockfileDirty) {
        switch std.fs.Files.readText(lockPath) {
          case Ok(content) if (content != bp.lockfileSource):
            bp.attachLockfile(content, lockPath, true);
            updated = true;
          default:
        }
      }
      if (rootChanged) {
        switch std.fs.Files.readText(currentPath) {
          case Ok(diskText) if (diskText != bp.source):
            if (!session.isDirty()) {
              if (BlueprintAssemblyController.buildBlueprintRegistry(currentPath, session.designProject?.path,
                diskText) is Ok(built)) {
                if (bp.reloadExternal(diskText, built.registry, built.assetStore).isOk()) {
                  BlueprintAssemblyController.setAssetStore(session, built.assetStore);
                  session.setExternalChangeNotice(null);
                  return true;
                }
                built.assetStore.close();
              }
            } else {
              final notice = 'External edit in ${std.fs.Path.of(currentPath).name()} (unsaved local changes preserved)';
              if (session.externalChangeNotice != notice) {
                session.setExternalChangeNotice(notice);
                updated = true;
              }
            }
          default:
        }
      }
      if (dependencyChanged) {
        if (BlueprintAssemblyController.retryBlueprintRegistry(session.surfaces.blueprint).isOk()) updated = true;
      }
      return updated;
    }

    final openSite = session.extensions.get(SiteSession.DOC_KEY);
    if (openSite != null) {
      var relevant = rootChanged;
      if (!relevant) {
        for (dep in openSite.referencedBuildingPaths) {
          if (canonicalChanges.contains(canonicalPathOrRaw(dep))) {
            relevant = true;
            break;
          }
        }
      }
      if (!relevant || !openSite.hasExternalDiskChanges(currentPath)) return false;
      if (session.isDirty()) {
        final notice = 'External edit in ${std.fs.Path.of(currentPath).name()} (unsaved local changes preserved)';
        if (session.externalChangeNotice != notice) {
          session.setExternalChangeNotice(notice);
          return true;
        }
        return false;
      }
      final diskText = switch std.fs.Files.readText(currentPath) {
        case Ok(content): content;
        case Err(_): return false;
      };
      return switch openSite.reloadExternal(diskText, currentPath) {
        case Ok(prepared):
          session.scene.replaceGeneratedGeometry(prepared.records, prepared.meshes);
          session.savedSource = diskText;
          session.document.markSaved();
          session.scene.cad.markSaved();
          session.setExternalChangeNotice(null);
          true;
        case Err(_):
          false;
      };
    }

    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing != null) {
      var relevant = rootChanged;
      final layers = session.variant;
      if (!relevant && layers != null) {
        for (layer in layers.layers) {
          if (canonicalChanges.contains(canonicalPathOrRaw(layer.path))) {
            relevant = true;
            break;
          }
        }
      }
      if (!relevant) {
        for (imp in editing.importedFilePaths()) {
          if (canonicalChanges.contains(canonicalPathOrRaw(imp))) {
            relevant = true;
            break;
          }
        }
      }
      if (!relevant) {
        if (lockChanged && editing.buildingState.hasBuildingReport) {
          editing.buildingState.refreshFromPlan(editing.plan, currentPath);
          return true;
        }
        return false;
      }

      final nextVariant = switch ProjectDocumentSession.loadVariantSafe(currentPath) {
        case Ok(v): v;
        case Err(_): return false;
      };
      final nextSource = if (nextVariant != null) nextVariant.source else switch std.fs.Files.readText(currentPath) {
        case Ok(content): content;
        case Err(_): return false;
      };
      final sourceChanged = nextSource != editing.accepted;
      final importsChanged = editing.hasExternalImportChanges();
      if (!sourceChanged && !importsChanged) {
        if (lockChanged && editing.buildingState.hasBuildingReport) {
          editing.buildingState.refreshFromPlan(editing.plan, currentPath);
          return true;
        }
        return false;
      }

      if (session.isDirty() || editing.hasUnappliedDraft()) {
        final notice = 'External edit in ${std.fs.Path.of(currentPath).name()} (unsaved local changes preserved)';
        if (session.externalChangeNotice != notice) {
          session.setExternalChangeNotice(notice);
          return true;
        }
        return false;
      }

      final nextImportBase = nextVariant != null && nextVariant.layers.length > 0 ? nextVariant.layers[0].path
        : currentPath;
      if (editing.reloadExternal(nextSource, nextImportBase).isOk()) {
        session.setVariant(nextVariant);
        session.savedSource = nextVariant == null ? nextSource : null;
        session.document.markSaved();
        session.scene.cad.markSaved();
        session.setExternalChangeNotice(null);
        return true;
      }
      return false;
    }

    if (!rootChanged) return false;
    final part = session.scene.cad.part;
    if (part != null) {
      switch std.fs.Files.readText(currentPath) {
        case Ok(diskText) if (diskText != part.current.source):
          if (!session.isDirty()) {
            try {
              session.open(currentPath);
              session.setExternalChangeNotice(null);
              return true;
            } catch (_:Exception) {
              return false;
            }
          }
          final notice = 'External edit in ${std.fs.Path.of(currentPath).name()} (unsaved local changes preserved)';
          if (session.externalChangeNotice != notice) {
            session.setExternalChangeNotice(notice);
            return true;
          }
        default:
      }
    }
    return false;
  }

  static function canonicalPathOrRaw(filePath:String):String {
    return switch std.fs.Files.canonical(filePath) {
      case Ok(p): p.toString();
      case Err(_): filePath;
    };
  }
}

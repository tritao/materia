package materia.sim.blueprint.ui;

import materia.cad.parametric.AssetStore;

import materia.component.ComponentRegistry;
import materia.sim.blueprint.ui.BlueprintCompilationStore.CompiledRevision;
import materia.project.authoring.BlueprintLockfileController;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentLockfile;
import materia.project.authoring.ComponentLockfile.LockDriftKind;
import materia.project.authoring.ComponentLockfile.LockTransition;
import materia.project.authoring.ComponentLockfile.LockVerification;
import std.fs.Files;

/** Result of executing an assembly-wide lockfile upgrade before session state swap. */
enum BulkLockfileUpgradeOutcome {
  AlreadyClean(transition:LockTransition);
  Upgraded(built:CompiledRevision, transition:LockTransition, capturedLock:String, previousLock:String);
}

/**
 * Manages sibling lockfile discovery, persistence, verification caching, upgrade planning, and
 * rollback state for `BlueprintAssemblySession`.
 */
class BlueprintLockfileSession implements std.Observable {
  public private(set) var lockfilePath:Null<String> = null;
  public private(set) var lockfileSource:Null<String> = null;
  public private(set) var lockfileError:Null<String> = null;
  public private(set) var savedLockfileSource:Null<String> = null;
  public private(set) var previousLockfileSource:Null<String> = null;
  public private(set) var cachedLockVerification:Null<LockVerification> = null;

  public function new() {}

  /** Reset all lockfile state when opening a new document. */
  public function reset():Void {
    lockfilePath = null;
    lockfileSource = null;
    lockfileError = null;
    savedLockfileSource = null;
    previousLockfileSource = null;
    cachedLockVerification = null;
  }

  /** Clear in-memory lockfile content and verification state when closing a session. */
  public function close():Void {
    lockfileSource = null;
    savedLockfileSource = null;
    previousLockfileSource = null;
    cachedLockVerification = null;
    lockfileError = null;
  }

  /** True when the in-memory lockfile differs from the last saved lockfile snapshot. */
  public function isDirty():Bool {
    return lockfileSource != savedLockfileSource;
  }

  /** Update sibling lockfile association when attaching an opened assembly to `filePath`. */
  public function attachPath(filePath:Null<String>, extraLockSearchPaths:Null<Array<String>>,
      currentAssembly:Null<EvaluatedAssembly>):Void {
    if (filePath == null) {
      lockfilePath = null;
      savedLockfileSource = lockfileSource;
      return;
    }
    final candidates = [filePath];
    if (extraLockSearchPaths != null) {
      for (extra in extraLockSearchPaths) candidates.push(extra);
    }
    _ = detectSibling(candidates, currentAssembly);
  }

  /** Probe `searchPaths` for a sibling `materia.lock.hxon` (or `<stem>.lock.hxon`) and cache verification. */
  public function detectSibling(searchPaths:Array<String>, currentAssembly:Null<EvaluatedAssembly>):Bool {
    return switch BlueprintLockfileController.probeSiblingLockfile(searchPaths) {
      case null:
        false;
      case Found(candidate, content):
        lockfilePath = candidate;
        lockfileSource = content;
        savedLockfileSource = content;
        previousLockfileSource = null;
        refreshCache(currentAssembly);
        true;
      case ReadFailed(candidate, message):
        lockfilePath = candidate;
        lockfileSource = null;
        savedLockfileSource = null;
        cachedLockVerification = null;
        lockfileError = message;
        false;
      case Missing(defaultTarget):
        lockfilePath = defaultTarget;
        lockfileSource = null;
        savedLockfileSource = null;
        previousLockfileSource = null;
        cachedLockVerification = null;
        lockfileError = null;
        false;
    };
  }

  /** Attach (or clear when `nextSource == null`) an in-memory lockfile string and re-verify it. */
  public function attach(nextSource:Null<String>, nextPath:Null<String>, markClean:Bool,
      currentAssembly:Null<EvaluatedAssembly>):Void {
    lockfileSource = nextSource;
    if (nextPath != null) lockfilePath = nextPath;
    if (markClean) savedLockfileSource = nextSource;
    previousLockfileSource = null;
    refreshCache(currentAssembly);
  }

  /** Atomically write the current lockfile to `targetPath`, `lockfilePath`, or sibling of `assemblyPath`. */
  public function save(targetPath:Null<String>, assemblyPath:Null<String>):Result<String, String> {
    final content = lockfileSource;
    if (content == null) return Err("No lockfile captured to save");
    final fallbackPath:Null<String> = assemblyPath == null ? null
      : BlueprintLockfileController.siblingLockfilePath(assemblyPath);
    final destination:Null<String> = targetPath ?? lockfilePath ?? fallbackPath;
    if (destination == null || destination.trim() == "") return Err("No lockfile path specified for save");
    return switch Files.writeAtomicText(destination, content) {
      case Ok(_):
        lockfilePath = destination;
        savedLockfileSource = content;
        Ok(destination);
      case Err(error):
        Err('Could not save lockfile "$destination": ${error.describe()}');
    };
  }

  /** Persist the lockfile beside `anchorPath` only when it is present and dirty. */
  public function writeDirty(anchorPath:String):Result<Void, String> {
    final lockContent = lockfileSource;
    if (lockContent == null || lockContent == savedLockfileSource) return Ok();
    final lockDest = lockfilePath ?? BlueprintLockfileController.siblingLockfilePath(anchorPath);
    return switch Files.writeAtomicText(lockDest, lockContent) {
      case Ok(_):
        lockfilePath = lockDest;
        savedLockfileSource = lockContent;
        Ok();
      case Err(error):
        Err('Could not save lockfile "$lockDest": ${error.describe()}');
    };
  }

  /** Recompute `cachedLockVerification` and `lockfileError` against `currentAssembly`. */
  public function refreshCache(currentAssembly:Null<EvaluatedAssembly>):Void {
    final content = lockfileSource;
    if (currentAssembly == null || content == null) {
      cachedLockVerification = null;
      lockfileError = null;
      return;
    }
    switch ComponentLockfile.verify(currentAssembly, content) {
      case Ok(verification):
        cachedLockVerification = verification;
        lockfileError = null;
      case Err(reason):
        cachedLockVerification = null;
        lockfileError = reason;
    }
  }

  /** Whether a lockfile rollback action is currently meaningful (post-upgrade or version drift). */
  public function canRollback():Bool {
    if (previousLockfileSource != null) return true;
    final status = cachedLockVerification;
    return status != null && !status.clean && status.findingsOf(VersionMismatch).length > 0;
  }

  /** Restore lockfile fields from an undo/redo snapshot and refresh verification cache. */
  public function restore(nextLockSource:Null<String>, nextPreviousLock:Null<String>,
      currentAssembly:Null<EvaluatedAssembly>):Void {
    lockfileSource = nextLockSource;
    previousLockfileSource = nextPreviousLock;
    refreshCache(currentAssembly);
  }

  /** Apply a freshly captured lockfile snapshot, preserving any prior lockfile for rollback. */
  public function applyCapture(captured:String, currentAssembly:Null<EvaluatedAssembly>):Void {
    if (lockfileSource != null && lockfileSource != captured) previousLockfileSource = lockfileSource;
    lockfileSource = captured;
    refreshCache(currentAssembly);
  }

  /** Compute a single-component upgrade transition against the attached lockfile. */
  public function singleComponentUpgrade(source:String, registry:ComponentRegistry, componentId:String,
      targetVersion:Null<String>):Result<{
        transition:LockTransition,
        previousLock:String
      }, String> {
    final currentLock = lockfileSource;
    if (currentLock == null) return Err("No lockfile attached; capture a lockfile first");
    return switch BlueprintLockfileController.singleComponentUpgrade(source, currentLock, registry, componentId,
      targetVersion) {
        case Ok(tr): Ok({transition: tr, previousLock: currentLock});
        case Err(reason): Err(reason);
      };
  }

  /** Execute an assembly-wide lockfile upgrade, compiling and capturing the updated lockfile. */
  public function executeBulkUpgrade(source:String, current:EvaluatedAssembly, registry:ComponentRegistry,
      assetStore:Null<AssetStore>,
      compilation:BlueprintCompilationStore):Result<BulkLockfileUpgradeOutcome, String> {
    final currentLock = lockfileSource;
    if (currentLock == null) return Err("No lockfile attached; capture a lockfile first");
    final status = cachedLockVerification;
    if (status != null && status.clean) {
      final unchanged = [for (occ in current.resolved) occ.id];
      unchanged.sort((a, b) -> std.Comparison.compare(a, b));
      return Ok(AlreadyClean(LockTransition(source, currentLock, "", "", [], unchanged)));
    }
    final prepared = try BlueprintLockfileController.prepareBulkUpgrade(source, currentLock, registry, status);
    final built = try compilation.evaluateAndCompile(prepared.workingSource, registry, assetStore, null, false);
    final capturedLock = switch ComponentLockfile.capture(built.assembly) {
      case Ok(text): text;
      case Err(reason):
        BlueprintCompilationStore.disposeUnique(built.newlyCompiledByHash);
        return Err(reason);
    };
    final diff = BlueprintLockfileController.diffOccurrences(prepared.prevLockData, built.assembly);
    final transition = LockTransition(prepared.workingSource, capturedLock, prepared.previousVersion,
      prepared.nextVersion, diff.changed, diff.unchanged);
    return Ok(Upgraded(built, transition, capturedLock, currentLock));
  }

  /** Plan a single-component or full lockfile rollback transition. */
  public function planRollback(source:String, current:EvaluatedAssembly, registry:ComponentRegistry,
      componentId:Null<String>, targetLockSource:Null<String>):Result<{
        transition:LockTransition,
        nextPreviousLock:Null<String>
      }, String> {
    return BlueprintLockfileController.computeRollback(source, current, registry, {
      verification: cachedLockVerification,
      lockfileSource: lockfileSource,
      previousLockfileSource: previousLockfileSource,
      componentId: componentId,
      targetLockSource: targetLockSource
    });
  }
}

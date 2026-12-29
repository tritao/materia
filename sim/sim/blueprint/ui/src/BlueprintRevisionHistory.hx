package materia.sim.blueprint.ui;

import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.component.ComponentRegistry;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditHistory.EditOperation;

/** One undo state: the source, its lockfile, and the parts edited so far. */
typedef SessionSnapshot = {
  final source:String;
  final lockfileSource:Null<String>;
  final previousLockfileSource:Null<String>;
  final registryEpoch:Int;
  final registrySnapshot:Null<ComponentRegistry>;
  final synthesizedPartSources:Map<String, String>;
}

/** How a built revision replaces the accepted one. */
typedef CommitRevisionOptions = {
  ?historyLabel:String,
  ?replaceLockfile:Bool,
  ?nextLockSource:String,
  ?nextPreviousLock:String,
  ?clearClashAndOverlay:Bool,
  ?promotedPreview:Map<String, CompiledBlueprint>,
  ?nextRegistry:ComponentRegistry,
  ?nextSynthesizedParts:Map<String, String>
}

/** Undo and redo of `BlueprintAssemblySession` as snapshots of the source, its lockfile, and the registry it was built with. */
class BlueprintRevisionHistory {
  var synthesizedRegistryEpoch:Int = 0;
  /** The last epoch given out: a snapshot's epoch must never come to mean another registry. */
  var lastRegistryEpoch:Int = 0;

  public var canUndo:Bool {
    get {
      _ = session.revision;
      return history.canUndo;
    }
  }
  public var canRedo:Bool {
    get {
      _ = session.revision;
      return history.canRedo;
    }
  }
  public var undoCount:Int {
    get {
      _ = session.revision;
      return history.undoCount;
    }
  }
  public var redoCount:Int {
    get {
      _ = session.revision;
      return history.redoCount;
    }
  }

  public function new(final session:BlueprintAssemblySession, final history:EditHistory) {}

  /** Forget every step, for another assembly with its own registry. */
  public function reset():Void {
    history.clear();
    synthesizedRegistryEpoch = 0;
  }

  /** The registry was changed by an edit, so snapshots from here on carry their own. */
  public function registryEdited():Void {
    lastRegistryEpoch++;
    synthesizedRegistryEpoch = lastRegistryEpoch;
  }

  /** The registry was read again: snapshots of an edited one no longer mean it. */
  public function registryReloaded():Void if (synthesizedRegistryEpoch > 0) registryEdited();

  public function undo():Result<Bool, String> return step(() -> history.canUndo && history.undo());

  public function redo():Result<Bool, String> return step(() -> history.canRedo && history.redo());

  function step(action:() -> Bool):Result<Bool, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    try {
      return Ok(action());
    } catch (error:Exception) {
      return session.reject(error.message);
    }
  }

  public function snapshot(captureRegistry:Bool = false):SessionSnapshot
    return {
      source: session.source,
      lockfileSource: session.parts.persistence.lockfile.lockfileSource,
      previousLockfileSource: session.parts.persistence.lockfile.previousLockfileSource,
      registryEpoch: synthesizedRegistryEpoch,
      registrySnapshot: captureRegistry || synthesizedRegistryEpoch > 0 ? session.registry.fork() : null,
      synthesizedPartSources: session.parts.persistence.copyEditedParts()
    };

  public function record(label:String, before:SessionSnapshot, after:SessionSnapshot):Void {
    final bytes = before.source.byteLength() + after.source.byteLength()
      + (before.lockfileSource == null ? 0 : before.lockfileSource.byteLength())
      + (after.lockfileSource == null ? 0 : after.lockfileSource.byteLength());
    history.record(EditOperation(label, () -> restore(after), () -> restore(before),
      estimatedRetainedBytes: bytes));
  }

  function restore(target:SessionSnapshot):Void {
    session.parts.kinematics.clearConstrainedDragState();
    final regChanged = target.registryEpoch != synthesizedRegistryEpoch && target.registrySnapshot != null;
    if (target.source == session.source && !regChanged) {
      restoreLockfile(target);
      return;
    }
    final nextReg = regChanged && target.registrySnapshot != null ? target.registrySnapshot.fork() : null;
    final built = switch session.note(session.compilation.evaluateAndCompile(target.source, nextReg ?? session.registry,
      session.assetStore, null, regChanged)) {
        case Ok(v): v;
        case Err(reason): throw Exception(reason);
      };
    if (regChanged) synthesizedRegistryEpoch = target.registryEpoch;
    session.parts.parameters.clearAllParameterErrors();
    session.commitBuiltRevision(target.source, built, {
      replaceLockfile: true,
      nextLockSource: target.lockfileSource,
      nextPreviousLock: target.previousLockfileSource,
      clearClashAndOverlay: true,
      nextRegistry: nextReg,
      nextSynthesizedParts: regChanged ? BlueprintPersistenceCoordinator.copySources(target.synthesizedPartSources)
        : null
    });
  }

  /** Drop every preview of the accepted source, which stays as it is, and take back the lockfile alone. */
  function restoreLockfile(target:SessionSnapshot):Void {
    BlueprintCompilationStore.disposeUnique(session.parts.parameters.clearPreviewState());
    final base = session.authoredAssembly;
    if (base != null) session.applyActiveAssembly(base);
    session.parts.persistence.lockfile.restore(target.lockfileSource, target.previousLockfileSource,
      base ?? session.assembly);
    session.parts.parameters.clearAllParameterErrors();
    session.integrityOverlay.updateAssemblyOverlays(session);
    session.clearError();
    session.touch();
    session.parts.parameters.notePreviewChanged();
    session.notifyChanged();
    session.inContextEdit.assemblyChanged();
  }
}

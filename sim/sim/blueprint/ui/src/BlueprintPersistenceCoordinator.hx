package materia.sim.blueprint.ui;

import materia.cad.parametric.AssetStore;
import materia.cad.parametric.DocumentHxon;
import materia.cad.ui.HxonDocumentSession;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentLockfile;
import materia.project.authoring.ComponentLockfile.LockTransition;
import materia.project.authoring.ComponentLockfile.LockVerification;
import materia.project.authoring.PurePartComponent;
import materia.sim.blueprint.ui.BlueprintSessionEdits.AssemblyMateEditSpec;
import std.Observable;
import std.fs.Files;

/** What is known on disk of a part that was edited in this session. */
private class EditedPartFile {
  /** `original` is the part before its first edit, and `path` the file it came from, if any. */
  public function new(public final original:String, public var saved:String, public final path:Null<String>) {}
}

/** An edited part that is not saved yet; `path` is null when it came from no file. */
typedef PendingPartSave = {
  final componentId:String;
  final path:Null<String>;
  final source:String;
}

/** What `BlueprintAssemblySession` has on disk: the assembly file, its sibling lockfile, and the `.part.hxon` files
 * edited in context, with their dirty tracking and conflict checks. */
class BlueprintPersistenceCoordinator implements Observable {
  public private(set) var path:Null<String> = null;
  @:unobservable public final lockfile:BlueprintLockfileSession = BlueprintLockfileSession();
  @:unobservable var savedSource:Null<String> = null;
  @:unobservable var synthesizedPartSourcesById:Map<String, String> = Map();
  /** Every part edited since the assembly was opened, including those an undo has put back. */
  @:unobservable var editedPartFiles:Map<String, EditedPartFile> = Map();

  public function new(final session:BlueprintAssemblySession) {}

  /** Forget every part edit and take `source` as what the file has. */
  public function resetEdits(source:String):Void {
    synthesizedPartSourcesById = Map();
    editedPartFiles = Map();
    savedSource = source;
  }

  /** Belong to no file, and to no lockfile. */
  public function detach():Void {
    path = null;
    lockfile.reset();
  }

  public function close():Void {
    synthesizedPartSourcesById = Map();
    editedPartFiles = Map();
    lockfile.close();
  }

  /** Whether the assembly, its lockfile or a part edited in it differs from what was last saved. */
  public function isDirty():Bool {
    _ = session.revision;
    return session.assembly != null && ((savedSource != null && session.source != savedSource) || lockfile.isDirty()
      || pendingPartSaves().length > 0);
  }

  public function isLockfileDirty():Bool {
    _ = session.revision;
    return session.assembly != null && lockfile.isDirty();
  }

  public static function copySources(from:Map<String, String>):Map<String, String> {
    final out = Map<String, String>();
    for (id => source in from) out.set(id, source);
    return out;
  }

  public function copyEditedParts():Map<String, String> return copySources(synthesizedPartSourcesById);

  public function setEditedParts(sources:Map<String, String>):Void synthesizedPartSourcesById = sources;

  /**
   * Commit a new assembly `mate` alongside any synthesized `TopologyAnchor` port updates in `nextRegistry` as ONE
   * undoable edit.
   */
  public function commitMateWithRegistry(spec:AssemblyMateEditSpec, nextRegistry:Null<ComponentRegistry>,
      synthesizedParts:Null<Map<String, String>>):Result<String, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    final edited = try session.note(BlueprintSessionEdits.addAssemblyMate(session.source, spec));
    final effectiveRegistry = nextRegistry ?? session.registry;
    final registryChanged = nextRegistry != null;
    final built = try session.note(session.compilation.evaluateAndCompile(edited.source, effectiveRegistry,
      session.assetStore, null, registryChanged));
    final merged = copyEditedParts();
    if (synthesizedParts != null) {
      for (k => v in synthesizedParts) merged.set(k, v);
    }
    session.commitBuiltRevision(edited.source, built, {
      historyLabel: 'Add ${spec.kind} mate',
      clearClashAndOverlay: true,
      nextRegistry: registryChanged ? effectiveRegistry.fork() : null,
      nextSynthesizedParts: registryChanged ? merged : null
    });
    return Ok(edited.id);
  }

  /** Associate an opened in-memory assembly with its path on disk without re-reading the assembly file. */
  public function attachPath(filePath:Null<String>, ?extraLockSearchPaths:Array<String>):Void {
    path = filePath;
    savedSource = session.source;
    lockfile.attachPath(filePath, extraLockSearchPaths, session.authoredAssembly ?? session.assembly);
    session.touch();
  }

  /** Auto-detect a sibling `materia.lock.hxon` beside the assembly or fallback search paths. */
  public function detectSiblingLockfile(?searchPaths:Array<String>):Bool {
    final basePaths = searchPaths ?? (if (path == null) [] else [path]);
    final found = lockfile.detectSibling(basePaths, session.authoredAssembly ?? session.assembly);
    return found;
  }

  /** Attach (or clear when `lockSource == null`) an in-memory lockfile string for verification and transitions. */
  public function attachLockfile(lockSource:Null<String>, ?lockPath:String, markClean:Bool = true):Void {
    lockfile.attach(lockSource, lockPath, markClean, session.authoredAssembly ?? session.assembly);
    session.touch();
    session.notifyChanged();
  }

  /** Record that the current source has been written to `savedPath` (e.g. via `ProjectPersistence.save`). */
  public function markSaved(savedPath:String):Void {
    path = savedPath;
    savedSource = session.source;
    session.setLastError(switch lockfile.writeDirty(savedPath) {
      case Ok(): partsWithoutFile();
      case Err(reason): reason;
    });
    session.touch();
  }

  /** Open an ADR-006 `.assembly.hxon` file from disk against a scoped `ComponentRegistry`. */
  public function openFile(filePath:String, registry:ComponentRegistry,
      ?assetStore:AssetStore):Result<EvaluatedAssembly, String> {
    final text = switch Files.readText(filePath) {
      case Ok(content): content;
      case Err(error):
        return session.reject('Could not read "$filePath": ${error.describe()}');
    };
    final opened = try session.open(text, registry, assetStore);
    path = filePath;
    savedSource = text;
    _ = detectSiblingLockfile([filePath]);
    session.touch();
    return Ok(opened);
  }

  /** The edited parts that differ from their last saved text, by ID. */
  public function pendingPartSaves():Array<PendingPartSave> {
    _ = session.revision;
    final pending:Array<PendingPartSave> = [];
    for (id => file in editedPartFiles) {
      final now = synthesizedPartSourcesById.get(id) ?? file.original;
      if (now != file.saved) pending.push({componentId: id, path: file.path, source: now});
    }
    pending.sort((a, b) -> std.Comparison.compare(a.componentId, b.componentId));
    return pending;
  }

  /**
   * Write every edited part back to the file it came from. A part without a file stays pending. Nothing is written when
   * one of the files was changed on disk since it was read, or when two edits claim the same file.
   */
  public function savePartEdits():Result<Void, String> {
    final writes:Array<{file:EditedPartFile, path:String, source:String}> = [];
    for (item in pendingPartSaves()) {
      final file = editedPartFiles.get(item.componentId);
      final target = item.path;
      if (file == null || target == null) continue;
      if (writes.exists(other -> other.path == target && other.source != item.source))
        return session.reject('"$target" was edited under two component IDs. Undo one of the edits before saving');
      switch Files.readText(target) {
        case Ok(text) if (text == file.saved || text == item.source):
        case Ok(_): return session.reject('"$target" was changed on disk since it was read. Reopen the assembly to load it');
        case Err(error): return session.reject('Could not read "$target": ${error.describe()}');
      }
      writes.push({file: file, path: target, source: item.source});
    }
    for (write in writes) {
      if (Files.writeAtomicText(write.path, write.source) is Err(error))
        return session.reject('Could not save "${write.path}": ${error.describe()}');
      write.file.saved = write.source;
      session.touch();
    }
    return Ok();
  }

  /** Why a saved session is still dirty, or null when every edited part has a file. */
  function partsWithoutFile():Null<String> {
    final ids = [for (item in pendingPartSaves()) if (item.path == null) '"${item.componentId}"'];
    return ids.length == 0 ? null : 'Not saved, because the part has no .part.hxon file: ${ids.join(", ")}';
  }

  /** The version of part `id` that the assembly uses, or null when no occurrence is built from it. */
  function usedVersion(id:String):Null<String> return session.authoredAssembly?.resolved?.find(occ -> occ.componentId
    == id
    || occ.blueprint?.hxonSource()?.documentId == id)?.version;

  /** The text of part `id` as `from` has it, and the file it came from; null when it is not a part there. */
  function partIn(from:ComponentRegistry, id:String):Null<{source:String, path:Null<String>}> {
    if (PurePartComponent.resolveReference(from, id, usedVersion(id)) is Ok(descriptor)) {
      final source = sharedSource(descriptor);
      if (source != null) return {source: source, path: descriptor.sourcePath};
    }
    return null;
  }

  /** The text of a part component, without the inputs any one occurrence gives it. */
  static function sharedSource(descriptor:ComponentDescriptor):Null<String> return switch descriptor.build(Map()) {
    case Ok(blueprint): blueprint.hxonSource()?.source;
    case Err(_): null;
  };

  /**
   * The text part `componentId` would be saved with: as edited here, or else as read from its file. Null when it has
   * neither. An occurrence's own blueprint cannot stand in for it, since that has the occurrence's inputs written in.
   */
  public function editablePartSource(componentId:String):Null<String> {
    final edited = synthesizedPartSource(componentId);
    if (edited != null) return edited;
    final part = partIn(session.registry, componentId);
    return part == null || part.path == null ? null : part.source;
  }

  /** Remember what the parts in `sources` were before their first edit. Call while `registry` still has that. */
  public function trackPartFiles(sources:Map<String, String>):Void {
    for (id in sources.keys()) {
      if (editedPartFiles.exists(id)) continue;
      final part = partIn(session.registry, id);
      final original = part?.source ?? "";
      editedPartFiles.set(id, EditedPartFile(original, original, part?.path));
    }
  }

  /** `next` with the unsaved part edits put back over what it read from disk. */
  public function withPendingParts(next:ComponentRegistry):Result<ComponentRegistry, String> {
    var result = next;
    for (item in pendingPartSaves()) {
      final id = item.componentId;
      final descriptor = try PurePartComponent.describe(id, item.source, usedVersion(id) ?? "1.0.0", item.path);
      result = try BlueprintSessionEdits.replaceComponentInRegistry(result, descriptor);
    }
    return Ok(result);
  }

  /** Follow part files that were read again: a part without unsaved edits now is what `next` has. */
  public function adoptPartFiles(next:ComponentRegistry):Void {
    final unsaved = [for (item in pendingPartSaves()) item.componentId => item.source];
    final sources = copyEditedParts();
    for (id => file in editedPartFiles) {
      final read = partIn(next, id)?.source;
      if (read == null || (unsaved.exists(id) && unsaved.get(id) != read)) continue;
      file.saved = read;
      if (read == file.original) _ = sources.remove(id);
      else sources.set(id, read);
    }
    synthesizedPartSourcesById = sources;
  }

  /**
   * Write the edited parts, the accepted assembly source and any dirty lockfile to disk, each atomically. The parts go
   * first, since the assembly can refer to ports that were added to them.
   */
  public function save(?targetPath:String):Result<String, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    final destination = targetPath ?? path;
    if (destination == null || destination.trim() == "") return Err("No file path specified for save");
    try savePartEdits();
    return switch Files.writeAtomicText(destination, session.source) {
      case Ok(_):
        path = destination;
        savedSource = session.source;
        final lockRes = lockfile.writeDirty(destination);
        if (lockRes is Err(reason)) {
          return session.reject(reason);
        }
        session.setLastError(partsWithoutFile());
        session.touch();
        Ok(destination);
      case Err(error):
        final reason = 'Could not save "$destination": ${error.describe()}';
        session.reject(reason);
    };
  }

  /** Open a part's source with this session's assets, for reading its solid and drafting edits. The caller disposes it. */
  public function openPartDocument(partSource:String):Result<HxonDocumentSession, String> {
    final document = try DocumentHxon.parse(partSource, assetStore: session.assetStore);
    return Ok(HxonDocumentSession.adoptPart(document));
  }

  /** A copy of `registry` in which part `componentId` (without a `#body`) is built from `partSource`. */
  function registryWithPart(componentId:String, partSource:String):Result<ComponentRegistry, String> {
    final user =
      session.authoredAssembly?.resolved?.find(occ -> occ.blueprint?.hxonSource()?.documentId == componentId);
    if (user == null) return Err('No occurrence is built from the part "$componentId"');
    final descriptor = try PurePartComponent.describe(componentId, partSource, user.version);
    return BlueprintSessionEdits.replaceComponentInRegistry(session.registry, descriptor);
  }

  /**
   * Show every occurrence of part `componentId` as `partSource` builds it, without changing the committed revision. An
   * invalid part is refused and leaves the current preview alone.
   */
  public function previewInContextPart(componentId:String, partSource:String):Result<Void, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    final next = try registryWithPart(componentId, partSource);
    return session.parts.parameters.previewWithRegistry(next);
  }

  /**
   * Replace the source of part `componentId` as ONE undoable edit, rebuilding every shared and patterned occurrence of
   * it. False when `partSource` is what the part already is.
   */
  public function commitInContextPartEdit(componentId:String, partSource:String, label:String):Result<Bool, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (synthesizedPartSourcesById.get(componentId) == partSource) return Ok(false);
    final built = switch registryWithPart(componentId, partSource) {
      case Ok(next):
        session.compilation.evaluateAndCompile(session.source, next, session.assetStore, null, true)
          .map(compiled -> {registry: next, revision: compiled});
      case Err(reason): Err(reason);
    };
    switch built {
      case Ok(next):
        final sources = copyEditedParts();
        sources.set(componentId, partSource);
        session.commitBuiltRevision(session.source, next.revision, {
          historyLabel: label,
          clearClashAndOverlay: true,
          nextRegistry: next.registry,
          nextSynthesizedParts: sources
        });
        return Ok(true);
      case Err(reason):
        return session.reject(reason);
    }
  }

  /** Latest `.part.hxon` source for `componentId` when it was edited in this session, or null. */
  public function synthesizedPartSource(componentId:String):Null<String> {
    _ = session.revision;
    return synthesizedPartSourcesById.get(componentId);
  }

  /** Current `ComponentLockfile.verify` result against the attached lockfile, or null if none is attached. */
  public function lockfileStatus():Null<LockVerification> {
    _ = session.revision;
    return session.closed || session.assembly == null ? null : lockfile.cachedLockVerification;
  }

  /** Whether a lockfile rollback action is currently meaningful (either post-upgrade or drifted version). */
  public function canRollbackLockfile():Bool {
    _ = session.revision;
    return !session.closed && session.assembly != null && lockfile.canRollback();
  }

  /** Deterministically capture a canonical `.lock.hxon` for the current evaluated assembly as one undo step. */
  public function captureLockfile():Result<String, String> {
    final current = session.authoredAssembly ?? session.assembly;
    if (session.closed || current == null) return Err("No open blueprint assembly");
    final captured = try session.note(ComponentLockfile.capture(current));
    final before = session.parts.revisions.snapshot();
    lockfile.applyCapture(captured, current);
    session.parts.revisions.record("Capture lockfile", before, session.parts.revisions.snapshot());
    session.clearError();
    session.touch();
    session.notifyChanged();
    return Ok(captured);
  }

  /** Explicitly upgrade a component (or all drifted packages/hashes when `componentId == null`) and re-pin lockfile. */
  public function upgradeLockfile(?componentId:String, ?targetVersion:String):Result<LockTransition, String> {
    final current = session.assembly;
    if (session.closed || current == null) return Err("No open blueprint assembly");
    if (componentId != null && componentId.trim() != "") {
      final planned = try session.note(lockfile.singleComponentUpgrade(session.source, session.registry, componentId,
        targetVersion));
      _ = try commitTransition(planned.transition.assemblySource, planned.transition.lockSource, planned.previousLock);
      return Ok(planned.transition);
    }
    final outcome = try session.note(lockfile.executeBulkUpgrade(session.source, current, session.registry,
      session.assetStore, session.compilation));
    return switch outcome {
      case AlreadyClean(tr): Ok(tr);
      case Upgraded(built, tr, capturedLock, currentLock):
        session.commitBuiltRevision(tr.assemblySource, built, {
          historyLabel: "Upgrade lockfile",
          replaceLockfile: true,
          nextLockSource: capturedLock,
          nextPreviousLock: currentLock,
          clearClashAndOverlay: false
        });
        Ok(tr);
    };
  }

  /** Explicitly roll back a component (or drifted/upgraded components) to a prior pinned lockfile. */
  public function rollbackLockfile(?componentId:String, ?targetLockSource:String):Result<LockTransition, String> {
    final current = session.assembly;
    if (session.closed || current == null) return Err("No open blueprint assembly");
    final planned = try session.note(lockfile.planRollback(session.source, current, session.registry, componentId,
      targetLockSource));
    _ = try commitTransition(planned.transition.assemblySource, planned.transition.lockSource,
      planned.nextPreviousLock);
    return Ok(planned.transition);
  }

  public function refreshLockfileCache():Void {
    lockfile.refreshCache(session.authoredAssembly ?? session.assembly);
  }

  function commitTransition(candidateSource:String, nextLockSource:Null<String>,
      nextPreviousLock:Null<String>):Result<Bool, String> {
    final built = try session.note(session.compilation.evaluateAndCompile(candidateSource, session.registry,
      session.assetStore, null, false));
    session.commitBuiltRevision(candidateSource, built, {
      historyLabel: "Blueprint assembly transition",
      replaceLockfile: true,
      nextLockSource: nextLockSource,
      nextPreviousLock: nextPreviousLock,
      clearClashAndOverlay: true
    });
    return Ok(true);
  }
}

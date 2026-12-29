package app.project;

import app.headless.MateriaProjectRunner;
import app.headless.ProjectSourceLoader;
import app.persistence.DesignProject;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.SceneCodec;
import materia.bim.ui.ArchitectureSession;
import materia.machine.ui.SceneArtifactValidators;
import materia.project.FileAccess;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import std.Observable;

/** Document workflow shared by commands, native close requests and confirmation UI. */
class SceneDocumentController implements Observable {
  final commitPendingEdit:() -> Void;
  /** Abandons a pointer gesture in progress. It must not discard anything `isDirty` counts, such as an open sketch. */
  final cancelPendingEdit:() -> Void;
  var pending:Null<() -> Void> = null;
  var nativeConfirmation = false;
  /** The save that prompted, when the prompt is about an unfinished part edit rather than leaving the document. */
  var pendingSaveAs:Null<Bool> = null;
  /** While prompting: why the building's Code text cannot be saved, so that only its last valid version can. */
  public private(set) var codeProblem:Null<String> = null;
  /** A null result falls back to the in-app prompt when native dialogs are unavailable. */
  public var confirmUnsaved:Null < (String, (Null<String> -> Void)) -> Void > = null;
  /** Opens the file under review once its code is trusted, and reports it as installed unless it loads in the background. */
  var trustedOpen:Null<() -> Void> = null;
  public private(set) var trustReference:Null<String> = null;
  public private(set) var choosing:Bool = false;
  public private(set) var error:Null<String> = null;
  /** Set by the host while something outside the controller, such as a background project load, owns the document. */
  public var busy:Null<() -> Bool> = null;
  /**
   * Builds a project away from the window, with progress and Cancel, and installs it later. It gets the reviewed manifest
   * of a source project, or null for a prebuilt artifact. Null loads both in place.
   */
  public var openInBackground:Null<(String, Null<ProjectManifestSnapshot>) -> Void> = null;
  public var openDesignProject:Null<(DesignProject.DesignSelection) -> Void> = null;
  /** Called after New or Open has installed its document, but not when it was cancelled or failed. */
  public var opened:Null<() -> Void> = null;
  /** Called after Save or Save As has written the document, before anything that was waiting for the save goes on. */
  public var saved:Null<() -> Void> = null;

  public function new(public final session:ProjectDocumentSession,
      final choosePath:(Bool, Null<String>, (Null<String> -> Null<String> -> Void)) -> Void,
      final changed:() -> Void,
      ?commitPendingEdit:() -> Void,
      ?cancelPendingEdit:() -> Void) {
    this.commitPendingEdit = commitPendingEdit ?? (() -> {});
    this.cancelPendingEdit = cancelPendingEdit ?? (() -> {});
  }

  public function needsConfirmation():Bool return pending != null && !nativeConfirmation;
  public function needsTrustConfirmation():Bool return trustedOpen != null;
  public function blocked():Bool return choosing
    || pending != null || trustedOpen != null || error != null || (busy != null && busy());

  public function requestNew():Void create(session.newDocument);

  public function requestNewPart():Void create(session.newPart);

  function create(build:() -> Void):Void interrupt(() -> {
    try build() catch (failure:Exception) {
      fail(failure);
      return;
    }
    installed();
  });

  public function requestOpen():Void interrupt(() -> {
    choose(false, path -> openAccepted(path, installHere));
  });

  /** Opens a known path (for example a recent file) with the same prompts as File > Open. */
  public function requestOpenPath(path:String):Void interrupt(() -> openAccepted(path, installHere));

  /**
   * Opens files that are not stored yet, with the same prompts. `store` runs once the open document can be replaced, and
   * returns the path to open.
   */
  public function requestOpenFiles(store:() -> String):Void interrupt(() -> {
    var path:String;
    try path = store() catch (failure:Exception) {
      fail(failure);
      return;
    }
    openAccepted(path, installHere);
  });

  /**
   * Opens `path` without replacing this document, so nothing asks about its unsaved changes. `install` is handed the load
   * to run on the session that will hold the file, and only once the file is trusted.
   */
  public function requestOpenBeside(path:String, install:(ProjectDocumentSession -> Void) -> Void):Void {
    if (blocked()) return;
    cancelPendingEdit();
    openAccepted(path, install);
  }

  function installHere(load:(ProjectDocumentSession) -> Void):Void load(session);

  /** Runs a document-replacing action after the unsaved-change prompt, reporting failures as errors. */
  public function requestRun(action:() -> Void):Void interrupt(() -> {
    try action() catch (failure:Exception) {
      fail(failure);
      return;
    }
    changed();
  });

  /** Let the tab host stage the root before replacing any document. */
  public function tryOpenProject(path:String):Bool {
    if (!path.endsWith(".project.hxon")) return false;
    try {
      final selection = DesignProject.inspect(path);
      if (selection == null) return false;
      final open = openDesignProject;
      if (open != null) {
        open(selection);
      }
      else {
        session.openLinked(selection);
        changed();
      }
    } catch (failure:Exception) fail(failure);
    return true;
  }

  function openAccepted(path:String, install:(ProjectDocumentSession -> Void) -> Void):Void {
    try {
      if (tryOpenProject(path)) return;
      if (path.endsWith(".hxon") && !path.endsWith(".project.hxon")) {
        install(target -> target.open(path));
        installed();
        return;
      }
      if (session.plugins.matchesFile(path)) {
        install(target -> target.open(path));
        installed();
        return;
      }
      final background = openInBackground;
      if (ProjectSourceLoader.isPrebuilt(path)) {
        if (background != null) {
          background(path, null);
          changed();
        } else {
          install(target -> target.open(path));
          installed();
        }
        return;
      }
      if (path.endsWith(".project.hxon")) {
        final manifest = ProjectManifestSnapshot(path);
        trustReference = manifest.describe();
        trustedOpen = () -> {
          manifest.verify(path);
          final queue = openInBackground;
          if (queue != null) {
            queue(manifest.path, manifest);
            changed();
            return;
          }
          install(target -> target.openGeneratedProject(MateriaProjectRunner.loadProject(manifest.path,
            ValidateExtensions(SceneArtifactValidators.all()), snapshot: manifest), manifest.path));
          installed();
        };
        changed();
        return;
      }
      final absolute = ProjectDocumentSession.checkedPath(path);
      final source = FileAccess.readText(absolute);
      final root = SceneCodec.parse(source);
      final project = SceneCodec.decodeProjectRoot(root);
      final script = project == null ? SceneCodec.decodeScriptRoot(root) : null;
      if ((project != null && !ProjectSourceLoader.isPrebuilt(project.reference)) || script != null) {
        final reference = project == null ? null : ProjectDocumentSession.projectFile(absolute, project.reference);
        final manifest = reference != null && std.fs.Files.metadata(reference).isOk()
          ? ProjectManifestSnapshot(reference) : null;
        trustReference = project != null ? (manifest?.describe(project.variantId) ?? project.reference)
          : script?.reference;
        trustedOpen = () -> {
          if (FileAccess.readText(absolute) != source)
            throw Exception("Scene changed. Open the scene again to review it.");
          if (reference != null
            && manifest == null) {
            throw Exception("Project was unavailable. Open the scene again.");
          }
          install(target -> target.openContent(absolute, source, manifest));
          installed();
        };
        changed();
        return;
      }
      install(target -> target.openContent(absolute, source));
    } catch (failure:Exception) {
      fail(failure);
      return;
    }
    installed();
  }

  function installed():Void {
    changed();
    if (opened != null) opened();
  }

  public function resolveTrust(allow:Bool):Void {
    final launch = trustedOpen;
    if (launch == null) return;
    trustedOpen = null;
    trustReference = null;
    if (!allow) {
      changed();
      return;
    }
    try launch() catch (failure:Exception) fail(failure);
  }

  public function requestClose(close:() -> Void):Void interrupt(close);

  public function save(as:Bool = false):Void {
    if (blocked()) return;
    commitPendingEdit();
    codeProblem = invalidCode();
    if (unfinishedEdit() == null && codeProblem == null) {
      saveThen(as, null);
      return;
    }
    pendingSaveAs = as;
    pending = () -> {};
    changed();
  }

  /** The part feature with unapplied changes, which saving must apply or discard first. */
  public function unfinishedEdit():Null<String> {
    final part = session.scene.cad.part;
    return part != null && part.hasDraftChanges ? part.draftLabel() : null;
  }

  /** Why saving would refuse the unapplied Code text of a building, or null when it can be saved. */
  function invalidCode():Null<String> {
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing == null || editing.draft == editing.accepted) return null;
    return switch editing.resolveDraft() {
      case Err(problem): problem;
      // Text that parses can still have failed to build. Restored text only waits for Apply, which saving does.
      case Ok(_): editing.restored || editing.draftError == "" ? null : editing.draftError;
    };
  }

  /** Writes the accepted building to `path`. The unapplied Code text stays open, in case the document does too. */
  function saveLastValid(path:String):Void {
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY);
    if (editing == null || editing.draft == editing.accepted) {
      session.save(path);
      return;
    }
    final undone = editing.revertDraft();
    var failure:Null<Exception> = null;
    try session.save(path) catch (error:Exception) failure = error;
    _ = undone ? session.document.redo() : session.document.undo();
    if (failure != null) throw failure;
  }

  /** The prompt came from Save, so there is nothing to continue to without saving. */
  public function confirmingSave():Bool return pendingSaveAs != null;

  function applyUnfinishedEdit():Bool {
    final part = session.scene.cad.part;
    final label = unfinishedEdit();
    if (part == null || label == null) return true;
    return switch part.applyDraft() {
      case Ok(_): true;
      case Err(reason):
        fail('Could not apply "$label": $reason');
        false;
    };
  }

  public function resolve(choice:String):Void {
    final action = pending;
    if (action == null) return;
    final as = pendingSaveAs == true;
    nativeConfirmation = false;
    pending = null;
    pendingSaveAs = null;
    codeProblem = null;
    changed();
    switch (choice) {
      case "discard":
        action();
      case "save":
        if (applyUnfinishedEdit()) saveThen(as, action);
      case "save-valid":
        saveThen(as, action, true);
      case "discard-edit":
        session.scene.cad.part?.cancelFeature();
        saveThen(as, action);
      default:
        // Cancel preserves the current scene and history.
    }
  }

  public function dismissError():Void {
    error = null;
    changed();
  }

  function protect(action:() -> Void, dirty:Bool):Void {
    if (dirty) {
      pending = action;
      codeProblem = invalidCode();
      // The native prompt has no room for the choices an unfinished edit or invalid code needs.
      final confirm = unfinishedEdit() == null && codeProblem == null ? confirmUnsaved : null;
      if (confirm != null) {
        nativeConfirmation = true;
        try confirm(session.label(), choice -> {
          if (!nativeConfirmation || pending != action) return;
          nativeConfirmation = false;
          if (choice == null) changed();
          else resolve(choice);
        }) catch (_:Exception) nativeConfirmation = false;
      }
      changed();
    } else {
      action();
    }
  }

  function interrupt(action:() -> Void):Void {
    if (blocked()) return;
    // Asked first, so that nothing the cancellation does can hide unsaved work from the prompt.
    final dirty = session.isDirty();
    cancelPendingEdit();
    protect(action, dirty);
  }

  function saveThen(as:Bool, after:Null<() -> Void>, lastValid:Bool = false):Void {
    final afterSave = after;
    final write = (path:String) -> {
      try {
        if (lastValid) saveLastValid(path);
        else session.save(path);
      } catch (failure:Exception) {
        fail(failure);
        return;
      }
      final report = saved;
      if (report != null) report();
      changed();
      final next = afterSave;
      if (next != null) next();
    };
    final path = session.path;
    if (!as && path != null) write(path);
    else choose(true, write);
  }

  function choose(save:Bool, accepted:(String) -> Void):Void {
    choosing = true;
    changed();
    final suggestion = if (!save
      || session.path != null) session.path else if (session.extensions.get(ArchitectureSession.DOC_KEY) != null)
      "Untitled.hxon" else if (session.scene.cad.part != null) "Untitled.part.hxon"
      else if (session.extensions.get(BlueprintAssemblySession.DOC_KEY) != null) "Untitled.assembly.hxon" else null;
    try choosePath(save, suggestion, (path, message) -> {
      choosing = false;
      if (message != null) {
        fail(message);
        return;
      }
      changed();
      if (path != null) accepted(path);
    }) catch (failure:Exception) {
      choosing = false;
      fail(failure);
    }
  }

  internal function fail(failure:Any):Void {
    error = '$failure';
    changed();
  }
}

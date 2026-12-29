package app.core.workbench;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import haxeon.ui.editing.EditorDocument;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.scene.ProjectSceneId;
import std.document.DocumentVariant;

/** The session as a `DocumentLifecycleContributor` sees it. */
interface DocumentLifecycleSession extends DocumentSessionSurface {
  /** The manifest of the open design project, or null. */
  public function designProjectPath():Null<String>;
  public function isDirty():Bool;
  public function open(file:String):Void;
  public function syncFileWatch():Bool;
  /** Reads a design with the files it builds on. Null for a complete document. */
  public function readVariant(absolute:String):Result<Null<DocumentVariant>, String>;
  /** Records the files that now make up the open document. */
  public function adoptVariant(value:Null<DocumentVariant>):Void;
  /** Records the text the open design file now holds, or null for a variant. */
  public function adoptSavedSource(source:Null<String>):Void;
  /** Marks the document and its CAD state as matching the files on disk. */
  public function markSaved():Void;
  public function reportExternalChange(notice:Null<String>):Void;
}

/** State that belongs to one `EditorDocument` and is replaced with it, such as its sensors. */
interface DocumentBoundState extends std.Disposable {
  public final document:EditorDocument;
}

/** Files that changed on disk while a document was open. */
final class ExternalChanges {
  /** The file of the open document. */
  public final path:String;
  /** Whether events were lost, so any file may have changed. */
  public final rescan:Bool;
  final changed:Array<String>;

  public function new(path:String, changedPaths:Array<String>, rescan:Bool) {
    this.path = path;
    this.rescan = rescan;
    changed = [for (item in changedPaths) canonical(item)];
  }

  public function rootChanged():Bool return rescan || touches(path);

  public function touches(file:String):Bool return changed.contains(canonical(file));

  /** Whether `file` changed; a null file changes only with a rescan. */
  public function mayHaveChanged(file:Null<String>):Bool return rescan || (file != null && touches(file));

  /** Whether a file other than the document and `except` changed. */
  public function dependencyChanged(?except:String):Bool {
    if (rescan) return true;
    final root = canonical(path);
    final skipped = except == null ? null : canonical(except);
    return changed.any(item -> item != root && item != skipped);
  }

  /** The notice for an external edit that unsaved local changes are kept over. */
  public function keptLocalNotice():String
    return 'External edit in ${std.fs.Path.of(path).name()} (unsaved local changes preserved)';

  static function canonical(file:String):String {
    return switch std.fs.Files.canonical(file) {
      case Ok(found): found.toString();
      case Err(_): file;
    };
  }

  /** The directories holding `files`, each once. */
  public static function directoriesOf(files:Array<String>):Array<String> {
    final result:Array<String> = [];
    for (file in files) {
      final parent = std.fs.Path.of(file).parent()?.toString();
      if (parent != null && parent != "" && !result.contains(parent)) result.push(parent);
    }
    return result;
  }
}

/**
 * The kind of document a session has open, as the kit that owns it sees it. A kit overrides what its documents do
 * differently from a plain scene.
 */
interface OpenDocument {
  /** The design text of the document, carried across a development module reload. */
  public function source():String;
  /** Text typed but not applied, or null. */
  public function draft():Null<String> return null;
  public function restoreDraft(_draft:String):Void {}
  /** Whether the document reloads as a part rather than a design. */
  public function isPart():Bool return false;
  /** Whether the kit holds changes that the document history does not show. */
  public function hasUnsavedChanges():Bool return false;
  /** Checks that the document can be saved to `destination`, then hands its text to `write`. */
  public function save(destination:String, write:(String) -> Void):Void;
  /** The flattened text to export to `destination`. */
  public function resolvedSource(_destination:String):String
    throw Exception("Save As Resolved applies only to HXON design documents");
  /** The document became an untitled copy. */
  public function detachPath():Void {}

  public function assemblySceneId(occurrenceId:String):String return ProjectSceneId.of(occurrenceId);
  public function assemblyOccurrenceId(sceneId:String):Null<String> return ProjectSceneId.occurrence(sceneId);
  /** Null for the shell's part and sketch context. */
  public function workbenchContext(_files:Null<SceneFileDialogs>):Null<WorkbenchContext> return null;
  /** The document's own workbenches, or null for the standard ones. */
  public function workbenches():Null<WorkbenchRegistry> return null;
  public function owner():Null<WorkbenchDocumentOwner> return null;

  /** The directories to watch for changes to the document saved at `path`. */
  public function watchedDirectories(path:String):Array<String> return ExternalChanges.directoriesOf([path]);
  /** Reads `path` again, discarding local edits. */
  public function reloadFromDisk(_path:String):Bool return false;
  /** Takes over changes made on disk without clobbering local edits; true when something visible changed. */
  public function applyExternalChanges(_changes:ExternalChanges):Bool return false;
}

/** An overlay document of a design variant. */
typedef VariantDocumentSpec = {
  final path:String;
  final kind:String;
}

/**
 * What one kit does when a session saves, reloads, watches, or creates documents. Each session makes its own
 * contributors, which keep their state in `session.extensions`.
 */
interface DocumentLifecycleContributor {
  /** The open document, when it is one of this kit's. */
  public function openDocument(_session:DocumentLifecycleSession):Null<OpenDocument> return null;
  /** The source of a new document of `kind` ("part" or "building"), or null when another kit makes it. */
  public function documentTemplate(_kind:String, _name:Null<String>):Null<String> return null;
  /** A document made from `documentTemplate` was opened. */
  public function onDocumentCreated(_session:DocumentLifecycleSession, _kind:String):Void {}
  /** Replaces the overlay documents attached to `session`. Throws when one is invalid. */
  public function attachVariantDocuments(_session:DocumentLifecycleSession,
      _documents:Array<VariantDocumentSpec>):Void {}
  /** The checks of the scene artifact records this kit executes. */
  public function artifactValidators():Array<SceneArtifactExtensionValidator> return [];
}

/** The lifecycle contributors of one session, asked in the order their extensions were composed. */
final class DocumentLifecycleContributors {
  final contributors:Array<DocumentLifecycleContributor>;

  public function new(contributors:Array<DocumentLifecycleContributor>) this.contributors = contributors;

  public function openDocument(session:DocumentLifecycleSession):Null<OpenDocument> {
    for (contributor in contributors) {
      final found = contributor.openDocument(session);
      if (found != null) return found;
    }
    return null;
  }

  public function documentTemplate(kind:String, ?name:String):String {
    for (contributor in contributors) {
      final found = contributor.documentTemplate(kind, name);
      if (found != null) return found;
    }
    throw Exception('No extension makes a new $kind document');
  }

  public function documentCreated(session:DocumentLifecycleSession, kind:String):Void {
    for (contributor in contributors) contributor.onDocumentCreated(session, kind);
  }

  public function attachVariantDocuments(session:DocumentLifecycleSession,
      documents:Array<VariantDocumentSpec>):Void {
    for (contributor in contributors) contributor.attachVariantDocuments(session, documents);
  }

  public function artifactValidators():Array<SceneArtifactExtensionValidator> {
    final result:Array<SceneArtifactExtensionValidator> = [];
    for (contributor in contributors) {
      for (validator in contributor.artifactValidators()) result.push(validator);
    }
    return result;
  }
}

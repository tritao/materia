package app.core.project;

import app.core.ui.SceneEditSurface;
import haxeon.ui.editing.EditorDocument;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;

/**
 * Replaces the open document of a session with a generated or derived scene.
 * Implemented directly by `app.project.ProjectDocumentSession` without adapter wrappers.
 */
interface SceneInstallSurface extends DocumentSessionSurface {
  public function isDirty():Bool;
  public function installSceneRecords(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>,
      absolute:Null<String>, viewOnly:Bool = false):Void;
  public function installEmptyOverlay(absolute:Null<String>):Void;
  /** An empty document for `installViewScene`. */
  public function createViewDocument():EditorDocument;
  /** Opens a view-only scene of `records` as `document` and returns it. */
  public function installViewScene(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>,
      absolute:Null<String>, document:EditorDocument):SceneEditSurface;
}

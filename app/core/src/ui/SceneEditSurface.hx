package app.core.ui;

import app.core.ui.SceneRenderContributor.SceneRenderHost;
import materia.project.scene.SceneObjectData;

/** World pose of one assembly occurrence. */
typedef SceneOccurrenceTransform = {
  var id:String;
  var x:Float;
  var y:Float;
  var z:Float;
  var rotation:Array<Float>;
}

/**
 * The authoring operations a domain needs to add and change its scene objects.
 * Implemented directly by `app.scene.EditorScene` without adapter wrappers.
 */
interface SceneEditSurface extends SceneRenderHost {
  /** Whether the scene takes another object. */
  public function canCreate():Bool;
  /** Adds a default object of `kind`, after `configure` changed it, as one undoable edit. */
  public function createDefault(kind:String, prefix:String, label:String,
      ?configure:(SceneObjectData) -> Void):Bool;
  public function addSceneRecord(label:String, record:SceneObjectData):Bool;
  public function allocateSceneId(prefix:String):String;
  /** The saved form of one object, or null when there is none. */
  public function objectRecord(id:String):Null<SceneObjectData>;
  /** Replaces all records in one undoable edit that selects `selection`. */
  public function replaceRecordsWithUndo(label:String, after:Array<SceneObjectData>, selection:String,
      cost:Int):Bool;
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>;
  public function setAssemblyOccurrenceTransforms(transforms:Array<SceneOccurrenceTransform>):Void;
  public function refreshSelectionRevision():Void;
}

package app.core.ui;

import app.core.editor.ObjectKindRegistry;
import app.core.ui.ViewportSketchLayer.SketchPlaneView;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.FontCollection;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import materia.spatial.ConvexHullVertices.CollisionHullResult;

/**
 * What the editor shell needs from the kit that models parts and sketches on one scene. A modeling kit puts one in
 * `scene.extensions` when the scene is built; a scene without one has no modeled objects.
 */
interface SceneModelingSurface {
  // ---- Part documents ----
  /** The part of a part document, or null for any other scene. */
  public function partDocument():Null<ScenePartDocument>;

  // ---- Object models ----
  /** A model for an object of a modeled kind, from its saved form or, without one, from its dimensions. */
  public function createModel(kinds:ObjectKindRegistry, kind:String, saved:Null<String>, width:Float, height:Float,
      depth:Float):SceneObjectModel;
  /** A copy of the models by object id. */
  public function models():Map<String, SceneObjectModel>;
  public function attachModel(id:String, model:SceneObjectModel):Void;
  /** Replaces the models by object id; the caller closes those it drops. */
  public function adoptModels(models:Map<String, SceneObjectModel>):Void;
  public function closeModels():Void;
  public function savedModel(id:String):String;
  /** Resizes a modeled object as one undoable edit. */
  public function resizeModel(id:String, width:Float, height:Float, depth:Float):Void;
  public function modelFaceGeometry(id:String, face:Int):Null<GeometryData>;
  /** Continues refining published meshes; true while another frame is needed. */
  public function advanceMeshRefinement():Bool;
  public function isModeledPart(id:String):Bool;
  public function hasCollisionBody(id:String):Bool;
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>;
  public function collisionHull(id:String):CollisionHullResult;

  // ---- Model history ----
  public function featureCount(id:String):Int;
  public function featureName(id:String, index:Int):String;
  /** Remembers the recorded steps of a generated part, so that it can be rolled back later. */
  public function registerHistory(id:String, document:String, centre:Array<Float>, metresPerUnit:Float):Void;
  public function clearHistories():Void;

  // ---- Faces and edges ----
  public function clearSelectedFace():Void;
  /**
   * The selected face, to find again after the scene is rebuilt: the result selects it in the object's new model and
   * returns its index, or -1. Null without a selected face.
   */
  public function captureFaceSelection():Null<(id:String) -> Int>;
  public function setPartEdges(mesh:Null<GeometryData>, indices:Array<Int>):Void;
  public function selectFaceHit(id:String, face:Int, x:Float, y:Float):Void;
  public function hasSourceOccurrence(id:String):Bool;
  public function faceName(id:String, index:Int):Null<String>;

  // ---- Sketching ----
  public function hasActiveSketchEdit():Bool;
  /** The object whose sketch is open, or null. */
  public function sketchObjectId():Null<String>;
  public function cancelSketchEdit():Bool;
  public function sketchUndo():Bool;
  public function sketchRedo():Bool;
  public function canSketchUndo():Bool;
  public function canSketchRedo():Bool;
  /** Changes with the sketch draft, and with the active tool's preview: the viewport repaints for both. */
  public function sketchRevision():Int;
  public function sketchPreviewRevision():Int;
  public function sketchPlaneView():Null<SketchPlaneView>;
  /** The command scope that is active while a sketch is open. */
  public function sketchCommandScope():String;
  public function setSketchRefusedListener(listener:(String) -> Void):Void;
  public function markSaved():Void;
  public function hasUnsavedSketchDraftChanges():Bool;
  /** Stores the open sketch draft on its owner's record. */
  public function saveSketchDraft(records:Array<SceneObjectData>):Void;

  // ---- Display ----
  public function displayModeLabel():String;
  public function cycleDisplayMode():Void;
  /** The sketch drawing of one 3D view. */
  public function createViewportLayer(camera:PerspectiveCamera, fonts:FontCollection):ViewportSketchLayer;
}

/** Extension slot of a scene's `SceneModelingSurface`. */
class SceneModelingSurfaces {
  public static final KEY = ExtensionKey<SceneModelingSurface>("scene.modeling-surface",
    raw -> raw as? SceneModelingSurface);

  public static function existing(scene:SceneSurface):Null<SceneModelingSurface>
    return scene.extensions.get(KEY);

  public static function of(scene:SceneSurface):SceneModelingSurface
    return existing(scene) ?? throw "The scene's modeling surface is not built yet";
}

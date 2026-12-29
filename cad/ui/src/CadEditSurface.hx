package materia.cad.ui;

import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.scene.CadSessionModel;
import materia.spatial.ConvexHullVertices.CollisionHullResult;

/** The CAD models of a scene and their undoable edits, for domains that build on CAD parts. */
interface CadEditSurface {
  public function cadModelFor(id:String):Null<CadSessionModel>;
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool;
}

/** Read-only CAD part and collision queries exposed to simulation adapters without referencing `SceneCadAdapter`. */
interface CadSceneQueries {
  public function isCadPart(id:String):Bool;
  public function hasCollisionBody(id:String):Bool;
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>;
  public function cadCollisionHull(id:String):CollisionHullResult;
}

class CadEditSurfaces {
  public static final KEY = ExtensionKey<CadEditSurface>("cad.edit-surface", raw -> raw as? CadEditSurface);
  public static final QUERIES_KEY = ExtensionKey<CadSceneQueries>("cad.scene-queries",
    raw -> raw as? CadSceneQueries);

  public static function queries(scene:SceneSurface):CadSceneQueries
    return scene.extensions.get(QUERIES_KEY) ?? throw "The scene's cad surface is not built yet";
}

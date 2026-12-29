package app.core.ui;

import app.core.ui.SceneRenderContributor.SceneRenderHost;
import materia.project.Appearance;
import materia.project.SceneSourceMap.SceneSourceFeature;
import materia.scene.Geometry;
import materia.scene.GeometryData;
import materia.scene.Material;
import materia.scene.MaterialData;
import materia.scene.Transform;

/** What detail overlays need to know about one scene object. */
typedef SceneDetailItem = {
  final id:String;
  final kind:String;
  final red:Float;
  final green:Float;
  final blue:Float;
  final appearance:Null<Appearance>;
  final meshSnapshot:Null<String>;
  /** Whether the object's kind is a CAD part. */
  final cad:Bool;
}

/**
 * What overlays drawn on top of object geometry read from a scene.
 * Implemented directly by `app.scene.EditorScene` without adapter wrappers.
 */
interface SceneDetailSurface extends SceneRenderHost {
  public var contentRevision(default, never):Int;
  public var sourceSelection:Null<() -> Array<SceneSourceFeature>>;
  public function detailItems():Array<SceneDetailItem>;
  public function detailItem(id:String):Null<SceneDetailItem>;
  public function previewGeometry(snapshot:String):GeometryData;
  public function objectGeometry(id:String):Geometry;
  public function objectWorldTransform(id:String):Transform;
  public function itemMaterial(item:SceneDetailItem):MaterialData;
  public function presentationHighlightMaterial():Material;
}

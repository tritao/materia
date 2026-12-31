package app.core.ui;

import materia.scene.GeometryData;

/** The editable model behind one scene object, owned by the modeling kit that created it. */
interface SceneObjectModel {
  /** The saved form of the model. */
  public function encode():String;
  public function geometry():GeometryData;
  public function close():Void;
}

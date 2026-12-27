package app.simulation;

import nativekit.scene.GeometryData;

/** Complete sheet geometry for one captured frame; later captures never mutate these meshes. */
class SheetStockPresentation {
  public final id:String;
  public final meshes:Array<GeometryData>;

  public function new(id:String, meshes:Array<GeometryData>) {
    this.id = id;
    this.meshes = meshes.copy();
  }
}

package materia.machine.process.pressbrake;

import nativekit.scene.GeometryData;

/** Complete sheet geometry for one captured frame; later captures never mutate these meshes. */
class SheetStockPresentation {
  public final meshes:Array<GeometryData>;

  public function new(public final id:String, meshes:Array<GeometryData>) {
    this.meshes = meshes.copy();
  }
}

package materia.sim.runtime;

import materia.scene.GeometryData;

/** Complete object geometry for one captured frame; later captures never mutate these meshes. */
class GeometryOverlay {
  public final meshes:Array<GeometryData>;

  public function new(public final id:String, meshes:Array<GeometryData>) {
    this.meshes = meshes.copy();
  }
}

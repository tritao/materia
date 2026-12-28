package app.scene;

import materia.project.PatternTexture;
import nativekit.scene.GeometryData;

/** The geometry a scene's objects refer to by their `meshSnapshot`, and the printed-pattern textures of the same keys. */
class GeneratedMeshes {
  public final geometry:Map<String, GeometryData>;
  public final textures:Map<String, PatternTexture>;

  public function new(?geometry:Map<String, GeometryData>, ?textures:Map<String, PatternTexture>) {
    this.geometry = geometry ?? Map();
    this.textures = textures ?? Map();
  }
}

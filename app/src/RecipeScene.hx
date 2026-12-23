package app;

import app.RecipeProject.RecipeProjection;
import nativekit.scene.GeometryData;

class RecipeScene {
  public static function objectId(id:String):String return "recipe:" + id;

  /** Instance shapes already include the mate solution in millimetres. */
  public static function prepare(view:RecipeProjection, generation:Int):{
    records:Array<SceneObjectData>,
    meshes:Map<String, GeometryData>
  } {
    final records:Array<SceneObjectData> = [];
    final meshes = new Map<String, GeometryData>();
    final source = view.source;
    for (block in source.document.roots[0].children) if (source.binding.isMember(block.kind)
      || block.kind == "linkedPart") {
      final id = block.id ?? throw new Exception("Missing occurrence ID");
      records.push(CadSceneGeometry.preview(view.shape(id), objectId(id), block.labels[0],
        "recipe:" + generation + ":" + id, meshes));
    }
    if (records.length == 0) throw new Exception("No component occurrences to display");
    return {records: records, meshes: meshes};
  }
}

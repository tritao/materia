package machinekit.recipe.ui;

import cadkit.scene.CadSceneGeometry;
import machinekit.authoring.LinkedPartSuppression;
import machinekit.recipe.ui.RecipeProject.RecipeProjection;
import nativekit.scene.GeometryData;
import projectkit.scene.SceneObjectData;

/** Scene records of a recipe revision, and the meshes they name. */
typedef RecipeSceneData = {
  final records:Array<SceneObjectData>;
  final meshes:Map<String, GeometryData>;
}

class RecipeScene {
  public static function objectId(id:String):String return "recipe:" + id;

  /** Instance shapes already include the mate solution in millimetres. */
  public static function prepare(view:RecipeProjection, generation:Int):RecipeSceneData {
    final records:Array<SceneObjectData> = [];
    final meshes = Map<String, GeometryData>();
    final source = view.source;
    for (block in source.document.roots[0].children) {
      if (source.binding.isMember(block.kind)
        || block.kind == "linkedPart") {
        final id = block.id ?? throw Exception("Missing occurrence ID");
        if (block.kind == "linkedPart" && LinkedPartSuppression.suppressed(source, id)) continue;
        records.push(CadSceneGeometry.preview(view.shape(id), objectId(id), block.labels[0],
          "recipe:" + generation + ":" + id, meshes));
      }
    }
    // Generated copies have no block of their own. Their paths sit under the block that made them.
    final assembly = view.assembly;
    if (assembly != null) {
      for (entry in assembly.occurrences()) {
        if (entry.source.id == entry.occurrenceId) continue;
        final id = entry.occurrenceId;
        records.push(CadSceneGeometry.preview(view.shape(id), objectId(id),
          view.occurrenceInstance(entry.path).name, "recipe:" + generation + ":" + id, meshes));
      }
    }
    if (records.length == 0) throw Exception("No component occurrences to display");
    return {records: records, meshes: meshes};
  }
}

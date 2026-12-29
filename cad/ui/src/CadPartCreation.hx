package materia.cad.ui;

import materia.cad.scene.CadModelDimensions;
import materia.project.scene.SceneObjectData;
import std.fs.Path;

/** Creation helpers for authored CAD scene objects. */
class CadPartCreation {
  /** Import a STEP file into a new `cad-step` scene record, closing the transient model before returning. */
  public static function importStepRecord(id:String, path:String, ?labelOverride:String,
      ?configure:(CadImportedModel) -> Void):SceneObjectData {
    final model = CadImportedModel.create(path);
    var graph:String;
    var dimensions:CadModelDimensions;
    {
      defer model.close();
      if (configure != null) configure(model);
      graph = model.encode();
      dimensions = model.sceneDimensions();
    }
    final fileName = Path.of(path).name();
    final pair = fileName.splitOnceLast(".");
    var sourceName:String;
    if (labelOverride != null) {
      sourceName = labelOverride;
    } else if (pair == null || pair.before == "") {
      sourceName = fileName;
    } else {
      sourceName = pair.before;
    }
    return SceneObjectData {
      id,
      label = sourceName,
      type = "cad-step",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = dimensions.width,
      height = dimensions.height,
      depth = dimensions.depth,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.72,
      green = 0.74,
      blue = 0.78,
      visible = true,
      cadGraph = graph
    };
  }
}

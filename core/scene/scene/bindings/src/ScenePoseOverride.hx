package materia.scene;

/** World-space pose override applied to a named scene object in a render or pick view. */
typedef ScenePoseOverride = {
  var id:String;
  var position:Array<Float>;
  var rotation:Array<Float>;
}

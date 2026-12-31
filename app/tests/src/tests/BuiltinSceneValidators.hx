package tests;

import app.desktop.BuiltinWorkbenches;
import app.persistence.SceneCodec;
import materia.project.scene.SceneObjectValidator;

/** Scene object validators contributed by `BuiltinWorkbenches.defaultBundle()` for tests. */
class BuiltinSceneValidators {
  public static function all():Array<SceneObjectValidator>
    return SceneCodec.composeValidators(BuiltinWorkbenches.defaultBundle().objectValidators());
}

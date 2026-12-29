package app.persistence;

import materia.project.scene.SceneObjectValidator;
import std.collections.ReadonlyArray;

/**
 * Core domain-agnostic `SceneObjectValidator` set used by `SceneCodec` when callers do not supply
 * extension validators. Vertical object families register their own validators via
 * `EditorPluginBundle.withObjectValidator`.
 */
class SceneObjectValidators {
  public static inline final RECTANGLE_KIND:String = "rectangle";

  /** The core scene object validators in default registration order. */
  public static function defaults():Array<SceneObjectValidator> return [rectangle()];

  /** The core validators followed by any additional domain/plugin validators. */
  public static function withExtra(extra:ReadonlyArray<SceneObjectValidator>):Array<SceneObjectValidator> {
    final result = defaults();
    for (validator in extra) result.push(validator);
    return result;
  }

  /** Core editor primitive rectangle. */
  public static function rectangle():SceneObjectValidator return {kinds: [RECTANGLE_KIND]};
}

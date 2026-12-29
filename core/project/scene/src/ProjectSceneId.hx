package materia.project.scene;

/** Scene ids of a project's generated occurrences: the occurrence id in the `project:` namespace. */
class ProjectSceneId {
  public static inline final PREFIX:String = "project:";

  /** The scene id of a project occurrence. */
  public static function of(occurrence:String):String return PREFIX + occurrence;

  /** The project occurrence a scene id names, or null for an id outside the project's namespace. */
  public static function occurrence(sceneId:String):Null<String>
    return sceneId.startsWith(PREFIX) ? sceneId.removePrefix(PREFIX) : null;

  /** Whether a scene id names a project occurrence. */
  public static function isProject(sceneId:String):Bool return sceneId.startsWith(PREFIX);
}

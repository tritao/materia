package app;

/** Scene ids of a project's generated occurrences: the occurrence id in the `project:` namespace. */
class ProjectSceneId {
  public static inline var PREFIX:String = "project:";

  /** The scene id of a project occurrence. */
  public static function of(occurrence:String):String return PREFIX + occurrence;

  /** The project occurrence a scene id names, or null for an id outside the project's namespace. */
  public static function occurrence(sceneId:String):Null<String>
    return StringTools.startsWith(sceneId, PREFIX) ? sceneId.substr(PREFIX.length) : null;

  /** Whether a scene id names a project occurrence. */
  public static function isProject(sceneId:String):Bool return StringTools.startsWith(sceneId, PREFIX);
}

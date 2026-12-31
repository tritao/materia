package app.core.project;

import materia.project.scene.ProjectSceneId;

/** Scene object IDs that show an occurrence of an assembly, from a project or a blueprint. */
class AssemblySceneIds {
  public static inline final BLUEPRINT_PREFIX:String = "blueprint:";

  public static function isAssemblyObject(id:String):Bool
    return ProjectSceneId.isProject(id) || id.startsWith(BLUEPRINT_PREFIX);

  /** The assembly occurrence a scene object shows. */
  public static function occurrenceId(id:String):String {
    if (ProjectSceneId.isProject(id)) return id.removePrefix(ProjectSceneId.PREFIX);
    if (id.startsWith(BLUEPRINT_PREFIX)) return id.removePrefix(BLUEPRINT_PREFIX);
    return id;
  }
}

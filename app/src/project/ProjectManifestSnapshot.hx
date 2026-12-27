package app.project;

import materia.project.FileAccess;
import projectkit.authoring.ProjectModel.ProjectGenerator;
import projectkit.scene.ProjectVariants;
import std.fs.Files;

/** Pins the reviewed manifest. Generator code and its dependencies still require a trusted project. */
class ProjectManifestSnapshot {
  public final path:String;
  public final generator:ProjectGenerator;
  final source:String;

  public function new(file:String) {
    path = FileAccess.canonical(file).toString();
    source = FileAccess.readText(path);
    generator = ProjectVariants.parse(source);
  }

  public function verify(file:String):Void {
    if (FileAccess.canonical(file).toString() != path || FileAccess.readText(path) != source)
      throw new Exception("Project manifest changed. Open the project again to review it.");
  }

  public function describe(?variant:String):String {
    final plan = MateriaProjectRunner.executionRequirement(path, variant, this);
    return path + " · " + plan.entrypoint + " (" + plan.module + ")";
  }
}

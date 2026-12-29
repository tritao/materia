package app.persistence;

import materia.project.FileAccess;
import materia.project.authoring.ProjectModel.ProjectGenerator;
import materia.project.scene.ProjectVariants;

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
      throw Exception("Project manifest changed. Open the project again to review it.");
  }

  public function describe(?variant:String):String {
    final entry = ProjectVariants.resolve(generator, variant);
    return path + " · " + entry.id + " (" + entry.module + ")";
  }
}

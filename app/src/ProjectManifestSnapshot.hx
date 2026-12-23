package app;

import projectkit.authoring.ProjectModel.ProjectGenerator;
import std.fs.Files;

/** Pins the reviewed manifest. Generator code and its dependencies still require a trusted project. */
class ProjectManifestSnapshot {
  public final path:String;
  public final generator:ProjectGenerator;
  final source:String;

  public function new(file:String) {
    path = Files.canonical(file).unwrap().toString();
    source = Files.readText(path).unwrap();
    generator = ProjectVariants.parse(source);
  }

  public function verify(file:String):Void {
    if (Files.canonical(file).unwrap().toString() != path || Files.readText(path).unwrap() != source)
      throw new Exception("Project manifest changed. Open the project again to review it.");
  }

  public function describe(?variant:String):String {
    final plan = MateriaProjectRunner.executionRequirement(path, variant, this);
    return path + " · " + plan.entrypoint + " (" + plan.module + ")";
  }
}

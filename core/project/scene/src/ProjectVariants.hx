package materia.project.scene;

import materia.project.FileAccess;
import materia.project.authoring.ProjectModel.ProjectEntry;
import materia.project.authoring.ProjectModel.ProjectGenerator;
import materia.project.authoring.ProjectReader;

typedef ProjectVariant = materia.project.authoring.ProjectModel.ProjectVariant;

/** Select a validated generator configuration or study independently of runtime missions. */
class ProjectVariants {
  public static function parse(source:String):ProjectGenerator {
    return switch ProjectReader.parseGenerator(source) {
      case Ok(build): build;
      case Err(reason): throw Exception(reason);
    };
  }

  public static function read(path:String):Array<ProjectVariant>
    return parse(FileAccess.readText(path)).variants;

  public static function selected(root:ProjectGenerator, requested:Null<String>):Null<ProjectVariant> {
    final id = requested ?? root.defaultVariant;
    if (id == null) return null;
    for (variant in root.variants) {
      if (variant.id == id) return variant;
    }
    throw Exception('Unknown project variant "$id"');
  }

  public static function entrypoint(root:ProjectGenerator, requested:Null<String>):String {
    return selected(root, requested)?.entrypoint ?? root.defaultEntrypoint;
  }

  public static function resolve(root:ProjectGenerator, requested:Null<String>):ProjectEntry {
    final id = entrypoint(root, requested);
    return root.entrypoints.find(entry -> entry.id == id) ?? throw Exception("Missing entrypoint " + id);
  }
}

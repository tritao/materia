package app;

import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectFiles.LinkedDocument;
import projectkit.authoring.ProjectModel.ProjectLink;
import std.fs.Files;
import std.fs.Path;

/** The shared navigation context for design tabs. Live edits belong to the tabs. */
class DesignProject {
  public final path:String;
  public final name:String;
  public final links:Array<ProjectLink>;
  final directory:Path;
  final source:String;

  function new(file:Path, files:ProjectFiles, links:Array<ProjectLink>) {
    path = file.toString();
    directory = file.parent() ?? throw new Exception("Missing project directory");
    name = files.model.name;
    source = files.source;
    this.links = links;
  }

  /** A generator must continue through the caller's normal execution approval path. */
  public static function inspect(file:String):Null<DesignSelection> {
    final absolute = Files.canonical(file).unwrap();
    final files = ProjectFiles.open(absolute).unwrap();
    return switch files.model.content {
      case Generator(_): null;
      case Documents(root, links):
        final project = new DesignProject(absolute, files, links);
        final item = files.byId(root.id) ?? throw new Exception("Missing project root");
        {
          project:project, item:item
        };
    };
  }

  public function location(link:ProjectLink):String return directory.join(link.source).toString();

  /** Reopen closed designs from bounded reads. Never replace a live tab with this disk copy. */
  public function read(id:String):DesignSelection {
    return {project: this, item: ProjectFiles.reopen(Path.of(path), source, id).unwrap()};
  }
}

typedef DesignSelection = {
  final project:DesignProject;
  final item:LinkedDocument;
}

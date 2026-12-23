package app;

import projectkit.authoring.ProjectEdit;
import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectFiles.LinkedDocument;
import projectkit.authoring.ProjectModel.DocumentKind;
import projectkit.authoring.ProjectModel.ProjectLink;
import std.Observable;
import std.fs.Files;
import std.fs.Path;

/** The shared navigation context for design tabs. Live edits belong to the tabs. */
class DesignProject implements Observable {
  public final path:String;
  public final name:String;
  public var links(default, null):Array<ProjectLink>;
  final directory:Path;
  public var rootId(default, null):String;
  @:unobservable var source:String;

  function new(file:Path, files:ProjectFiles, rootId:String, links:Array<ProjectLink>) {
    path = file.toString();
    directory = file.parent() ?? throw new Exception("Missing project directory");
    name = files.model.name;
    source = files.source;
    this.rootId = rootId;
    this.links = links;
  }

  /** A generator must continue through the caller's normal execution approval path. */
  public static function inspect(file:String):Null<DesignSelection> {
    final absolute = Files.canonical(file).unwrap();
    return selection(absolute, ProjectFiles.open(absolute).unwrap());
  }

  static function selection(absolute:Path, files:ProjectFiles):Null<DesignSelection> {
    return switch files.model.content {
      case Generator(_): null;
      case Documents(root, links):
        final project = new DesignProject(absolute, files, root.id, links);
        final item = files.byId(root.id) ?? throw new Exception("Missing project root");
        {
          project: project, item: item
        };
    };
  }

  public function location(link:ProjectLink):String return directory.join(link.source).toString();

  public static function designName(file:Path):String {
    final name = file.name();
    final suffix = name.endsWith(".part.hxd") ? ".part.hxd" : ".hxd";
    final end = name.findLast(suffix);
    return end == null ? name : name.slice(name.startIndex(), end);
  }

  public static function create(destination:Path, start:ProjectStart):DesignSelection {
    final parent = destination.parent() ?? throw new Exception("Choose a project folder");
    final folder = Files.canonical(parent).unwrap();
    final name = destination.name();
    final suffix = ".project.hxd";
    final end = name.findLast(suffix);
    final title = name.endsWith(suffix) && end != null ? name.slice(name.startIndex(), end) : name;
    final path = folder.join(title + suffix);
    final files = switch start {
      case Existing(design):
        final file = Files.canonical(design).unwrap();
        final source = relativeTo(folder, file)
          ?? throw new Exception("Save the project in the design folder or one of its parent folders.");
        ProjectFiles.create(path, title, designName(file), source).unwrap();
      case Template(kind):
        ProjectFiles.create(path, title, title, title + extension(kind), template(kind)).unwrap();
    };
    return selection(path, files) ?? throw new Exception("Expected a design project");
  }

  public static function extension(kind:DocumentKind):String {
    return switch kind {
      case Building: ".building.hxd";
      case Assembly: ".assembly.hxd";
      case Part: ".part.hxd";
    };
  }

  static function template(kind:DocumentKind):String {
    return switch kind {
      case Building: archkit.Authoring.template("Empty").unwrap().binding.document.source;
      case Assembly: Embed.text("../templates/motor.assembly.hxd");
      case Part: Embed.text("../../core/cadkit/examples/lug.part.hxd");
    };
  }

  public static function newDocument(kind:DocumentKind, title:String):ProjectEdit {
    return CreateLink(title, title + extension(kind), template(kind));
  }

  public function relativeSource(file:Path):Null<String> return relativeTo(directory, file);

  static function relativeTo(directory:Path, file:Path):Null<String> {
    final base = directory.toString();
    final prefix = base.endsWith("/") ? base : base + "/";
    final path = file.toString();
    return path.startsWith(prefix) ? path.slice(prefix.endIndex()) : null;
  }

  internal function edit(change:ProjectEdit):Null<DesignSelection> {
    final files = ProjectFiles.edit(Path.of(path), source, change).unwrap();
    switch files.model.content {
      case Documents(root, updated):
        source = files.source;
        rootId = root.id;
        links = updated;
      case Generator(_): throw new Exception("Expected a design project");
    }
    return switch change {
      case CreateLink(_, file, _):
        final item = files.documents.find(candidate -> candidate.link.source == file)
          ?? throw new Exception("Missing created design");
        {
          project: this, item: item
        };
      default: null;
    };
  }

  /** Reopen closed designs from bounded reads. Never replace a live tab with this disk copy. */
  public function read(id:String, ?revision:std.document.Document):DesignSelection {
    return {project: this, item: ProjectFiles.reopen(Path.of(path), source, id, revision).unwrap()};
  }
}

typedef DesignSelection = {
  final project:DesignProject;
  final item:LinkedDocument;
}

enum ProjectStart {
  Existing(design:Path);
  Template(kind:DocumentKind);
}

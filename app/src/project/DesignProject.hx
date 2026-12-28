package app.project;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import machinekit.component.ComponentRegistry;
import machinekit.component.ComponentType;
import machinekit.recipe.ui.RecipeHostSurface.RecipeDesignSurface;
import machinekit.recipe.ui.RecipeProject;
import materia.project.FileAccess;
import projectkit.authoring.ProjectEdit;
import projectkit.authoring.ProjectFiles;
import projectkit.authoring.ProjectFiles.LinkedDocument;
import projectkit.authoring.ProjectModel.DocumentKind;
import projectkit.authoring.ProjectModel.ProjectLink;
import projectkit.authoring.ProjectModel.ProjectVariant;
import std.Observable;
import std.fs.Files;
import std.fs.Path;

/** The shared navigation context for design tabs. Live edits belong to the tabs. */
class DesignProject implements RecipeDesignSurface implements Observable {
  /** Document session extension slot key storing the shared design project context. */
  public static final DOC_KEY = ExtensionKey<DesignProject>("project.design-project",
    raw -> raw as? DesignProject);

  public final path:String;
  public final name:String;
  final directory:Path;
  @:unobservable var source:String;
  public private(set) var defaultVariant:Null<String>;
  public private(set) var variants:Array<ProjectVariant>;

  function new(file:Path, files:ProjectFiles, public private(set) var rootId:String,
      public private(set) var links:Array<ProjectLink>) {
    path = file.toString();
    directory = file.parent() ?? throw Exception("Missing project directory");
    name = files.model.name;
    source = files.source;
    defaultVariant = files.model.defaultVariant;
    variants = files.model.variants.copy();
  }

  /** A generator must continue through the caller's normal execution approval path. */
  public static function inspect(file:String):Null<DesignSelection> {
    final absolute = FileAccess.canonical(file);
    return selection(absolute, files(ProjectFiles.open(absolute), 'Could not open $absolute'));
  }

  static function selection(absolute:Path, files:ProjectFiles):Null<DesignSelection> {
    return switch files.model.content {
      case Generator(_): null;
      case Documents(root, links):
        final project = DesignProject(absolute, files, root.id, links);
        final item = files.byId(root.id) ?? throw Exception("Missing project root");
        {
          project: project, item: item
        };
    };
  }

  public function location(link:ProjectLink):String return directory.join(link.source).toString();

  public static function designName(file:Path):String {
    final name = file.name();
    return name.endsWith(".part.hxon") ? name.removeSuffix(".part.hxon") : name.removeSuffix(".hxon");
  }

  public static function create(destination:Path, start:ProjectStart):DesignSelection {
    final parent = destination.parent() ?? throw Exception("Choose a project folder");
    final folder = FileAccess.canonical(parent);
    final name = destination.name();
    final suffix = ".project.hxon";
    final title = name.removeSuffix(suffix);
    final path = folder.join(title + suffix);
    final files = switch start {
      case Existing(design):
        final file = FileAccess.canonical(design);
        final source = relativeTo(folder, file)
          ?? throw Exception("Save the project in the design folder or one of its parent folders.");
        files(ProjectFiles.create(path, title, designName(file), source), 'Could not create $path');
      case Template(kind):
        files(ProjectFiles.create(path, title, title, title + extension(kind), template(kind)),
          'Could not create $path');
    };
    return selection(path, files) ?? throw Exception("Expected a design project");
  }

  public static function extension(kind:DocumentKind):String {
    return switch kind {
      case Building: ".building.hxon";
      case Assembly: ".assembly.hxon";
      case Part: ".part.hxon";
    };
  }

  static function files(result:std.Result<ProjectFiles, String>, failure:String):ProjectFiles return switch result {
    case Ok(files): files;
    case Err(reason): throw Exception('$failure: $reason');
  };

  /** The source of the building template `name`. */
  internal static function buildingTemplate(name:String):String return switch archkit.Authoring.template(name) {
    case Ok(plan): plan.binding.document.source;
    case Err(reason): throw Exception('Could not make the "$name" building: $reason');
  };

  static function template(kind:DocumentKind):String {
    return switch kind {
      case Building: buildingTemplate("Empty");
      case Assembly: Embed.text("../../templates/motor.assembly.hxon");
      case Part: Embed.text("../../../core/cadkit/examples/lug.part.hxon");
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
    final edited = files(ProjectFiles.edit(Path.of(path), source, change), 'Could not edit $path');
    switch edited.model.content {
      case Documents(root, updated):
        source = edited.source;
        rootId = root.id;
        links = updated;
        defaultVariant = edited.model.defaultVariant;
        variants = edited.model.variants.copy();
      case Generator(_): throw Exception("Expected a design project");
    }
    return switch change {
      case CreateLink(_, file, _):
        final item = edited.documents.find(candidate -> candidate.link.source == file)
          ?? throw Exception("Missing created design");
        {
          project: this, item: item
        };
      default: null;
    };
  }

  /** Extra files behind the current linked variants. History only needs their paths to detect a save. */
  internal static function variantFiles(item:LinkedDocument):Array<String> return RecipeProject.layerFiles(item);

  public function readLinked(id:String, ?revision:std.document.Document):LinkedDocument return read(id, revision).item;

  public function publishesFamily(link:ProjectLink):Bool return ProjectFamilies.isLinkPublished(this, link);

  public function familyType(link:ProjectLink, source:String):Result<Null<ComponentType>, String> {
    final family = try ProjectFamilies.resolveFamily(source, link.family);
    if (family == null) return Ok(null);
    return Ok(try ProjectFamilies.bind(this, link.id, source, family));
  }

  public function familyRegistry(document:std.document.Document, parts:Map<String, String>):Null<ComponentRegistry>
    return ProjectFamilies.registry(this, document, parts);

  /** Reopen closed designs from bounded reads. Never replace a live tab with this disk copy. */
  public function read(id:String, ?revision:std.document.Document):DesignSelection {
    return {project: this, item: switch ProjectFiles.reopen(Path.of(path), source, id, revision) {
      case Ok(found): found;
      case Err(reason): throw Exception('Could not reopen "$id" of $path: $reason');
    }
    };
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

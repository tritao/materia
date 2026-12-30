package materia.project.authoring;

/** A validated declaration. No runtime, filesystem or editor state. */
class ProjectModel {
  public final version:Int;
  /** Declarative variants on a document project (or mirrored generator variants). */
  public final variants:Array<ProjectVariant>;

  internal function new(public final name:String, public final content:ProjectContent,
      public final ?defaultVariant:String, ?variants:Array<ProjectVariant>) {
    this.version = 1;
    this.variants = variants ?? [];
  }

  @:processWide("compiled regexes, which threads may share: their lazily built automata guard their own state")
  static final patterns = ProjectPatterns();

  internal static function isValidId(value:String):Bool return patterns.validId.matchesWhole(value);

  internal static function isValidKind(value:String):Bool return patterns.validKind.matchesWhole(value);

  internal static function pattern(source:String):std.regex.Regex return switch std.regex.Regex.compile(source) {
    case Ok(regex): regex;
    case Err(error): throw Exception('Invalid pattern "$source": $error');
  };

  /**
   * Resolve a declarative variant on a document project, returning its root document and attached
   * overlay documents. When `variantId` is omitted, uses `defaultVariant` if declared, otherwise
   * falls back to the project's default `root` with no attachments.
   */
  public function resolveVariant(?variantId:String):Result<ResolvedProjectVariant, String> {
    return switch content {
      case Generator(_):
        Err('Project "$name" is a generator project; declarative variant resolution requires a document project');
      case Documents(defaultRoot, links):
        final requested = variantId ?? defaultVariant;
        if (requested == null) {
          return Ok({variant: null, root: defaultRoot, attachments: []});
        }
        final selected = variants.find(v -> v.id == requested);
        if (selected == null) return Err('Unknown variant "$requested" in project "$name"');
        final rootLink = if (selected.root == null) {
          defaultRoot;
        } else {
          final targetId = selected.root;
          final found = links.find(link -> link.id == targetId);
          if (found == null) return Err('Variant "${selected.id}" references unknown root document #$targetId');
          found;
        };
        final attachments:Array<ProjectLink> = [];
        for (docId in selected.documents) {
          final found = links.find(link -> link.id == docId);
          if (found == null) return Err('Variant "${selected.id}" references unknown document #$docId');
          attachments.push(found);
        }
        Ok({variant: selected, root: rootLink, attachments: attachments});
    };
  }

  /**
   * Resolve a declarative variant on a document project along with its resolved root document path
   * relative to `projectPath`.
   */
  public function resolveRootPath(projectPath:String, ?variantId:String):Result<ResolvedProjectRoot, String> {
    final resolved = try resolveVariant(variantId);
    return Ok({
      variant: resolved.variant,
      root: resolved.root,
      attachments: resolved.attachments,
      rootPath: resolveDocumentPath(projectPath, resolved.root.source)
    });
  }

  /** Resolve a document `source` path declared in `projectPath` relative to the project's parent directory. */
  public static function resolveDocumentPath(projectPath:String, source:String):String {
    final target = std.fs.Path.of(source);
    if (target.isAbsolute()) return source;
    final parent = std.fs.Path.of(projectPath).parent();
    return parent == null || parent.toString() == "" ? source : parent.join(source).toString();
  }

  internal static function generator(name:String, build:ProjectGenerator):Result<ProjectModel, String> {
    final entries = Map<String, Bool>();
    for (entry in build.entrypoints) {
      final id = entry.id;
      if (!patterns.validId.matchesWhole(id) || entries.exists(id)) return Err("Invalid or duplicate entrypoint " + id);
      for (part in entry.module.split(".")) {
        if (!patterns.identifier.matchesWhole(part)) return Err("Invalid module for " + id);
      }
      if (!patterns.identifier.matchesWhole(entry.method)) return Err("Invalid function for " + id);
      if (entry.reconcilesSavedRecipe
        && !entry.documentInput) {
        return Err(id + ": reconcilesSavedRecipe requires documentInput");
      }
      entries.set(id, true);
    }
    if (!entries.exists(build.defaultEntrypoint)) return Err("Unknown defaultEntrypoint " + build.defaultEntrypoint);
    final variants = Map<String, Bool>();
    for (variant in build.variants) {
      final id = variant.id;
      if (!patterns.validId.matchesWhole(id) || variants.exists(id)) return Err("Invalid or duplicate variant " + id);
      final ep = variant.entrypoint;
      if (ep == null || !entries.exists(ep)) {
        return Err('Unknown entrypoint ${ep ?? "(none)"} for variant $id');
      }
      if (variant.kind != "configuration"
        && variant.kind != "study") {
        return Err("Unknown variant kind " + variant.kind);
      }
      variants.set(id, true);
    }
    final selected = build.defaultVariant;
    if (selected == null && build.variants.length > 0) return Err("Missing defaultVariant");
    if (selected != null && !variants.exists(selected)) return Err("Unknown defaultVariant " + selected);
    return Ok(ProjectModel(name, Generator(build), build.defaultVariant, build.variants));
  }
}

enum ProjectContent {
  Documents(root:ProjectLink, documents:Array<ProjectLink>);
  Generator(build:ProjectGenerator);
}

enum DocumentKind {
  Building;
  Assembly;
  Part;
}

typedef ProjectLink = {
  final id:String;
  final label:String;
  /** Built-in design kind (`Building`, `Assembly`, `Part`), or `null` for open extension document kinds. */
  final kind:Null<DocumentKind>;
  /** Canonical open document kind identifier (e.g. `"assembly"`, `"part"`, `"site"`, `"machining-job"`). */
  final kindName:String;
  final source:String;
  /** Declared by a part that is published as a family, otherwise absent. */
  final ?family:ProjectFamily;
}

/** Resolved declarative variant composition on a document project. */
typedef ResolvedProjectVariant = {
  final variant:Null<ProjectVariant>;
  final root:ProjectLink;
  final attachments:Array<ProjectLink>;
}

/** Resolved declarative variant composition paired with the resolved filesystem root path. */
typedef ResolvedProjectRoot = {
  final variant:Null<ProjectVariant>;
  final root:ProjectLink;
  final attachments:Array<ProjectLink>;
  final rootPath:String;
}

/** A declaration only. The consuming kit reads the parameters and builds the family. */
typedef ProjectFamily = {
  /** Public length name to the hex ID of a `param` block in the part. */
  final inputs:Map<String, String>;
  /** Whether the family offers the fixed base connector. */
  final base:Bool;
}

typedef ProjectGenerator = {
  final manifest:String;
  final defaultEntrypoint:String;
  final entrypoints:Array<ProjectEntry>;
  final defaultVariant:Null<String>;
  final variants:Array<ProjectVariant>;
  final dynamicParts:Array<String>;
  final robotMotions:Null<String>;
  final uiExtension:Null<ProjectUiExtension>;
}

typedef ProjectEntry = {
  final id:String;
  final module:String;
  final method:String;
  final cache:Bool;
  final documentInput:Bool;
  final reconcilesSavedRecipe:Bool;
}

typedef ProjectVariant = {
  final id:String;
  final label:String;
  final summary:String;
  final entrypoint:Null<String>;
  final root:Null<String>;
  final documents:Array<String>;
  final kind:String;
}

typedef ProjectUiExtension = {
  final kind:String;
  final protocol:String;
  final manifest:String;
  final command:String;
}

/** The compiled patterns of names in a project file. */
private class ProjectPatterns {
  public final validId = ProjectModel.pattern("[A-Za-z0-9_][A-Za-z0-9_-]*");
  public final validKind = ProjectModel.pattern("[A-Za-z0-9_][A-Za-z0-9._-]*");
  public final identifier = ProjectModel.pattern("[A-Za-z_][A-Za-z0-9_]*");

  public function new() {}
}

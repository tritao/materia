package projectkit.authoring;

/** A validated declaration. No runtime, filesystem or editor state. */
class ProjectModel {
  public final name:String;
  public final version:Int;
  public final content:ProjectContent;

  internal function new(name:String, content:ProjectContent) {
    this.name = name;
    this.version = 1;
    this.content = content;
  }

  static final validId = std.regex.Regex.compile("[A-Za-z0-9_][A-Za-z0-9_-]*").unwrap();
  static final identifier = std.regex.Regex.compile("[A-Za-z_][A-Za-z0-9_]*").unwrap();

  /** The link and identifier rules are shared by both generator syntaxes. */
  internal static function generator(name:String, build:ProjectGenerator):Result<ProjectModel, String> {
    final entries = new Map<String, Bool>();
    for (entry in build.entrypoints) {
      final id = entry.id;
      if (!validId.matchesWhole(id) || entries.exists(id)) return Err("Invalid or duplicate entrypoint " + id);
      for (part in entry.module.split(".")) if (!identifier.matchesWhole(part)) return Err("Invalid module for " + id);
      if (!identifier.matchesWhole(entry.method)) return Err("Invalid function for " + id);
      if (entry.reconcilesSavedRecipe
        && !entry.documentInput) return Err(id + ": reconcilesSavedRecipe requires documentInput");
      entries.set(id, true);
    }
    if (!entries.exists(build.defaultEntrypoint)) return Err("Unknown defaultEntrypoint " + build.defaultEntrypoint);
    final variants = new Map<String, Bool>();
    for (variant in build.variants) {
      final id = variant.id;
      if (!validId.matchesWhole(id) || variants.exists(id)) return Err("Invalid or duplicate variant " + id);
      if (!entries.exists(variant.entrypoint))
        return Err("Unknown entrypoint " + variant.entrypoint + " for variant " + id);
      if (variant.kind != "configuration"
        && variant.kind != "study") return Err("Unknown variant kind " + variant.kind);
      variants.set(id, true);
    }
    final selected = build.defaultVariant;
    if (selected == null && build.variants.length > 0) return Err("Missing defaultVariant");
    if (selected != null && !variants.exists(selected)) return Err("Unknown defaultVariant " + selected);
    return Ok(new ProjectModel(name, Generator(build)));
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
  final kind:DocumentKind;
  final source:String;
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
  /** Null disables caching. An empty list opts into the default inputs. */
  final cacheInputs:Null<Array<String>>;
  final documentInput:Bool;
  final reconcilesSavedRecipe:Bool;
}

typedef ProjectVariant = {
  final id:String;
  final label:String;
  final summary:String;
  final entrypoint:String;
  final kind:String;
}

typedef ProjectUiExtension = {
  final kind:String;
  final protocol:String;
  final manifest:String;
  final command:String;
}

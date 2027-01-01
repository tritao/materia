package materia.building.commands;

import haxeon.mcp.CommandError;
import materia.arch.Plan;
import materia.building.BuildingState;
import materia.building.SiteDocument;
import materia.building.delivery.AecBuildingDefaults;
import materia.framing.authoring.FramingPipeline;
import materia.project.HxonInput;
import materia.supply.SupplyCatalog;
import std.document.DocumentVariant;
import std.fs.Files;

/** Loads the documents the `aec.*` commands work on, with the same error codes for each command. */
internal class AecDocumentLoader {
  /** The building of a `.hxon` file or variant, or of inline source whose imports are beside `sourcePath`. */
  public static function plan(path:Null<String>, source:Null<String>,
      sourcePath:Null<String>):Result<Plan, CommandError> {
    final choice = try HxonInput.choose(path, source).mapErr(inputError);
    try {
      return switch choice {
        case FromPath(p):
          final resolved = HxonInput.absolutePath(p);
          final variant = try DocumentVariant.load(resolved).mapErr(msg -> CommandError("load_failed", msg));
          if (variant != null) {
            FramingPipeline.loadWithImports(variant.source, readFile, resolved, AecBuildingDefaults.extensions())
              .mapErr(msg -> CommandError("load_failed", variant.explain(msg)));
          } else {
            FramingPipeline.loadFile(resolved,
              AecBuildingDefaults.extensions()).mapErr(msg -> CommandError("load_failed", msg));
          }
        case FromSource(text):
          if (sourcePath != null) {
            FramingPipeline.loadWithImports(text, readFile, HxonInput.absolutePath(sourcePath),
              AecBuildingDefaults.extensions())
              .mapErr(msg -> CommandError("load_failed", msg));
          } else {
            FramingPipeline.load(text,
              AecBuildingDefaults.extensions()).mapErr(msg -> CommandError("load_failed", msg));
          }
      };
    } catch (error:Exception) {
      return Err(CommandError("load_failed", error.message));
    }
  }

  /** The site of a `.hxon` file, or of inline source whose buildings are beside `sourcePath`. */
  public static function site(path:Null<String>, source:Null<String>,
      sourcePath:Null<String>):Result<SiteDocument, CommandError> {
    final choice = try HxonInput.choose(path, source).mapErr(inputError);
    try {
      return switch choice {
        case FromPath(p):
          SiteDocument.load(HxonInput.absolutePath(p),
            AecBuildingDefaults.domains()).mapErr(msg -> CommandError("load_failed", msg));
        case FromSource(text):
          final base = sourcePath == null ? "" : HxonInput.absolutePath(sourcePath);
          SiteDocument.loadText(text, readFile, base,
            AecBuildingDefaults.domains()).mapErr(msg -> CommandError("load_failed", msg));
      };
    } catch (error:Exception) {
      return Err(CommandError("load_failed", error.message));
    }
  }

  /** The supplier catalogue at `catalogPath`, or null without one. */
  public static function catalog(catalogPath:Null<String>):Result<Null<SupplyCatalog>, CommandError> {
    if (catalogPath == null) return Ok(null);
    final resolvedCatalog = HxonInput.absolutePath(catalogPath);
    final text = try readFile(resolvedCatalog).mapErr(msg -> CommandError("catalog_load_failed", msg));
    final loaded = try SupplyCatalog.load(text, readFile, resolvedCatalog)
      .mapErr(msg -> CommandError("catalog_load_failed", msg));
    return Ok(loaded);
  }

  /** True when the given path or inline source names a multi-building `Site` document. */
  public static function isSiteInput(path:Null<String>, source:Null<String>):Bool {
    if (source != null) return BuildingState.isSiteSource(source);
    if (path != null) {
      if (path.toLowerCase().endsWith(".site.hxon")) return true;
      if (Files.readText(HxonInput.absolutePath(path)) is Ok(text)) return BuildingState.isSiteSource(text);
    }
    return false;
  }

  /** What is wrong with the choice between `path` and `source`. */
  public static function inputError(error:HxonInputError):CommandError return switch error {
    case MissingInput: CommandError("missing_input", HxonInput.describeError(error));
    case AmbiguousInput: CommandError("ambiguous_input", HxonInput.describeError(error));
    case ReadFailed(_, _): CommandError("load_failed", HxonInput.describeError(error));
  };

  public static function readFile(path:String):Result<String, String>
    return Files.readText(path).mapErr(e -> 'Cannot read $path: ${e.describe()}');
}

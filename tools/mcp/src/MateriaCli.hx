import AecCliHandlers.BuildingCliHandler;
import AecCliHandlers.IfcCliHandler;
import AecCliHandlers.SiteCliHandler;
import CadCliHandlers.DrawingCliHandler;
import CadCliHandlers.PartCliHandler;
import CliDocumentHandler.CliHandlerCapability;
import CliDocumentHandler.DocumentKindCliAdapter;
import BlueprintAssemblyCliHandler;
import ProjectCliHandler;
import SceneCliHandler;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import materia.component.extensions.ExtensionCapability;
import materia.extensions.MateriaExtensions;
import materia.extensions.runtime.SourceExtensionInspector;
import materia.extensions.runtime.SourceExtensionLoader;
import materia.extensions.runtime.SourceExtensionScaffolder;
import materia.extensions.runtime.SourceExtensionScaffolder.ScaffoldExtensionOptions;
import materia.mcp.server.CliCommandRegistry;
import materia.mcp.server.CliDocumentHandler as GenericCliDocumentHandler;
import materia.mcp.server.MateriaCliRunner;
import materia.mcp.server.MateriaCliRunner.CliProgram;
import std.collections.ReadonlyArray;
import std.fs.Path;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Direct headless CLI (`check`, `inspect`, `render`, `export`) dispatching across a single
 * priority-ordered list of `CliDocumentHandler`s sourced from `ExtensionCatalog`
 * (`DocumentKindContribution` + `CliHandlerCapability`) — zero MCP server overhead.
 */
class MateriaCli {
  static final builtinHandlers:ReadonlyArray<CliDocumentHandler> = [
    ProjectCliHandler(),
    PartCliHandler(),
    BlueprintAssemblyCliHandler(),
    DrawingCliHandler(),
    SceneCliHandler(),
    IfcCliHandler(),
    SiteCliHandler(),
    BuildingCliHandler()
  ];

  /** `catalog` (defaulting to the built-in one) with the built-in CLI document handlers as a capability. */
  public static function withBuiltinHandlers(?catalog:ExtensionCatalog):ExtensionCatalog
    return (catalog ?? MateriaExtensions.createBuiltin()).withExtension(BuiltinCliExtension(builtinHandlers.copy()));

  /**
   * Unified priority-ordered list of all CLI document handlers:
   * catalog `DocumentKindContribution` adapters & extension `CliHandlerCapability`
   * (`EXTENSION`) -> built-in handlers (`BUILTIN_SPECIFIC`, `BUILTIN`) -> catch-all (`FALLBACK`).
   */
  static function registry(?catalog:ExtensionCatalog):CliCommandRegistry<McpSession> {
    final active = catalog ?? withBuiltinHandlers();
    final out = CliCommandRegistry<McpSession>();
    for (docKind in active.documentKinds()) out.add(DocumentKindCliAdapter(docKind));
    for (cap in active.capabilitiesMatching(cap -> cap as? CliHandlerCapability)) {
      for (h in cap.handlers) out.add(h);
    }
    if (catalog != null) {
      for (h in builtinHandlers) out.add(h);
    }
    return out;
  }

  public static function isSubcommand(arg:String):Bool return runner().isSubcommand(arg);

  public static function usage():String {
    return [
      "Usage: materia-mcp <command> [args]",
      "",
      "Direct CLI commands (file-first, JSON output, no MCP daemon):",
      "  check   <file> [--param k=v ...] [--sweep-samples 5] [--floor-z <mm>] [--strict-warnings] [--json|--human]",
      "                                       Validate .part.hxon, .assembly.hxon, .drawing.hxon, .ifc, .site.hxon, or building .hxon",
      "  inspect <file> [--param k=v ...] [--topology] [--mass] [--density 7850] [--fast-preview] [--json|--human]",
      "                                       Inspect timeline, params, occurrences, joints, bounds, BOM, mass, topology, drawing, .ifc, or rooms",
      "  render  <file> --out <preview.png|preview.svg> [--width 960] [--height 720] [--views front,top,right,iso]",
      "          [--azimuth <deg>] [--elevation <deg>] [--perspective] [--grid] [--section-axis x|y|z]",
      "          [--section-offset <mm>] [--explode <0..1>] [--explode-mode radial|mate_axis] [--rapids]",
      "          [--no-edges] [--no-axes] [--no-labels] [--background light|dark] [--backend auto|gpu|cpu] [--variant <id>]",
      "          [--body <name>] [--param k=v ...] [--no-framing] [--no-services]",
      "                                       Render headless shaded multi-angle PNG (GPU SceneRenderer + CPU fallback)",
      "                                       for .part.hxon, .assembly.hxon, .project.hxon, .job.hxon, .mtrg,",
      "                                       .site.hxon, or building .hxon (or SVG for parts)",
      "  export  <file> [--format <fmt>] [-o|--out <dest>] [--variant <id>] [--param k=v ...] [--source <part|scene>]",
      "          [--section] [--section-axis 1] [--explode 0.0] [--sheet-flat] [--sheet <id>] [--overwrite]",
      "                                       Export ADR-006 machines (step, stl, bom-json, bom-csv, mjcf, pdf, svg, dxf, png, bundle),",
      "                                       CAM/robot jobs (auto, gcode, grbl, linuxcnc, klipper, marlin, xyuv, urscript, bend-csv),",
      "                                       parts (STEP, STL, flat-dxf), 2D drawings (PDF/SVG/DXF), or AEC sheets/IFC/millwork/packages",
      "  verify  <project|assembly> [--variant <id>] [--param k=v ...] [--skip-geometry] [--sweep-samples 5]",
      "          [--floor-z <mm>] [--max-cycle-time <s>] [--max-mass <kg>] [--max-cost <usd>] [--json|--human]",
      "                                       Run unified 5-check engineering gate (lockfile, geometry, jobs, cycle time, BOM/budgets)",
      "          on a .project.hxon or .assembly.hxon",
      "  verify  <building|site> [--catalog <supplies.hxon>] [--max-mass <steel kg>] [--max-cost <eur>] [--strict-warnings]",
      "          [--json|--human]",
      "                                       Run the same gate on a building .hxon (architecture, Portuguese codes, framing,",
      "                                       millwork/MEP, budget) or a .site.hxon / Site .hxon (urbanism, buildings, budget)",
      "  verify  <model.ifc> [--strict-warnings] [--json|--human]",
      "                                       Parse and validate an IFC4 STEP file using the pure-data IfcReader",
      "  previews --out-dir <dir> [--smoke] [--catalog] [--only <id,...>] [--width W] [--height H] [--backend auto|gpu|cpu] [--root <dir>]",
      "                                       Batch-render shipped canonical perspective iso PNG previews from",
      "                                       ExampleCatalogData (or the 6 cross-vertical smoke targets with --smoke)",
      "                                       using a single shared headless render backend",
      "  extension new <id> [--target=editor|headless|both] [--name=\"Display Name\"] [--dir=<path>] [--force]",
      "                                       Scaffold a ready-to-run plugin.toml + .hx runtime extension skeleton",
      "  extension list [--dir=<path>]        List discovered runtime extensions in the user folder or <path>",
      "  extension validate [<path>] [--target=all|headless|editor]",
      "                                       Validate extension manifests, capabilities, dependencies, and compilation",
      "  extension dir                        Print the resolved per-user Materia extensions directory",
      "  serve   [--part ...] [--project ...] [--building ...] [--domains cad,project,blueprint]",
      "                                       Start the MCP stdio JSON-RPC server (default when no command given)"
    ].join("\n");
  }

  /** Execute one CLI invocation (`["check", "part.part.hxon"]`, etc.) and return JSON output or an error. */
  public static function execute(args:Array<String>, ?catalog:ExtensionCatalog):Result<String, String>
    return runner(catalog).execute(args);

  static function runner(?catalog:ExtensionCatalog):MateriaCliRunner<McpSession> {
    final program:CliProgram<McpSession> = {usage: usage(),
      commands: [
        {name: "verify", run: rest -> ProjectVerifyCliHandler.execute(rest, catalog)},
        {name: "previews", run: rest -> PreviewBatchGenerator.execute(rest, catalog)},
        {name: "extension", run: rest -> executeExtension(rest)}
      ],
      supportedFiles: ".part.hxon, .assembly.hxon, .drawing.hxon, .ifc, .site.hxon, or .hxon",
      missingPath: verb -> switch verb {
        case "check": "check requires a file path (.part.hxon, .assembly.hxon, .drawing.hxon, .ifc, .site.hxon, or .hxon)";
        case "render": "render requires a .part.hxon, .assembly.hxon, .project.hxon, .job.hxon, .mtrg, .site.hxon, or building .hxon path";
        case "export": "export requires an input file path";
        default: '$verb requires a file path';
      },
        findHandler: path -> findHandler(path, catalog),
        openSession: () -> McpSession(catalog:),
        closeSession: session -> session.dispose()};
    return MateriaCliRunner<McpSession>(program);
  }

  static function executeExtension(rawArgs:Array<String>):Result<String, String> {
    if (rawArgs.length == 0 || rawArgs[0] == "help" || rawArgs[0] == "--help" || rawArgs[0] == "-h") {
      return Ok([
        "Usage:",
        "  materia-mcp extension new <id> [--target=editor|headless|both] [--name=\"Display Name\"] [--dir=<path>] [--force]",
        "  materia-mcp extension list [--dir=<path>]",
        "  materia-mcp extension validate [<path>] [--target=all|headless|editor]",
        "  materia-mcp extension dir"
      ].join("\n"));
    }
    final action = rawArgs[0].trim().toLowerCase();
    final rest = rawArgs.slice(1);
    return switch action {
      case "dir":
        final dir = SourceExtensionLoader.defaultUserDirectory();
        Ok(Json.print(JsonValue.Object(JsonObject.of([
          JsonField("directory", dir == null ? JsonValue.Null : JsonValue.Text(dir.toString()))
        ]))));
      case "list":
        final parsed = parseExtensionFlags(rest);
        final positionalDir = parsed.positional.length > 0 ? parsed.positional[0] : null;
        final rawDir = parsed.flags.get("dir") ?? positionalDir;
        final dir:Null<Path> = rawDir != null && !rawDir.trim().isEmpty() ? Path.of(rawDir.trim()) : null;
        final report = SourceExtensionInspector.list(dir);
        Ok(Json.print(SourceExtensionInspector.listReportToJson(report)));
      case "validate":
        final parsed = parseExtensionFlags(rest);
        final rawPath = parsed.positional.length > 0 ? parsed.positional[0] : parsed.flags.get("dir");
        final targetPath:Null<Path> = rawPath != null && !rawPath.trim().isEmpty()
          ? Path.of(rawPath.trim()) : SourceExtensionLoader.defaultUserDirectory();
        if (targetPath == null) {
          return Err("extension validate requires a path (or set MATERIA_EXTENSIONS_DIR)");
        }
        final targetFilter = parsed.flags.get("target") ?? "all";
        final report = SourceExtensionInspector.validate(targetPath, targetFilter, null,
          McpSession.builtinDomainMethods());
        final json = Json.print(SourceExtensionInspector.validationReportToJson(report));
        report.ok ? Ok(json) : Err(json);
      case "new":
        final parsed = parseExtensionFlags(rest);
        if (parsed.positional.length == 0) {
          return Err("extension new requires an extension id (for example: materia-mcp extension new acme.bolt-checker)");
        }
        final id = parsed.positional[0];
        final target = parsed.flags.get("target") ?? "editor";
        final displayName = parsed.flags.get("name");
        final rawDir = parsed.flags.get("dir");
        final outputDir:Null<Path> = rawDir != null && !rawDir.trim().isEmpty() ? Path.of(rawDir.trim()) : null;
        final overwrite = parsed.flags.exists("force") || parsed.flags.exists("overwrite");
        final created = try SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions(id, target, displayName,
          outputDir, overwrite));
        Ok(Json.print(JsonValue.Object(JsonObject.of([
          JsonField("ok", JsonValue.Bool(true)),
          JsonField("id", JsonValue.Text(created.id)),
          JsonField("target", JsonValue.Text(created.target)),
          JsonField("displayName", JsonValue.Text(created.displayName)),
          JsonField("directory", JsonValue.Text(created.directory.toString())),
          JsonField("manifestPath", JsonValue.Text(created.manifestPath.toString())),
          JsonField("sourcePath", JsonValue.Text(created.sourcePath.toString()))
        ]))));
      default:
        Err('Unknown extension subcommand "$action" (expected "new", "list", "validate", or "dir")');
    };
  }

  static function parseExtensionFlags(args:Array<String>):{positional:Array<String>, flags:Map<String, String>} {
    final positional:Array<String> = [];
    final flags = Map<String, String>();
    var i = 0;
    while (i < args.length) {
      final a = args[i];
      if (a.startsWith("--")) {
        final key = a.removePrefix("--");
        final eq = key.splitOnce("=");
        if (eq != null) {
          flags.set(eq.before, eq.after);
        } else if (i + 1 < args.length && !args[i + 1].startsWith("--")) {
          flags.set(key, args[i + 1]);
          i++;
        } else {
          flags.set(key, "true");
        }
      } else {
        positional.push(a);
      }
      i++;
    }
    return {positional: positional, flags: flags};
  }

  /** Resolve the highest-priority handler matching optional `kind` and/or `path`. */
  public static function resolveHandler(path:String, ?kind:String,
      ?catalog:ExtensionCatalog):Null<GenericCliDocumentHandler<McpSession>>
    return registry(catalog).resolve(path, kind);

  public static function findHandler(path:String, ?catalog:ExtensionCatalog):Null<GenericCliDocumentHandler<McpSession>>
    return resolveHandler(path, null, catalog);
}

private class BuiltinCliExtension implements MateriaExtension {

  public function new(final defaultHandlers:Array<CliDocumentHandler>) {}

  public function id():String return "materia.cli.builtin";

  public function capabilities():Array<ExtensionCapability> return [CliHandlerCapability(defaultHandlers)];
}

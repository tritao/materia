import AecCliHandlers.BuildingCliHandler;
import AecCliHandlers.IfcCliHandler;
import AecCliHandlers.SiteCliHandler;
import CadCliHandlers.DrawingCliHandler;
import CadCliHandlers.PartCliHandler;
import CliDocumentHandler.CliDocumentArgs;
import CliDocumentHandler.CliHandlerCapability;
import CliDocumentHandler.DocumentKindCliAdapter;
import BlueprintAssemblyCliHandler;
import ProjectCliHandler;
import SceneCliHandler;
import materia.component.commands.ExtensionCatalog;
import materia.component.commands.ExtensionCatalog.MateriaExtension;
import materia.component.extensions.ExtensionCapability;
import materia.extensions.MateriaExtensions;
import std.collections.ReadonlyArray;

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
  public static function handlers(?catalog:ExtensionCatalog):Array<CliDocumentHandler> {
    final active = catalog ?? withBuiltinHandlers();
    final entries:Array<{handler:CliDocumentHandler, priority:Int, order:Int}> = [];
    final seen = Map<String, Bool>();
    function add(handler:CliDocumentHandler, priority:Int):Void {
      final key = handler.id();
      if (seen.exists(key)) return;
      seen.set(key, true);
      entries.push({handler: handler, priority: priority, order: entries.length});
    }
    for (docKind in active.documentKinds()) {
      final adapter = DocumentKindCliAdapter(docKind);
      add(adapter, adapter.priority());
    }
    for (cap in active.capabilitiesMatching(cap -> cap as? CliHandlerCapability)) {
      for (h in cap.handlers) add(h, h.priority());
    }
    if (catalog != null) {
      for (h in builtinHandlers) add(h, h.priority());
    }
    entries.sort((a, b) -> a.priority != b.priority
      ? std.Comparison.compare(b.priority, a.priority)
      : std.Comparison.compare(a.order, b.order));
    return [for (entry in entries) entry.handler];
  }

  public static function isSubcommand(arg:String):Bool {
    return switch arg {
      case "check" | "inspect" | "render" | "export" | "verify" | "previews" | "help": true;
      default: false;
    };
  }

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
      "  previews --out-dir <dir> [--root <repo-root>] [--catalog] [--only <id1,id2>] [--width 480] [--height 270]",
      "          [--backend auto|gpu|cpu]",
      "                                       Batch-render shipped canonical perspective iso PNG previews across all",
      "                                       verticals (or all Start-page ExampleCatalogData entries with --catalog)",
      "                                       using a single shared headless render backend",
      "  serve   [--part ...] [--project ...] [--building ...] [--domains cad,project,blueprint]",
      "                                       Start the MCP stdio JSON-RPC server (default when no command given)"
    ].join("\n");
  }

  /** Execute one CLI invocation (`["check", "part.part.hxon"]`, etc.) and return JSON output or an error. */
  public static function execute(args:Array<String>, ?catalog:ExtensionCatalog):Result<String, String> {
    if (args.length == 0 || args[0] == "help" || args[0] == "--help" || args[0] == "-h") {
      return Ok(usage());
    }
    final cmd = args[0];
    final rest = args.slice(1);
    return switch cmd {
      case "check": dispatch("check",
        "check requires a file path (.part.hxon, .assembly.hxon, .drawing.hxon, .ifc, .site.hxon, or .hxon)",
        rest, (h, a, s) -> h.check(a, s), catalog);
      case "inspect": dispatch("inspect", "inspect requires a file path", rest, (h, a, s) -> h.inspect(a, s), catalog);
      case "render": dispatch("render",
        "render requires a .part.hxon, .assembly.hxon, .project.hxon, .job.hxon, .mtrg, .site.hxon, or building .hxon path",
        rest,
        (h, a, s) -> h.render(a, s), catalog);
      case "export": dispatch("export", "export requires an input file path", rest,
        (h, a, s) -> h.exportDocument(a, s), catalog);
      case "verify": ProjectVerifyCliHandler.execute(rest, catalog);
      case "previews": PreviewBatchGenerator.execute(rest, catalog);
      default: Err('Unknown command "$cmd"\n\n' + usage());
    };
  }

  /** Resolve the highest-priority handler matching optional `kind` and/or `path`. */
  public static function resolveHandler(path:String, ?kind:String,
      ?catalog:ExtensionCatalog):Null<CliDocumentHandler> {
    final all = handlers(catalog);
    final normKind = kind == null ? "" : kind.trim().toLowerCase();
    if (normKind != "") {
      for (h in all) {
        if (h.documentKind().toLowerCase() == normKind && h.matches(path)) return h;
      }
      for (h in all) {
        if (h.documentKind().toLowerCase() == normKind) return h;
      }
    }
    for (h in all) {
      if (h.matches(path)) return h;
    }
    return null;
  }

  public static function findHandler(path:String, ?catalog:ExtensionCatalog):Null<CliDocumentHandler>
    return resolveHandler(path, null, catalog);

  static function dispatch(verb:String, missingMessage:String, rawArgs:Array<String>,
      invoke:(CliDocumentHandler, CliDocumentArgs, McpSession) -> Result<String, String>,
      ?catalog:ExtensionCatalog):Result<String, String> {
    final parsed = parseFlags(rawArgs);
    if (parsed.positional.length == 0) return Err(missingMessage);
    final path = parsed.positional[0];
    final handler = findHandler(path, catalog);
    if (handler == null) {
      return Err('Unsupported file type for $verb: "$path" (expected .part.hxon, .assembly.hxon, .drawing.hxon, .ifc, .site.hxon, or .hxon)');
    }
    final session = McpSession(catalog:);
    defer session.dispose();
    return invoke(handler, CliDocumentArgs(path, parsed.flags, parsed.params), session);
  }

  static function parseFlags(args:Array<String>):{
    positional:Array<String>,
    flags:Map<String, String>,
    params:Array<String>
  } {
    final positional:Array<String> = [];
    final flags = Map<String, String>();
    final params:Array<String> = [];
    var i = 0;
    while (i < args.length) {
      final a = args[i];
      if (a.startsWith("--")) {
        final key = a.removePrefix("--");
        final eq = key.splitOnce("=");
        if (eq != null) {
          if (eq.before == "param") {
            params.push(eq.after);
          } else {
            flags.set(eq.before, eq.after);
          }
        } else if (i + 1 < args.length && !args[i + 1].startsWith("--") && args[i + 1] != "-o") {
          if (key == "param") {
            params.push(args[i + 1]);
          } else {
            flags.set(key, args[i + 1]);
          }
          i++;
        } else {
          flags.set(key, "true");
        }
      } else if (a == "-o") {
        if (i + 1 < args.length) {
          flags.set("out", args[i + 1]);
          i++;
        } else {
          flags.set("out", "");
        }
      } else if (a.startsWith("-o") && a.byteLength() > 2) {
        flags.set("out", a.removePrefix("-o"));
      } else {
        positional.push(a);
      }
      i++;
    }
    return {positional: positional, flags: flags, params: params};
  }
}

private class BuiltinCliExtension implements MateriaExtension {

  public function new(final defaultHandlers:Array<CliDocumentHandler>) {}

  public function id():String return "materia.cli.builtin";

  public function capabilities():Array<ExtensionCapability> return [CliHandlerCapability(defaultHandlers)];
}

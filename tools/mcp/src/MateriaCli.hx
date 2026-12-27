import CliDocumentHandler.BlueprintAssemblyCliHandler;
import CliDocumentHandler.BuildingCliHandler;
import CliDocumentHandler.CliDocumentArgs;
import CliDocumentHandler.DrawingCliHandler;
import CliDocumentHandler.LegacyAssemblyCliHandler;
import CliDocumentHandler.PartCliHandler;
import CliDocumentHandler.SceneCliHandler;
import CliDocumentHandler.SiteCliHandler;

/**
 * Direct headless CLI (`check`, `inspect`, `render`, `export`) dispatching across registered
 * `CliDocumentHandler`s — zero MCP server overhead for coding agents, shell workflows, and CI.
 */
class MateriaCli {
  static final defaultHandlers:Array<CliDocumentHandler> = [
    new PartCliHandler(),
    new BlueprintAssemblyCliHandler(),
    new LegacyAssemblyCliHandler(),
    new DrawingCliHandler(),
    new SceneCliHandler(),
    new SiteCliHandler(),
    new BuildingCliHandler()
  ];
  static final customHandlers:Array<CliDocumentHandler> = [];

  /** Register an additional `CliDocumentHandler` checked ahead of built-in handlers. */
  public static function registerHandler(handler:CliDocumentHandler):Void customHandlers.push(handler);

  /** Clear dynamically registered CLI handlers (primarily for tests). */
  public static function resetCustomHandlers():Void customHandlers.truncate(0);

  /** All registered CLI document handlers in dispatch precedence order (custom before built-in). */
  public static function handlers():Array<CliDocumentHandler> return customHandlers.concat(defaultHandlers);

  public static function isSubcommand(arg:String):Bool {
    return switch arg {
      case "check" | "inspect" | "render" | "export" | "help": true;
      default: false;
    };
  }

  public static function usage():String {
    return [
      "Usage: materia-mcp <command> [args]",
      "",
      "Direct CLI commands (file-first, JSON output, no MCP daemon):",
      "  check   <file> [--param k=v ...] [--sweep-samples 5] [--floor-z <mm>] [--json|--human]",
      "                                       Validate .part.hxon, ADR-006 or legacy .assembly.hxon, .drawing.hxon, .site.hxon, or building .hxon",
      "  inspect <file> [--param k=v ...] [--topology] [--mass] [--density 7850] [--fast-preview] [--json|--human]",
      "                                       Inspect timeline, params, occurrences, joints, bounds, BOM, mass, topology, drawing, site, or rooms",
      "  render  <file.part.hxon> --out <preview.svg> [--width 800] [--height 600]",
      "                                       Render headless 4-view orthographic SVG preview",
      "  export  <file> [--format <fmt>] [--out <dest>] [--package <dir>] [--catalog <file>] [--formats pdf,svg,dxf]",
      "          [--param k=v ...] [--source <part|scene>] [--section] [--section-axis 1] [--explode 0.0] [--sheet-flat] [--sheet <id>] [--overwrite]",
      "                                       Export ADR-006 machines (step, stl, bom-json, bom-csv, mjcf, pdf, svg, dxf, bundle),",
      "                                       parts (STEP, STL, flat DXF/SVG), 2D drawings (PDF/SVG/DXF), AEC sheets, or full AEC delivery packages",
      "  serve   [--part ...] [--project ...] [--building ...] [--domains cad,project,blueprint]",
      "                                       Start the MCP stdio JSON-RPC server (default when no command given)"
    ].join("\n");
  }

  /** Execute one CLI invocation (`["check", "part.part.hxon"]`, etc.) and return JSON output or an error. */
  public static function execute(args:Array<String>):Result<String, String> {
    if (args.length == 0 || args[0] == "help" || args[0] == "--help" || args[0] == "-h") {
      return Ok(usage());
    }
    final cmd = args[0];
    final rest = args.slice(1);
    return switch cmd {
      case "check": dispatch("check",
        "check requires a file path (.part.hxon, .assembly.hxon, .drawing.hxon, .site.hxon, or .hxon)",
        rest, (h, a, s) -> h.check(a, s));
      case "inspect": dispatch("inspect", "inspect requires a file path", rest, (h, a, s) -> h.inspect(a, s));
      case "render": dispatch("render", "render requires a .part.hxon path", rest, (h, a, s) -> h.render(a, s));
      case "export": dispatch("export", "export requires an input file path", rest,
        (h, a, s) -> h.exportDocument(a, s));
      default: Err('Unknown command "$cmd"\n\n' + usage());
    };
  }

  static function findHandler(path:String):Null<CliDocumentHandler> {
    for (h in customHandlers) {
      if (h.matches(path)) return h;
    }
    for (h in defaultHandlers) {
      if (h.matches(path)) return h;
    }
    return null;
  }

  static function dispatch(verb:String, missingMessage:String, rawArgs:Array<String>,
      invoke:(CliDocumentHandler, CliDocumentArgs, McpSession) -> Result<String, String>):Result<String, String> {
    final parsed = parseFlags(rawArgs);
    if (parsed.positional.length == 0) return Err(missingMessage);
    final path = parsed.positional[0];
    final handler = findHandler(path);
    if (handler == null) {
      return Err('Unsupported file type for $verb: "$path" (expected .part.hxon, .assembly.hxon, .drawing.hxon, .site.hxon, or .hxon)');
    }
    final session = new McpSession();
    defer session.dispose();
    return invoke(handler, new CliDocumentArgs(path, parsed.flags, parsed.params), session);
  }

  static function parseFlags(args:Array<String>):{
    positional:Array<String>,
    flags:Map<String, String>,
    params:Array<String>
  } {
    final positional:Array<String> = [];
    final flags = new Map<String, String>();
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
        } else if (i + 1 < args.length && !args[i + 1].startsWith("--")) {
          if (key == "param") {
            params.push(args[i + 1]);
          } else {
            flags.set(key, args[i + 1]);
          }
          i++;
        } else {
          flags.set(key, "true");
        }
      } else {
        positional.push(a);
      }
      i++;
    }
    return {positional: positional, flags: flags, params: params};
  }
}

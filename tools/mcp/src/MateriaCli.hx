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
import materia.mcp.server.CliCommandRegistry;
import materia.mcp.server.CliDocumentHandler as GenericCliDocumentHandler;
import materia.mcp.server.MateriaCliRunner;
import materia.mcp.server.MateriaCliRunner.CliProgram;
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
        {name: "previews", run: rest -> PreviewBatchGenerator.execute(rest, catalog)}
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

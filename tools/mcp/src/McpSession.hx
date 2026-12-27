import ProjectCliHandlers.ProjectCamCommandHandler;
import ProjectCliHandlers.projectCamCommands;
import archkit.Plan;
import archkit.commands.ArchCommandHandler;
import archkit.commands.ArchCommandService.archCommands;
import buildingkit.commands.AecCommandHandler;
import cadkit.commands.AssemblyCommandHandler;
import cadkit.commands.AssemblyCommandService.assemblyCommands;
import cadkit.commands.CadCommandHandler;
import cadkit.commands.CadCommandService.CadCommandError;
import cadkit.commands.CadCommandService.cadCommands;
import cadkit.commands.CadDrawingSourceProvider;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentHxon;
import cadkit.sheetmetal.SheetCommandHandler;
import cnckit.commands.CncCommandHandler;
import cnckit.commands.CncCommandService.cncCommands;
import componentkit.commands.BlueprintCommandHandler;
import componentkit.commands.BlueprintCommandService.blueprintCommands;
import componentkit.commands.ExtensionCatalog;
import componentkit.commands.ProjectVerificationGate;
import componentkit.commands.ProjectVerificationGate.projectVerifyCommands;
import haxeon.mcp.CommandError;
import haxeon.mcp.CommandRegistry;
import haxeon.mcp.McpProtocol;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.extensions.MateriaExtensions;
import materia.project.HxonInput;
import nativekit.sim.commands.SimulationCommandHandler;
import nativekit.sim.commands.SimulationCommandService.simulationCommands;
import projectkit.commands.DrawingCommandHandler;
import projectkit.commands.DrawingCommandService.drawingCommands;
import projectkit.commands.ProjectCommandHandler;
import projectkit.commands.ProjectCommandService;
import projectkit.commands.ProjectCommandService.projectCommands;
import spatialkit.Vec3;
import std.document.DocumentVariant;
import std.rpc.ServiceDispatch.ServiceMethodInfo;
import stockkit.commands.StockCommandHandler;
import stockkit.commands.StockCommandService.stockCommands;
import toolpathkit.path.ToolpathProgram;

/**
 * The documents one client works on, each held once: the project, whose assembly the `project` and `assembly` commands both
 * edit in one undo history, the CAD part, the building plan, the CNC program with the stock it cuts, and the simulation.
 */
class McpSession implements std.Disposable {
  public final project:ProjectCommandHandler;
  public final arch:ArchCommandHandler;
  /** Works on files and sources, and holds no document. */
  public final aec = AecCommandHandler();
  /** Owns the open part. */
  public final cad:CadCommandHandler;
  /** Sheet-metal extension commands operating on the open part. */
  public final sheet:SheetCommandHandler;
  public final assembly:AssemblyCommandHandler;
  public final cnc = CncCommandHandler();
  /** Cuts the open CNC program, and compares with the open part. */
  public final stock:StockCommandHandler;
  public final simulation = SimulationCommandHandler();
  public final blueprint:BlueprintCommandHandler;
  public final verifier:ProjectVerificationGate;
  public final drawing:DrawingCommandHandler;

  public final catalog:ExtensionCatalog;
  final domainContributors:Array<{name:String, build:() -> Array<ServiceMethodInfo>}> = [];

  /**
   * Opens the documents given. The session takes over `part`, whose features have been evaluated. `variant` is the stack of
   * files that `plan` was composed from, if any, and `projectVariant` the one of `project`.
   */
  public function new(?project:ProjectDocument, ?part:Document, ?plan:Plan, ?variant:DocumentVariant,
      ?projectVariant:DocumentVariant, ?hxonPart:DocumentHxon, ?catalog:ExtensionCatalog) {
    this.catalog = catalog ?? MateriaExtensions.builtin();
    blueprint = BlueprintCommandHandler(this.catalog);
    verifier = ProjectVerificationGate(this.catalog);
    cad = CadCommandHandler(part, hxonPart, this.catalog.partExtensions());
    sheet = SheetCommandHandler(() -> cad.hxonDocument);
    arch = ArchCommandHandler(plan, variant == null ? null : VariantFiles(variant).text,
      MateriaExtensions.buildingExtensions(this.catalog));
    this.project = ProjectCommandHandler(project, OpenDocuments(cad, arch, cnc),
      projectVariant == null ? null : VariantFiles(projectVariant).text);
    stock = StockCommandHandler(StockDocuments(cad, cnc));
    assembly = AssemblyCommandHandler(ProjectAssembly(this.project));
    drawing = DrawingCommandHandler(CadDrawingSourceProvider(cad, this.project));
    registerDomain("project", () -> projectCommands(this.project)
      .concat(projectVerifyCommands(verifier))
      .concat(projectCamCommands(ProjectCamCommandHandler(this))));
    registerDomain("arch", () -> archCommands(arch));
    registerDomain("blueprint", () -> blueprintCommands(blueprint));
    registerDomain("cad", () -> cadCommands(cad).concat(drawingCommands(drawing)));
    registerDomain("assembly", () -> assemblyCommands(assembly));
    registerDomain("cnc", () -> cncCommands(cnc));
    registerDomain("stock", () -> stockCommands(stock));
    registerDomain("simulation", () -> simulationCommands(simulation));
    for (extra in this.catalog.commandDomains()) registerDomain(extra.name, extra.build);
    for (extra in this.catalog.sessionCommandDomains({currentPartHxon: () -> cad.hxonDocument}))
      registerDomain(extra.name, extra.build);
  }

  /** Register a command domain contributor (built-in kit or external plugin) exposed through `protocol`. */
  public function registerDomain(name:String, escaping build:() -> Array<ServiceMethodInfo>):Void {
    domainContributors.push({name: name.trim().toLowerCase(), build: build});
  }

  public static final ALL_DOMAINS = [
    "project",
    "arch",
    "aec",
    "blueprint",
    "cad",
    "assembly",
    "cnc",
    "stock",
    "simulation"
  ];

  /**
   * A protocol over the commands of the requested domains (or every registered domain when `domains` is null/empty).
   */
  public function protocol(?domains:Array<String>):McpProtocol {
    final filter = Map<String, Bool>();
    final useFilter = domains != null && domains.length > 0;
    if (domains != null) {
      for (raw in domains) {
        final name = raw.trim().toLowerCase();
        if (name != "") filter.set(name, true);
      }
    }
    final registry = CommandRegistry();
    for (contributor in domainContributors) {
      if (!useFilter || filter.exists(contributor.name)) {
        registry.register(contributor.build());
      }
    }
    return McpProtocol(registry, "0.1.0", "materia");
  }

  public function dispose():Void {
    simulation.dispose();
    stock.dispose();
    cad.dispose();
  }
}

/** The full path of a file named from the working directory. A variant is found beside the files it builds on by it. */
function absolute(path:String):String return HxonInput.absolutePath(path);

/** The files an open variant was composed from. */
private class VariantFiles {
  var variant:DocumentVariant;

  public function new(variant:DocumentVariant) this.variant = variant;

  /** What the file `path` holds for the composed document `source`: only the variant's own changes. */
  public function text(path:String, source:String):Result<String, String> {
    final next = try (try variant.at(absolute(path))).revise(source);
    variant = next;
    return Ok(next.active.document.source);
  }
}

/** The project's assembly as the one the assembly commands edit. */
private class ProjectAssembly implements AssemblyDocument {
  final project:ProjectCommandHandler;

  public function new(project:ProjectCommandHandler) this.project = project;

  public function current():Null<AssemblyDefinition> return project.document?.definition;

  public function open(next:AssemblyDefinition):Result<Void, CadCommandError>
    return show(ProjectDocument.ofDefinition(next));

  public function change(next:AssemblyDefinition):Result<Void, CadCommandError> {
    final open = project.document;
    return show(open == null ? ProjectDocument.ofDefinition(next) : open.withDefinition(next));
  }

  public function undo():Bool return project.undo().isOk();

  public function redo():Bool return project.redo().isOk();

  function show(next:Result<ProjectDocument, CommandError>):Result<Void, CadCommandError> {
    project.open(try next.mapErr(error -> CadCommandError(error.code, error.message, error.details)));
    return Ok();
  }
}

/** The part, the plan and the CNC program as they are now, for the project commands to report. */
private class OpenDocuments implements SessionDocuments {

  public function new(final cad:CadCommandHandler, final arch:ArchCommandHandler, final cnc:CncCommandHandler) {}

  public function part():Null<OpenPartSummary> {
    final open = cad.document;
    if (open == null) return null;
    final box = open.outputFeatureOrNull()?.currentShape()?.bounds();
    final low = box?.get_min();
    final high = box?.get_max();
    return OpenPartSummary(open.lengthUnit,
      features: (0...open.featureCount()).count(index -> open.featureAt(index).active),
      size: low == null || high == null ? null : AssemblyVector(high.get_x() - low.get_x(),
      high.get_y() - low.get_y(), high.get_z() - low.get_z()));
  }

  public function plan():Null<OpenPlanSummary> {
    final open = arch.plan;
    return open == null ? null : OpenPlanSummary(open.id, open.label, open.levels.length,
      open.levels.fold(0, (total, level) -> total + level.spaces.length + level.polygons.length));
  }

  public function program():Null<OpenProgramSummary> return switch cnc.inspectProgram() {
    case Ok(open): OpenProgramSummary(open.operations, open.tools);
    case Err(_): null;
  }
}

/** The program and the part the stock commands work with, each as it is when a command asks. */
private class StockDocuments implements StockSurroundings {

  public function new(final cad:CadCommandHandler, final cnc:CncCommandHandler) {}

  public function program():Null<ToolpathProgram> return cnc.program;

  public function part(deflection:Float):Null<PartSolid> {
    final open = cad.document;
    final shape = open?.outputFeatureOrNull()?.currentShape();
    if (open == null || shape == null) return null;
    final metres = open.metresPerUnit;
    final box = shape.bounds();
    final low = box.get_min();
    final high = box.get_max();
    final mesh = shape.tessellate(deflection / metres);
    return PartSolid(Vec3(low.get_x() * metres, low.get_y() * metres, low.get_z() * metres),
      Vec3(high.get_x() * metres, high.get_y() * metres, high.get_z() * metres),
      [for (index in 0...mesh.vertexCount * 3) mesh.vertices.getDouble(8 * index) * metres],
      [for (index in 0...mesh.indexCount) mesh.indices.getInt32(4 * index)]);
  }
}

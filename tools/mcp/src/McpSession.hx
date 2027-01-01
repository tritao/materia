import ProjectCamCommandHandler;
import ProjectCamCommandHandler.ExportCamRequest;
import ProjectCamCommandHandler.ExportCamResult;
import ProjectCamCommandHandler.ProjectCamCommandService;
import ProjectCamCommandHandler.projectCamCommands;
import haxeon.mcp.CommandError;
import materia.arch.Plan;
import materia.arch.commands.ArchCommandHandler;
import materia.arch.commands.ArchCommandService.archCommands;
import materia.building.commands.AecCommandHandler;
import materia.cad.commands.CadCommandHandler;
import materia.cad.commands.CadCommandService.cadCommands;
import materia.cad.commands.CadDrawingSourceProvider;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentHxon;
import materia.cam.commands.CamCommandHandler;
import materia.cam.commands.CamCommandService.camCommands;
import materia.cnc.commands.CncCommandHandler;
import materia.cnc.commands.CncCommandService.cncCommands;
import materia.cad.blueprint.commands.BlueprintCommandHandler;
import materia.cad.blueprint.commands.BlueprintCommandService.blueprintCommands;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.cad.blueprint.commands.ProjectVerificationGate;
import materia.cad.blueprint.commands.ProjectVerificationGate.projectVerifyCommands;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.arch.BuildingExtensionCapability;
import materia.extensions.MateriaExtensions;
import materia.mcp.server.McpServerSession;
import materia.project.HxonInput;
import materia.project.commands.DrawingCommandHandler;
import materia.project.commands.DrawingCommandService.drawingCommands;
import materia.project.commands.ProjectCommandHandler;
import materia.project.commands.ProjectCommandService;
import materia.project.commands.ProjectCommandService.projectCommands;
import materia.sim.commands.SimulationCommandHandler;
import materia.sim.commands.SimulationCommandService.simulationCommands;
import materia.spatial.Vec3;
import materia.scene.HeadlessSceneRenderer;
import std.collections.ReadonlyArray;
import std.document.DocumentVariant;
import std.rpc.ServiceDispatch.ServiceMethodInfo;
import materia.stock.commands.StockCommandHandler;
import materia.stock.commands.StockCommandService.stockCommands;
import materia.toolpath.path.ToolpathProgram;

/**
 * The documents one client works on, each held once: the project, the CAD part, the building plan,
 * the CNC program with the stock it cuts, the blueprint verifier, and the simulation.
 */
class McpSession extends McpServerSession implements std.Disposable {
  public final project:ProjectCommandHandler;
  public final arch:ArchCommandHandler;
  /** Works on files and sources, and holds no document. */
  public final aec:AecCommandHandler;
  /** Owns the open part. */
  public final cad:CadCommandHandler;
  public final cnc = CncCommandHandler();
  /** Cuts the open CNC program, and compares with the open part. */
  public final stock:StockCommandHandler;
  public final simulation = SimulationCommandHandler();
  /** Works on files and sources, and holds no document. */
  public final cam:CamCommandHandler;
  public final blueprint:BlueprintCommandHandler;
  public final verifier:ProjectVerificationGate;
  public final drawing:DrawingCommandHandler;

  public final catalog:ExtensionCatalog;
  public final renderBackend:HeadlessSceneRenderer = HeadlessSceneRenderer();

  /**
   * Opens the documents given. The session takes over `part`, whose features have been evaluated. `variant` is the stack of
   * files that `plan` was composed from, if any.
   */
  public function new(?project:ProjectDocument, ?part:Document, ?plan:Plan, ?variant:DocumentVariant,
      ?hxonPart:DocumentHxon, ?catalog:ExtensionCatalog) {
    super("materia", "0.1.0");
    this.catalog = catalog ?? MateriaExtensions.createBuiltin();
    aec = AecCommandHandler(renderBackend);
    blueprint = BlueprintCommandHandler(this.catalog, renderBackend);
    verifier = ProjectVerificationGate(this.catalog);
    cad = CadCommandHandler(part, hxonPart, this.catalog.partExtensions(), renderBackend);
    cam = CamCommandHandler(this.catalog.partExtensions());
    arch = ArchCommandHandler(plan, variant == null ? null : VariantFiles(variant).text,
      BuildingExtensionCapability.extensionsIn(this.catalog.capabilities()));
    this.project = ProjectCommandHandler(project, OpenDocuments(cad, arch, cnc));
    stock = StockCommandHandler(StockDocuments(cad, cnc));
    drawing = DrawingCommandHandler(CadDrawingSourceProvider(cad, this.project));
    registerDomain("project", () -> projectCommands(this.project)
      .concat(projectVerifyCommands(verifier))
      .concat(projectCamCommands(ProjectCamCommandHandler(this))));
    registerDomain("arch", () -> archCommands(arch));
    registerDomain("blueprint", () -> blueprintCommands(blueprint));
    registerDomain("cad", () -> cadCommands(cad).concat(drawingCommands(drawing)));
    registerDomain("cam", () -> camCommands(cam));
    registerDomain("cnc", () -> cncCommands(cnc));
    registerDomain("stock", () -> stockCommands(stock));
    registerDomain("simulation", () -> simulationCommands(simulation));
    registerDomains(this.catalog.commandDomains());
    registerDomains(this.catalog.sessionCommandDomains({
      currentPartHxon: () -> cad.hxonDocument,
      renderBackend: renderBackend
    }));
  }

  public static final ALL_DOMAINS:ReadonlyArray<String> = [
    "project",
    "arch",
    "aec",
    "blueprint",
    "cad",
    "cam",
    "cnc",
    "stock",
    "simulation"
  ];

  /**
   * Collects the built-in headless domain `ServiceMethodInfo` schemas (`project`, `arch`, `aec`, `blueprint`,
   * `cad`, `cam`, `cnc`, `stock`, `simulation`, plus `catalog` command domains) without creating a
   * `HeadlessSceneRenderer` or GPU resources. Used to generate typed `materia.domains.*` SDKs at load/validate time.
   */
  public static function builtinDomainMethods(?catalog:ExtensionCatalog):Array<ServiceMethodInfo> {
    final activeCatalog = catalog ?? MateriaExtensions.createBuiltin();
    final cad = CadCommandHandler(null, null, activeCatalog.partExtensions(), null);
    defer cad.dispose();
    final cnc = CncCommandHandler();
    final stock = StockCommandHandler(StockDocuments(cad, cnc));
    defer stock.dispose();
    final simulation = SimulationCommandHandler();
    defer simulation.dispose();
    final arch = ArchCommandHandler(null, null,
      BuildingExtensionCapability.extensionsIn(activeCatalog.capabilities()));
    final project = ProjectCommandHandler(null, OpenDocuments(cad, arch, cnc));
    final verifier = ProjectVerificationGate(activeCatalog);
    final blueprint = BlueprintCommandHandler(activeCatalog, null);
    final cam = CamCommandHandler(activeCatalog.partExtensions());
    final drawing = DrawingCommandHandler(CadDrawingSourceProvider(cad, project));

    final methods:Array<ServiceMethodInfo> = [];
    final seen = Map<String, Bool>();
    function appendAll(items:ReadonlyArray<ServiceMethodInfo>):Void {
      for (item in items) {
        if (!seen.exists(item.name)) {
          seen.set(item.name, true);
          methods.push(item);
        }
      }
    }
    appendAll(projectCommands(project));
    appendAll(projectVerifyCommands(verifier));
    appendAll(projectCamCommands(ProjectCamSchemaStub()));
    appendAll(archCommands(arch));
    appendAll(blueprintCommands(blueprint));
    appendAll(cadCommands(cad));
    appendAll(drawingCommands(drawing));
    appendAll(camCommands(cam));
    appendAll(cncCommands(cnc));
    appendAll(stockCommands(stock));
    appendAll(simulationCommands(simulation));
    for (domain in activeCatalog.commandDomains()) appendAll(domain.build());
    for (domain in activeCatalog.sessionCommandDomains({currentPartHxon: () -> null, renderBackend: null})) {
      appendAll(domain.build());
    }
    return methods;
  }

  public function dispose():Void {
    simulation.dispose();
    stock.dispose();
    cad.dispose();
    renderBackend.dispose();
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

private class ProjectCamSchemaStub implements ProjectCamCommandService {
  public function new() {}

  public function exportCam(_request:ExportCamRequest):Result<ExportCamResult, CommandError>
    return Err(CommandError("unavailable", "Schema stub cannot execute commands"));
}

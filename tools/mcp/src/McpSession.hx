import ProjectCliHandlers.ProjectCamCommandHandler;
import ProjectCliHandlers.projectCamCommands;
import materia.arch.Plan;
import materia.arch.commands.ArchCommandHandler;
import materia.arch.commands.ArchCommandService.archCommands;
import materia.building.commands.AecCommandHandler;
import materia.cad.commands.CadCommandHandler;
import materia.cad.commands.CadCommandService.cadCommands;
import materia.cad.commands.CadDirectCommandHandler;
import materia.cad.commands.CadDirectCommandService.cadDirectCommands;
import materia.cad.commands.CadDrawingSourceProvider;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentHxon;
import materia.cad.sheetmetal.commands.SheetCommandHandler;
import materia.cam.commands.CamCommandHandler;
import materia.cam.commands.CamCommandService.camCommands;
import materia.cnc.commands.CncCommandHandler;
import materia.cnc.commands.CncCommandService.cncCommands;
import materia.component.commands.BlueprintCommandHandler;
import materia.component.commands.BlueprintCommandService.blueprintCommands;
import materia.component.commands.ExtensionCatalog;
import materia.component.commands.ProjectVerificationGate;
import materia.component.commands.ProjectVerificationGate.projectVerifyCommands;
import haxeon.mcp.CommandRegistry;
import haxeon.mcp.McpProtocol;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.extensions.MateriaExtensions;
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
class McpSession implements std.Disposable {
  public final project:ProjectCommandHandler;
  public final arch:ArchCommandHandler;
  /** Works on files and sources, and holds no document. */
  public final aec:AecCommandHandler;
  /** Owns the open part. */
  public final cad:CadCommandHandler;
  /** Face-level editing and inspection of the open part. */
  public final direct:CadDirectCommandHandler;
  /** Sheet-metal extension commands operating on the open part. */
  public final sheet:SheetCommandHandler;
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
  final domainContributors:Array<{name:String, build:() -> Array<ServiceMethodInfo>}> = [];

  /**
   * Opens the documents given. The session takes over `part`, whose features have been evaluated. `variant` is the stack of
   * files that `plan` was composed from, if any.
   */
  public function new(?project:ProjectDocument, ?part:Document, ?plan:Plan, ?variant:DocumentVariant,
      ?hxonPart:DocumentHxon, ?catalog:ExtensionCatalog) {
    this.catalog = catalog ?? MateriaExtensions.createBuiltin();
    aec = AecCommandHandler(renderBackend);
    blueprint = BlueprintCommandHandler(this.catalog, renderBackend);
    verifier = ProjectVerificationGate(this.catalog);
    cad = CadCommandHandler(part, hxonPart, this.catalog.partExtensions(), renderBackend);
    direct = CadDirectCommandHandler(cad);
    cam = CamCommandHandler(this.catalog.partExtensions());
    sheet = SheetCommandHandler(() -> cad.hxonDocument);
    arch = ArchCommandHandler(plan, variant == null ? null : VariantFiles(variant).text,
      MateriaExtensions.buildingExtensions(this.catalog));
    this.project = ProjectCommandHandler(project, OpenDocuments(cad, arch, cnc));
    stock = StockCommandHandler(StockDocuments(cad, cnc));
    drawing = DrawingCommandHandler(CadDrawingSourceProvider(cad, this.project));
    registerDomain("project", () -> projectCommands(this.project)
      .concat(projectVerifyCommands(verifier))
      .concat(projectCamCommands(ProjectCamCommandHandler(this))));
    registerDomain("arch", () -> archCommands(arch));
    registerDomain("blueprint", () -> blueprintCommands(blueprint));
    registerDomain("cad", () -> cadCommands(cad)
      .concat(cadDirectCommands(direct))
      .concat(drawingCommands(drawing)));
    registerDomain("cam", () -> camCommands(cam));
    registerDomain("cnc", () -> cncCommands(cnc));
    registerDomain("stock", () -> stockCommands(stock));
    registerDomain("simulation", () -> simulationCommands(simulation));
    for (extra in this.catalog.commandDomains()) registerDomain(extra.name, extra.build);
    for (extra in this.catalog.sessionCommandDomains({
      currentPartHxon: () -> cad.hxonDocument,
      renderBackend: renderBackend
    })) {
      registerDomain(extra.name, extra.build);
    }
  }

  /** Register a command domain contributor (built-in kit or external plugin) exposed through `protocol`. */
  public function registerDomain(name:String, escaping build:() -> Array<ServiceMethodInfo>):Void {
    domainContributors.push({name: name.trim().toLowerCase(), build: build});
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
   * All registered `ServiceMethodInfo` entries across the requested domains (or every built-in domain when `domains` is
   * omitted), useful for exposing session commands to runtime extensions via `SourceMateriaExtension.setHostServices`.
   */
  public function serviceMethods(?domains:Array<String>):Array<ServiceMethodInfo> {
    final filter = Map<String, Bool>();
    final useFilter = domains != null && domains.length > 0;
    if (domains != null) {
      for (raw in domains) {
        final name = raw.trim().toLowerCase();
        if (name != "") filter.set(name, true);
      }
    }
    final methods:Array<ServiceMethodInfo> = [];
    for (contributor in domainContributors) {
      if (!useFilter || filter.exists(contributor.name)) {
        for (method in contributor.build()) methods.push(method);
      }
    }
    return methods;
  }

  /**
   * A protocol over the commands of the requested domains (or every registered domain when `domains` is null/empty).
   */
  public function protocol(?domains:Array<String>):McpProtocol {
    final registry = CommandRegistry();
    registry.register(serviceMethods(domains));
    return McpProtocol(registry, "0.1.0", "materia");
  }

  public function dispose():Void {
    simulation.dispose();
    stock.dispose();
    direct.dispose();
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

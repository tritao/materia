import archkit.ArchCommandHandler;
import archkit.ArchCommandService.archCommands;
import archkit.Plan;
import cadkit.commands.AssemblyCommandHandler;
import cadkit.commands.AssemblyCommandService.assemblyCommands;
import cadkit.commands.CadCommandHandler;
import cadkit.commands.CadCommandService.CadCommandError;
import cadkit.commands.CadCommandService.cadCommands;
import cadkit.parametric.Document;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.commands.CommandError;
import materia.commands.CommandRegistry;
import materia.commands.McpProtocol;
import materia.commands.ProjectCommandHandler;
import materia.commands.ProjectCommandService;
import materia.commands.ProjectCommandService.projectCommands;
import nativekit.sim.commands.SimulationCommandHandler;
import nativekit.sim.commands.SimulationCommandService.simulationCommands;

/**
 * The documents one client works on, each held once: the project, whose assembly the `project` and `assembly` commands both
 * edit in one undo history, the CAD part, the building plan and the simulation.
 */
class McpSession implements std.Disposable {
  public final project:ProjectCommandHandler;
  public final arch:ArchCommandHandler;
  /** Owns the open part. */
  public final cad:CadCommandHandler;
  public final assembly:AssemblyCommandHandler;
  public final simulation = new SimulationCommandHandler();

  /** Opens the documents given. The session takes over `part`, whose features have been evaluated. */
  public function new(?project:ProjectDocument, ?part:Document, ?plan:Plan) {
    cad = new CadCommandHandler(part);
    arch = new ArchCommandHandler(plan);
    this.project = new ProjectCommandHandler(project, new OpenDocuments(cad, arch));
    assembly = new AssemblyCommandHandler(new ProjectAssembly(this.project));
  }

  /** A protocol over the commands of every kit. */
  public function protocol():McpProtocol {
    final registry = new CommandRegistry();
    registry.register(projectCommands(project));
    registry.register(archCommands(arch));
    registry.register(cadCommands(cad));
    registry.register(assemblyCommands(assembly));
    registry.register(simulationCommands(simulation));
    return new McpProtocol(registry, "0.1.0");
  }

  public function dispose():Void {
    simulation.dispose();
    cad.dispose();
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

/** The part and the plan as they are now, for the project commands to report. */
private class OpenDocuments implements SessionDocuments {
  final cad:CadCommandHandler;
  final arch:ArchCommandHandler;

  public function new(cad:CadCommandHandler, arch:ArchCommandHandler) {
    this.cad = cad;
    this.arch = arch;
  }

  public function part():Null<OpenPartSummary> {
    final open = cad.document;
    if (open == null) return null;
    final box = open.outputFeatureOrNull()?.currentShape()?.bounds();
    final low = box?.get_min(), high = box?.get_max();
    return OpenPartSummary(open.lengthUnit,
      features: (0...open.featureCount()).count(index -> open.featureAt(index).active),
      size: low == null || high == null ? null : new AssemblyVector(high.get_x() - low.get_x(),
      high.get_y() - low.get_y(), high.get_z() - low.get_z()));
  }

  public function plan():Null<OpenPlanSummary> {
    final open = arch.plan;
    return open == null ? null : OpenPlanSummary(open.id, open.label, open.levels.length,
      open.levels.fold(0, (total, level) -> total + level.spaces.length + level.polygons.length));
  }
}

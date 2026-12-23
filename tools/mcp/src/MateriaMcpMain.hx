import archkit.ArchCommandHandler;
import archkit.ArchCommandService.archCommands;
import archkit.Plan;
import cadkit.commands.AssemblyCommandHandler;
import cadkit.commands.AssemblyCommandService.assemblyCommands;
import cadkit.commands.CadCommandHandler;
import cadkit.commands.CadCommandService.cadCommands;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.DocumentCodecError.DocumentCodecErrors;
import materia.commands.CommandRegistry;
import materia.commands.McpProtocol;
import materia.commands.ProjectCommandHandler;
import materia.commands.ProjectCommandService.projectCommands;
import materia.hxd.AssemblyHxd;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactError.SceneArtifactErrors;
import nativekit.sim.commands.SimulationCommandHandler;
import nativekit.sim.commands.SimulationCommandService.simulationCommands;
import std.fs.Files;
import std.io.BufferedReader;
import std.io.IoError;
import std.io.Reader;
import std.io.Stdio;
import std.io.Writer;
import std.process.ArgumentParser;
import std.process.Environment;

/** The protocol over the commands of every kit. The caller keeps the handlers, and closes them. */
function protocol(project:ProjectCommandHandler, arch:ArchCommandHandler, cad:CadCommandHandler,
    assembly:AssemblyCommandHandler, simulation:SimulationCommandHandler):McpProtocol {
  final registry = new CommandRegistry();
  registry.register(projectCommands(project));
  registry.register(archCommands(arch));
  registry.register(cadCommands(cad));
  registry.register(assemblyCommands(assembly));
  registry.register(simulationCommands(simulation));
  return new McpProtocol(registry, "0.1.0");
}

/** Answers the messages of `input`, one JSON text on each line, on `output` until the input ends. */
function serve(server:McpProtocol, input:Reader, output:Writer):Result<Void, IoError> {
  final lines = new BufferedReader(input);
  while (true) {
    final line = try lines.readLine();
    if (line == null) return Ok();
    if (line.trim() == "") continue;
    final response = server.handle(line);
    if (response == null) continue;
    try output.writeText(response + "\n");
    try output.flush();
  }
}

function openProject(scene:Null<String>, assembly:Null<String>):Result<Null<ProjectDocument>, String> {
  if (scene != null) {
    final bytes = try Files.read(scene).mapErr(error -> 'Cannot read $scene: $error');
    final data = try SceneArtifact.tryDecode(bytes).mapErr(SceneArtifactErrors.format);
    return Ok(try ProjectDocument.ofScene(data).mapErr(error -> error.toString()));
  }
  if (assembly == null) return Ok(null);
  return Ok(try ProjectDocument.ofAssembly(try AssemblyHxd.loadFile(assembly)).mapErr(error -> error.toString()));
}

function openPlan(building:Null<String>):Result<Null<Plan>, String> {
  if (building == null) return Ok(null);
  return Ok(try Plan.load(try Files.readText(building).mapErr(error -> 'Cannot read $building: $error')));
}

function openPart(part:Null<String>):Result<Null<Document>, String> {
  if (part == null) return Ok(null);
  final source = try Files.readText(part).mapErr(error -> 'Cannot read $part: $error');
  return Ok(try DocumentCodec.tryDecode(source).mapErr(DocumentCodecErrors.format));
}

function run():Result<Void, String> {
  final arguments = new ArgumentParser("materia-mcp",
    "Serves Materia's project, building, CAD, assembly and simulation commands to an MCP client over standard input and output.")
    .option("scene", "Open a scene artifact")
    .option("assembly", "Open an .assembly.hxd file")
    .option("building", "Open a building .hxd file")
    .option("part", "Open the JSON of a parametric CAD document");
  final given = switch arguments.parse(Environment.arguments()) {
    case Ok(parsed): parsed;
    case Err(HelpRequested):
      println(arguments.help());
      return Ok();
    case Err(error): return Err('$error\n\n${arguments.help()}');
  };
  final scene = given.value("scene"), assembly = given.value("assembly");
  if (scene != null && assembly != null) return Err("Open either a scene or an assembly");
  final project = new ProjectCommandHandler(try openProject(scene, assembly));
  final arch = new ArchCommandHandler(try openPlan(given.value("building")));
  final cad = new CadCommandHandler(try openPart(given.value("part")));
  defer cad.dispose();
  final simulation = new SimulationCommandHandler();
  defer simulation.dispose();
  Stdio.setBinary();
  return serve(protocol(project, arch, cad, new AssemblyCommandHandler(project.document?.definition), simulation),
    Stdio.stdin(), Stdio.stdout()).mapErr(error -> '$error');
}

/** The output carries only the protocol, so problems go to the error stream. */
function main():Int return switch run() {
  case Ok(): 0;
  case Err(problem):
    _ = Stdio.stderr().writeText(problem + "\n");
    1;
}

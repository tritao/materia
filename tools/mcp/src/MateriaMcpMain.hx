import archkit.ArchCommandHandler;
import archkit.ArchCommandService.archCommands;
import archkit.Plan;
import materia.commands.CommandRegistry;
import materia.commands.McpProtocol;
import materia.commands.ProjectCommandHandler;
import materia.commands.ProjectCommandService.projectCommands;
import materia.hxd.AssemblyHxd;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactError.SceneArtifactErrors;
import std.fs.Files;
import std.io.BufferedReader;
import std.io.IoError;
import std.io.Reader;
import std.io.Stdio;
import std.io.Writer;
import std.process.ArgumentParser;
import std.process.Environment;

/** The protocol over both kits' commands. */
function protocol(project:ProjectCommandHandler, arch:ArchCommandHandler):McpProtocol {
  final registry = new CommandRegistry();
  registry.register(projectCommands(project));
  registry.register(archCommands(arch));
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

function run():Result<Void, String> {
  final arguments = new ArgumentParser("materia-mcp",
    "Serves Materia's project and building commands to an MCP client over standard input and output.")
    .option("scene", "Open a scene artifact")
    .option("assembly", "Open an .assembly.hxd file")
    .option("building", "Open a building .hxd file");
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
  Stdio.setBinary();
  return serve(protocol(project, arch), Stdio.stdin(), Stdio.stdout()).mapErr(error -> '$error');
}

/** The output carries only the protocol, so problems go to the error stream. */
function main():Int return switch run() {
  case Ok(): 0;
  case Err(problem):
    _ = Stdio.stderr().writeText(problem + "\n");
    1;
}

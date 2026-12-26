import McpSession.absolute;
import archkit.Plan;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.DocumentCodecError.DocumentCodecErrors;
import cadkit.parametric.DocumentHxon;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionError.AssemblyDefinitionErrors;
import materia.commands.McpProtocol;
import materia.commands.ProjectCommandHandler;
import materia.hxon.AssemblyHxon;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactError.SceneArtifactErrors;
import projectkit.authoring.DocumentVariant;
import std.fs.Files;
import std.io.BufferedReader;
import std.io.IoError;
import std.io.Reader;
import std.io.Stdio;
import std.io.Writer;
import std.process.ArgumentParser;
import std.process.Environment;

struct OpenedPlan {
  public final plan:Plan;
  /** The files that make up the plan, when it is a variant. */
  public final variant:Null<DocumentVariant>;
}

struct OpenedProject {
  public final document:ProjectDocument;
  /** The files that make up the assembly, when it is a variant. */
  public final variant:Null<DocumentVariant> = null;
}

/**
 * Answers the messages of `input`, one JSON text on each line, on `output` until the input ends. The progress of a call is
 * written as it comes, before the answer.
 */
function serve(server:McpProtocol, input:Reader, output:Writer):Result<Void, IoError> {
  final lines = new BufferedReader(input);
  function send(message:String):Result<Void, IoError> {
    try output.writeText(message + "\n");
    return output.flush();
  }
  while (true) {
    final line = try lines.readLine();
    if (line == null) return Ok();
    if (line.trim() == "") continue;
    // A command under way is not stopped when the client is gone: its progress is dropped, and serving ends after it.
    var written:Result<Void, IoError> = Ok();
    final response = server.handle(line, message -> {
      if (written.isOk()) written = send(message);
    });
    try written;
    if (response != null) try send(response);
  }
}

/** Opens a project file of any kind that `project.save` writes, or a variant of an assembly with the files it builds on. */
function openProject(path:Null<String>):Result<Null<OpenedProject>, String> {
  if (path == null) return Ok(null);
  if (path.endsWith(".hxon")) {
    final variant = try DocumentVariant.load(absolute(path));
    if (variant == null) return Ok(OpenedProject(try ProjectDocument.ofAssembly(try AssemblyHxon.loadFile(path))
      .mapErr(error -> error.toString())));
    final assembly = try AssemblyHxon.parse(variant.source).mapErr(variant.explain);
    return Ok(OpenedProject(try ProjectDocument.ofAssembly(assembly)
      .mapErr(error -> variant.explain(error.toString())), variant));
  }
  if (path.endsWith(".assembly.json")) {
    final source = try Files.readText(path).mapErr(error -> 'Cannot read $path: $error');
    final definition = try AssemblyDefinitionCodec.tryDecode(source).mapErr(AssemblyDefinitionErrors.format);
    return Ok(OpenedProject(try ProjectDocument.ofDefinition(definition).mapErr(error -> error.toString())));
  }
  final bytes = try Files.read(path).mapErr(error -> 'Cannot read $path: $error');
  final scene = try SceneArtifact.tryDecode(bytes).mapErr(SceneArtifactErrors.format);
  return Ok(OpenedProject(try ProjectDocument.ofScene(scene).mapErr(error -> error.toString())));
}

/** Opens a building, or a variant with the files it builds on. */
function openPlan(building:Null<String>):Result<Null<OpenedPlan>, String> {
  if (building == null) return Ok(null);
  final variant = try DocumentVariant.load(absolute(building));
  if (variant != null) return Ok(OpenedPlan(try Plan.load(variant.source).mapErr(variant.explain), variant));
  return Ok(OpenedPlan(try Plan.load(try Files.readText(building).mapErr(error -> 'Cannot read $building: $error')),
    null));
}

struct OpenedPart {
  public final document:Null<Document>;
  public final hxon:Null<DocumentHxon>;
}

function openPart(part:Null<String>):Result<Null<OpenedPart>, String> {
  if (part == null) return Ok(null);
  final source = try Files.readText(part).mapErr(error -> 'Cannot read $part: $error');
  if (part.endsWith(".hxon")) {
    return Ok(OpenedPart(null, try DocumentHxon.parse(source)));
  }
  return Ok(OpenedPart(try DocumentCodec.tryDecode(source).mapErr(DocumentCodecErrors.format), null));
}

function run():Result<Void, String> {
  final arguments = new ArgumentParser("materia-mcp",
    "Serves Materia's project, building, CAD, assembly, CNC, stock and simulation commands to an MCP client over standard input and output.")
    .option("project",
    "Open a scene artifact (.mtrg), an .assembly.hxon file or a variant of one, or an .assembly.json definition")
    .option("building", "Open a building .hxon file, or a variant of one")
    .option("part", "Open a .part.hxon parametric part or legacy CadKit JSON document");
  final given = switch arguments.parse(Environment.arguments()) {
    case Ok(parsed): parsed;
    case Err(HelpRequested):
      println(arguments.help());
      return Ok();
    case Err(error): return Err('$error\n\n${arguments.help()}');
  };
  final project = try openProject(given.value("project")), plan = try openPlan(given.value("building"));
  final openedPart = try openPart(given.value("part"));
  final session = new McpSession(project?.document, openedPart?.document, plan?.plan, plan?.variant,
    project?.variant, openedPart?.hxon);
  defer session.dispose();
  Stdio.setBinary();
  return serve(session.protocol(), Stdio.stdin(), Stdio.stdout()).mapErr(error -> '$error');
}

/** The output carries only the protocol, so problems go to the error stream. */
function main():Int return switch run() {
  case Ok(): 0;
  case Err(problem):
    _ = Stdio.stderr().writeText(problem + "\n");
    1;
}

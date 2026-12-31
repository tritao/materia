import McpSession.absolute;
import haxeon.mcp.McpProtocol;
import materia.arch.BuildingExtensionCapability;
import materia.arch.Plan;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionError.AssemblyDefinitionErrors;
import materia.cad.parametric.DocumentHxon;
import materia.extensions.MateriaExtensions;
import materia.extensions.runtime.SourceExtensionLoader;
import materia.extensions.runtime.SourceMateriaExtension;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactError.SceneArtifactErrors;
import materia.project.commands.ProjectCommandHandler;
import std.document.DocumentVariant;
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
}

/**
 * Answers the messages of `input`, one JSON text on each line, on `output` until the input ends. The progress of a call is
 * written as it comes, before the answer.
 */
function serve(server:McpProtocol, input:Reader, output:Writer):Result<Void, IoError> {
  final lines = BufferedReader(input);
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

/** Opens a compiled project file (`.mtrg` scene artifact or `.assembly.json` definition). */
function openProject(path:Null<String>):Result<Null<OpenedProject>, String> {
  if (path == null) return Ok(null);
  if (path.endsWith(".hxon")) {
    return Err('HXON assembly "$path" uses ADR-006 blueprint commands (blueprint.check / blueprint.inspect / blueprint.export)');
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
  final catalog = MateriaExtensions.createBuiltin();
  final variant = try DocumentVariant.load(absolute(building));
  if (variant != null) {
    return Ok(OpenedPlan(try BuildingExtensionCapability.loadPlan(variant.source,
      catalog.capabilities()).mapErr(variant.explain), variant));
  }
  return Ok(OpenedPlan(try
    BuildingExtensionCapability.loadPlan(try Files.readText(building).mapErr(error -> 'Cannot read $building: $error'),
    catalog.capabilities()),
    null));
}

function openPart(part:Null<String>):Result<Null<DocumentHxon>, String> {
  if (part == null) return Ok(null);
  if (!part.endsWith(".hxon")) {
    return Err('Unsupported part file "$part" (expected a .part.hxon file)');
  }
  final source = try Files.readText(part).mapErr(error -> 'Cannot read $part: $error');
  return Ok(try MateriaExtensions.createBuiltin().parsePart(source));
}

function parseDomains(raw:Null<String>):Result<Null<Array<String>>, String> {
  if (raw == null || raw.trim() == "") return Ok(null);
  final out:Array<String> = [];
  for (tok in raw.split(",")) {
    final name = tok.trim().toLowerCase();
    if (name == "") continue;
    if (!McpSession.ALL_DOMAINS.contains(name)) {
      return Err('Unknown --domains entry "$name" (valid: ${McpSession.ALL_DOMAINS.join(", ")})');
    }
    out.push(name);
  }
  return Ok(out.length == 0 ? null : out);
}

function run():Result<Void, String> {
  final rawArgs = Environment.arguments();
  if (rawArgs.length > 0 && MateriaCli.isSubcommand(rawArgs[0])) {
    final out = try MateriaCli.execute(rawArgs);
    println(out);
    return Ok();
  }
  final mcpArgs = rawArgs.length > 0 && rawArgs[0] == "serve" ? rawArgs.slice(1) : rawArgs;
  final arguments = ArgumentParser("materia-mcp",
    "Serves Materia's project, building, CAD, blueprint, CNC, stock and simulation commands to an MCP client over standard input and output, or runs direct CLI subcommands (check, inspect, render, export).")
    .option("project", "Open a scene artifact (.mtrg) or an .assembly.json definition")
    .option("building", "Open a building .hxon file, or a variant of one")
    .option("part", "Open a .part.hxon parametric part")
    .option("domains",
    'Comma-separated command domains to expose (default: all; options: ${McpSession.ALL_DOMAINS.join(",")})')
    .option("extensions", "Load user-authored .hx Materia extensions from a file or directory")
    .flag("no-user-extensions", "Skip auto-discovering extensions from the user extensions directory");
  final given = switch arguments.parse(mcpArgs) {
    case Ok(parsed): parsed;
    case Err(HelpRequested):
      println(arguments.help());
      return Ok();
    case Err(error): return Err('$error\n\n${arguments.help()}');
  };
  final domains = try parseDomains(given.value("domains"));
  final project = try openProject(given.value("project"));
  final plan = try openPlan(given.value("building"));
  final openedPart = try openPart(given.value("part"));
  final rawExtPath = given.value("extensions");
  final extPaths:Array<std.fs.Path> = [];
  if (rawExtPath != null) {
    for (part in rawExtPath.split(",")) {
      final trimmed = part.trim();
      if (!trimmed.isEmpty()) extPaths.push(trimmed);
    }
  }
  final builtinCatalog = MateriaExtensions.createBuiltin();
  final loadedExtensions:Array<SourceMateriaExtension> = [];
  defer {
    for (ext in loadedExtensions) ext.dispose();
  }
  if (extPaths.length > 0) {
    final explicit = try SourceExtensionLoader.loadPaths(extPaths, null, builtinCatalog);
    for (ext in explicit) loadedExtensions.push(ext);
  }
  if (!given.has("no-user-extensions")) {
    final alreadyIds = [for (ext in loadedExtensions) ext.id()];
    final userResult = SourceExtensionLoader.loadUserDirectory(null, null, builtinCatalog, alreadyIds);
    for (ext in userResult.extensions) loadedExtensions.push(ext);
    for (diag in userResult.diagnostics) {
      _ = Stdio.stderr().writeText('materia-mcp: user extension warning: $diag\n');
    }
  }
  final catalog = loadedExtensions.length > 0
    ? SourceExtensionLoader.registerInto(builtinCatalog, loadedExtensions)
    : builtinCatalog;
  final session = McpSession(project?.document, null, plan?.plan, plan?.variant, openedPart, catalog);
  defer session.dispose();
  if (loadedExtensions.length > 0) {
    final builtinMethods = session.serviceMethods([for (d in McpSession.ALL_DOMAINS) d]);
    for (ext in loadedExtensions) ext.setHostServices(builtinMethods);
  }
  Stdio.setBinary();
  return serve(session.protocol(domains), Stdio.stdin(), Stdio.stdout()).mapErr(error -> '$error');
}

/** The output carries only the protocol, so problems go to the error stream. */
function main():Int return switch run() {
  case Ok(): 0;
  case Err(problem):
    _ = Stdio.stderr().writeText(problem + "\n");
    1;
}

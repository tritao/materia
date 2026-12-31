import CliDocumentHandler.CliJson;
import MateriaMcpMain.openProject;
import materia.image.SceneArtifactShadedItems;
import materia.image.ShadedMeshRenderer;
import materia.mcp.server.CliDocumentHandler.CliDocumentArgs;
import materia.mcp.server.CliDocumentHandler.CliHandlerPriority;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactError.SceneArtifactErrors;
import std.fs.Files;

/** Handles `.mtrg` scene artifacts. */
class SceneCliHandler implements CliDocumentHandler {
  public function new() {}

  public function id():String return "scene";

  public function priority():Int return CliHandlerPriority.BUILTIN;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".mtrg");

  public function render(args:CliDocumentArgs, session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out") ?? args.flags.get("output");
    if (outPath == null || outPath == "") return Err("render requires --out <preview.png>");
    final opts = try CliJson.parseShadedRenderOptions(args.flags);
    final bytes = try Files.read(args.path).mapErr(e -> 'Cannot read "${args.path}": ${e.describe()}');
    final scene = try SceneArtifact.tryDecode(bytes).mapErr(SceneArtifactErrors.format);
    final items = SceneArtifactShadedItems.fromSceneArtifact(scene);
    final rendered = try ShadedMeshRenderer.renderWithBackend(items, opts, session.renderBackend);
    try CliJson.writeBytesFile(outPath, rendered.png);
    return Ok(CliJson.renderResult({
      kind: "scene",
      path: outPath,
      format: "png",
      width: rendered.width,
      height: rendered.height,
      byteSize: rendered.png.length,
      views: rendered.views,
      triangleCount: rendered.triangleCount,
      bodyCount: rendered.bodyCount
    }));
  }

  public function exportDocument(args:CliDocumentArgs, _session:McpSession):Result<String, String> {
    final outPath = args.flags.get("out");
    if (outPath == null || outPath == "") return Err("export requires --out <destination>");
    final openedProj = try openProject(args.path);
    final sceneSession = McpSession(openedProj?.document);
    defer sceneSession.dispose();
    return CliJson.exportMechanicalDrawing(sceneSession, "assembly", outPath, args.flags);
  }
}
